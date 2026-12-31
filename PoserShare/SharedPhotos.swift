import Foundation

/// Photos and links sent from another app's share menu. The share menu runs outside Poser, so they wait in a folder both can open.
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

    static func add(_ file: URL, to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: folder.appending(path: UUID().uuidString))
    }

    /// Most apps share a link and never the photo. It waits as text, and Poser loads the photo from it.
    static func page(in data: Data) -> URL? {
        guard data.count < 4096, let url = URL(string: String(decoding: data, as: UTF8.self)), url.scheme == "https", url.host() != nil else { return nil }
        return url
    }

    /// Some apps only share a sentence with the link inside it.
    static func page(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let links = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url) ?? []
        return links.lazy.compactMap(secure).first
    }

    static func secure(_ url: URL) -> URL? {
        guard ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        parts.scheme = "https"
        return parts.url
    }

    /// Apps whose links only come with a tiny photo, or one with a button on top of the person.
    static func appHidingPhotos(_ url: URL) -> String? {
        guard let host = url.host()?.lowercased() else { return nil }
        return ["instagram.com": "Instagram", "tiktok.com": "TikTok", "lemon8-app.com": "Lemon8"]
            .first { host == $0.key || host.hasSuffix("." + $0.key) }?.value
    }

    /// Oldest first.
    static func waiting(in folder: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey],
                                                                  options: .skipsHiddenFiles)) ?? []
        func added(_ file: URL) -> Date { (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        return files.sorted { added($0) < added($1) }
    }
}
