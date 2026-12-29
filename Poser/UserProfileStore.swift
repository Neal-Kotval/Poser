import Foundation
import UIKit

struct UserProfile: Codable, Equatable {
    /// Instagram's limits: a 30-character name and a 150-character bio.
    static let nameLimit = 30
    static let bioLimit = 150

    var displayName: String
    var avatarFilename: String?
    var bio: String?
    var look: AvatarLook?
    var paper: PagePaper?

    static func initials(_ name: String) -> String {
        let letters = name.split(whereSeparator: { $0.isWhitespace }).prefix(2).compactMap { $0.first.map(String.init) }
        return letters.isEmpty ? "P" : letters.joined().uppercased()
    }

    static let `default` = UserProfile(displayName: "Photographer", avatarFilename: nil, bio: nil)
}

/// How the picture sits in its circle, and the shot it came from.
struct AvatarLook: Codable, Equatable {
    var place: AvatarPlace?
    var tint = AvatarTint.plain
    var shot: UUID?
}

extension Data.WritingOptions {
    /// The file can't be read while the phone is locked, but a save that is under way as it locks still finishes.
    static let lockedWithPhone: Data.WritingOptions = [.atomic, .completeFileProtectionUnlessOpen]
}

enum LockedFiles {
    /// Locks files saved before the app did this, or copied since.
    @discardableResult
    static func protect(_ folder: URL) -> Task<Void, Never> {
        Task.detached(priority: .utility) {
            let manager = FileManager.default
            guard let files = manager.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileProtectionKey]) else { return }
            while let file = files.nextObject() as? URL {
                guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileProtectionKey]),
                      values.isRegularFile == true, values.fileProtection != .completeUnlessOpen else { continue }
                try? manager.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: file.path)
            }
        }
    }
}

enum StorePersistence {
    static func decodeOrBackup<T: Decodable>(_ type: T.Type, from url: URL, fileManager: FileManager = .default) -> T? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(T.self, from: data)
        } catch CocoaError.fileReadNoPermission {
            // The phone is locked, so the file is fine and can be read later.
            return nil
        } catch {
            let stem = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension
            let stamp = Int(Date().timeIntervalSince1970)
            let parent = url.deletingLastPathComponent()
            var backup = parent.appendingPathComponent("\(stem).corrupt.\(stamp).\(ext)")
            if fileManager.fileExists(atPath: backup.path) {
                backup = parent.appendingPathComponent("\(stem).corrupt.\(stamp)-\(UUID().uuidString.prefix(6)).\(ext)")
            }
            try? fileManager.moveItem(at: url, to: backup)
            #if DEBUG
            print("[StorePersistence] Backed up unreadable \(url.lastPathComponent) to \(backup.lastPathComponent): \(error)")
            #endif
            return nil
        }
    }
}

@MainActor
final class UserProfileStore: ObservableObject {
    @Published private(set) var profile: UserProfile
    @Published private(set) var avatarImage: UIImage?

    private let folder: URL
    private let profileURL: URL

    init(folder customFolder: URL? = nil) {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        folder = customFolder ?? documents.appendingPathComponent("Profile", isDirectory: true)
        profileURL = folder.appendingPathComponent("profile.json")
        profile = StorePersistence.decodeOrBackup(UserProfile.self, from: profileURL) ?? .default
        if let filename = profile.avatarFilename {
            avatarImage = UIImage(contentsOfFile: folder.appendingPathComponent(filename).path)
        }
        LockedFiles.protect(folder)
        #if DEBUG
        if customFolder == nil, profile == .default,
           ProcessInfo.processInfo.arguments.contains("-PoserDemoProfile"),
           !FileManager.default.fileExists(atPath: profileURL.path) {
            updateDisplayName("Nathan")
        }
        #endif
    }

    var avatarIsSticker: Bool { profile.avatarFilename?.hasSuffix(".png") == true }

    var initials: String { UserProfile.initials(profile.displayName) }

    func updateDisplayName(_ name: String) {
        let singleLine = name.components(separatedBy: .newlines).joined(separator: " ")
        let trimmed = singleLine.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        profile.displayName = String(trimmed.prefix(UserProfile.nameLimit))
        saveBestEffort()
    }

    var paper: PagePaper { profile.paper ?? .plain }

    func use(_ paper: PagePaper) throws {
        guard paper != self.paper else { return }
        var updated = profile
        updated.paper = paper
        try save(updated)
        profile = updated
    }

    func updateBio(_ bio: String) {
        let trimmed = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.bio = trimmed.isEmpty ? nil : String(trimmed.prefix(UserProfile.bioLimit))
        saveBestEffort()
    }

    func clearProfile() throws {
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
        profile = .default
        avatarImage = nil
    }

    enum Picture {
        case keep, initials, photo(UIImage), sticker(UIImage)
    }

    func edit(name: String, picture: Picture = .keep, look: AvatarLook) throws {
        var updated = profile
        let singleLine = name.components(separatedBy: .newlines).joined(separator: " ")
        let trimmed = singleLine.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { updated.displayName = String(trimmed.prefix(UserProfile.nameLimit)) }
        updated.look = look
        switch picture {
        case .photo(let image): try writeAvatar(image, sticker: false, profile: updated)
        case .sticker(let image): try writeAvatar(image, sticker: true, profile: updated)
        case .keep:
            try save(updated)
            profile = updated
        case .initials:
            let previous = profile.avatarFilename
            updated.avatarFilename = nil
            try save(updated)
            profile = updated
            avatarImage = nil
            removeAvatar(previous)
        }
    }

    private func writeAvatar(_ image: UIImage, sticker: Bool, profile updated: UserProfile) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = sticker ? "png" : "jpg"
        let previous = profile.avatarFilename
        let basename = "avatar.\(ext)"
        let filename = previous == basename ? "avatar-\(UUID().uuidString).\(ext)" : basename
        // Kept whole, so it can be moved around in the circle again later.
        let fit = min(1, 1200 / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: max(1, (image.size.width * fit).rounded()), height: max(1, (image.size.height * fit).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = sticker ? rendered.pngData() : rendered.jpegData(compressionQuality: 0.85) else {
            throw InspirationStoreError.imageEncodingFailed
        }
        let imageURL = folder.appendingPathComponent(filename)
        try data.write(to: imageURL, options: .lockedWithPhone)
        var newProfile = updated
        newProfile.avatarFilename = filename
        do {
            try save(newProfile)
        } catch {
            try? FileManager.default.removeItem(at: imageURL)
            throw error
        }
        profile = newProfile
        avatarImage = rendered
        if previous != filename { removeAvatar(previous) }
    }

    private func removeAvatar(_ filename: String?) {
        guard let filename, !filename.contains("/"), filename.hasPrefix("avatar") else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(filename))
    }

    private func save(_ profile: UserProfile) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(profile)
        try data.write(to: profileURL, options: .lockedWithPhone)
    }

    private func saveBestEffort() {
        do {
            try save(profile)
        } catch {
            #if DEBUG
            print("[UserProfileStore] Failed to save profile: \(error.localizedDescription)")
            #endif
        }
    }
}
