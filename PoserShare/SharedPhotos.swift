import Foundation

/// Photos sent from another app's share menu. The share menu runs outside Poser, so they wait in a folder both can open.
enum SharedPhotos {
    static let link = URL(string: "poser-share://import")!

    static var folder: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "PoserAppGroup") as? String else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appending(path: "Shared", directoryHint: .isDirectory)
    }

    static func add(_ data: Data, to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appending(path: UUID().uuidString), options: .atomic)
    }

    /// Oldest first.
    static func waiting(in folder: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey],
                                                                  options: .skipsHiddenFiles)) ?? []
        func added(_ file: URL) -> Date { (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        return files.sorted { added($0) < added($1) }
    }
}
