import Foundation
import UIKit

struct UserProfile: Codable, Equatable {
    /// Instagram's limits: a 30-character name and a 150-character bio.
    static let nameLimit = 30
    static let bioLimit = 150

    var displayName: String
    var avatarFilename: String?
    var bio: String?

    static let `default` = UserProfile(displayName: "Photographer", avatarFilename: nil, bio: nil)
}

enum StorePersistence {
    static func decodeOrBackup<T: Decodable>(_ type: T.Type, from url: URL, fileManager: FileManager = .default) -> T? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(T.self, from: data)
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
        #if DEBUG
        if customFolder == nil, profile == .default,
           ProcessInfo.processInfo.arguments.contains("-PoserDemoProfile"),
           !FileManager.default.fileExists(atPath: profileURL.path) {
            updateDisplayName("Nathan")
        }
        #endif
    }

    var avatarIsSticker: Bool { profile.avatarFilename?.hasSuffix(".png") == true }

    var initials: String {
        let parts = profile.displayName
            .split(whereSeparator: { $0.isWhitespace })
            .prefix(2)
        let letters = parts.compactMap { $0.first.map(String.init) }
        return letters.isEmpty ? "P" : letters.joined().uppercased()
    }

    func updateDisplayName(_ name: String) {
        let singleLine = name.components(separatedBy: .newlines).joined(separator: " ")
        let trimmed = singleLine.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        profile.displayName = String(trimmed.prefix(UserProfile.nameLimit))
        saveBestEffort()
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

    func edit(name: String, avatar: UIImage?, sticker: Bool) throws {
        var updated = profile
        let singleLine = name.components(separatedBy: .newlines).joined(separator: " ")
        let trimmed = singleLine.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { updated.displayName = String(trimmed.prefix(UserProfile.nameLimit)) }
        if let avatar {
            try writeAvatar(avatar, sticker: sticker, profile: updated)
        } else {
            try save(updated)
            profile = updated
        }
    }

    func updateAvatar(_ image: UIImage, sticker: Bool = false) throws {
        try writeAvatar(image, sticker: sticker, profile: profile)
    }

    private func writeAvatar(_ image: UIImage, sticker: Bool, profile updated: UserProfile) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = sticker ? "png" : "jpg"
        let previous = profile.avatarFilename
        let basename = "avatar.\(ext)"
        let filename = previous == basename ? "avatar-\(UUID().uuidString).\(ext)" : basename
        let fit = 800 / max(image.size.width, image.size.height, 1)
        let size = sticker ? CGSize(width: image.size.width * fit, height: image.size.height * fit) : CGSize(width: 400, height: 400)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let width = size.width / max(image.size.width, 1)
            let height = size.height / max(image.size.height, 1)
            let scale = sticker ? min(width, height) : max(width, height)
            let drawSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let origin = CGPoint(x: (size.width - drawSize.width) / 2, y: (size.height - drawSize.height) / 2)
            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
        guard let data = sticker ? rendered.pngData() : rendered.jpegData(compressionQuality: 0.85) else {
            throw InspirationStoreError.imageEncodingFailed
        }
        let imageURL = folder.appendingPathComponent(filename)
        try data.write(to: imageURL, options: .atomic)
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
        if let previous, previous != filename, !previous.contains("/"), previous.hasPrefix("avatar") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(previous))
        }
    }

    private func save(_ profile: UserProfile) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(profile)
        try data.write(to: profileURL, options: .atomic)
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
