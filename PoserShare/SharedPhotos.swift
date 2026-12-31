import Foundation

/// Photos and Pinterest links sent from another app's share menu. The share menu runs outside Poser, so they wait in a folder both can open.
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

    /// Pinterest shares a link and never the photo, so Poser loads the photo from it.
    static func pin(in data: Data) -> URL? {
        guard data.count < 2048, let url = URL(string: String(decoding: data, as: UTF8.self)), isPin(url) else { return nil }
        return url
    }

    static func isPin(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host()?.lowercased() else { return false }
        return host == "pin.it" || host.wholeMatch(of: /([a-z]+\.)?pinterest\.(com|[a-z]{2}|com?\.[a-z]{2})/) != nil
    }

    /// Oldest first.
    static func waiting(in folder: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey],
                                                                  options: .skipsHiddenFiles)) ?? []
        func added(_ file: URL) -> Date { (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        return files.sorted { added($0) < added($1) }
    }
}
