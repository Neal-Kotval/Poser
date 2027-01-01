import Foundation
import UIKit

struct InspirationItem: Codable, Identifiable, Equatable {
    let id: UUID
    let title: String
    let source: String
    let createdAt: Date
    let filename: String
    var needsReview: Bool? = nil
    var subjectIsolated: Bool? = nil
    var sceneLabels: [String: Double]? = nil
    /// Two people copied together, from left to right.
    var pair: [Body3D]? = nil
    /// Together they are wider than they are tall.
    var isWide: Bool? = nil
    var isDuo: Bool { pair != nil }
}

enum InspirationSource: Equatable {
    case photoLibrary

    var label: String {
        switch self {
        case .photoLibrary: "Photo library"
        }
    }
}

enum InspirationStoreError: LocalizedError {
    case imageEncodingFailed

    var errorDescription: String? {
        switch self {
        case .imageEncodingFailed: "This photo could not be saved to your inspiration library."
        }
    }
}

extension Error {
    /// Says what to do next instead of showing the system's own wording.
    func message(or fallback: String) -> String {
        (self as? CocoaError)?.code == .fileWriteOutOfSpace
            ? "Your iPhone is out of storage. Free up some space, then try again." : fallback
    }
}

extension UIImage {
    func resized(maxDimension: CGFloat) -> UIImage {
        let ratio = min(1, maxDimension / max(size.width, size.height, 1))
        let renderSize = CGSize(width: max(1, size.width * ratio), height: max(1, size.height * ratio))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: renderSize, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: renderSize))
        }
    }

    func resizedJPEGData(maxDimension: CGFloat, quality: CGFloat) -> Data? {
        resized(maxDimension: maxDimension).jpegData(compressionQuality: quality)
    }
}

@MainActor
final class InspirationStore: ObservableObject {
    @Published private var library: [InspirationItem] = []
    var items: [InspirationItem] { library.filter { $0.needsReview != true } }
    func items(including waiting: [UUID]) -> [InspirationItem] { library.filter { $0.needsReview != true || waiting.contains($0.id) } }
    var pending: [InspirationItem] { library.filter { $0.needsReview == true } }

    private var folder: URL
    private var indexURL: URL { folder.appendingPathComponent("library.json") }
    /// The last removed photos, kept until the next removal or launch.
    private var undoFolder: URL { folder.appendingPathComponent("Removed", isDirectory: true) }
    private let fileManager: FileManager
    private(set) var clearGeneration = 0
    private let imageCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 24
        cache.totalCostLimit = 40 * 1024 * 1024
        return cache
    }()

    init(folder: URL, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.folder = folder
        open(folder)
    }

    /// Shows the photos kept in another folder. Imports and undos that were under way stop, so they can't land in the wrong one.
    func open(_ folder: URL) {
        self.folder = folder
        clearGeneration += 1
        imageCache.removeAllObjects()
        try? fileManager.removeItem(at: undoFolder)
        library = StorePersistence.decodeOrBackup([InspirationItem].self, from: indexURL, fileManager: fileManager) ?? []
        LockedFiles.protect(folder)
    }

    @discardableResult
    func add(_ image: UIImage, source: InspirationSource, originalData: Data? = nil,
             needsReview: Bool = false, replacing: InspirationItem? = nil,
             subjectIsolated: Bool = false, sceneLabels: [String: Double]? = nil, pair: [Body3D]? = nil) throws -> InspirationItem {
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: nil)
        let id = UUID()
        let filename = "\(id.uuidString).jpg"
        guard let data = image.resizedJPEGData(maxDimension: 1600, quality: 0.82) else {
            throw InspirationStoreError.imageEncodingFailed
        }
        let imageURL = folder.appendingPathComponent(filename)
        let originalURL = folder.appendingPathComponent("\(id.uuidString).original")
        let item = InspirationItem(
            id: id,
            title: replacing?.title ?? "Reference \(library.count + 1)",
            source: source.label,
            createdAt: Date(),
            filename: filename, needsReview: needsReview, subjectIsolated: subjectIsolated ? true : nil,
            sceneLabels: sceneLabels ?? replacing?.sceneLabels, pair: pair,
            isWide: pair.map { Body3D.isWide($0, aspect: image.size.width / max(image.size.height, 1)) }
        )
        let updated = [item] + library.filter { $0.id != replacing?.id }
        do {
            try data.write(to: imageURL, options: .lockedWithPhone)
            if let originalData { try originalData.write(to: originalURL, options: .lockedWithPhone) }
            try JSONEncoder().encode(updated).write(to: indexURL, options: .lockedWithPhone)
            library = updated
            ImportedStickers.link(image, to: stickerURL(id))
            if let replacing { deleteFiles([replacing]) }
        } catch {
            try? fileManager.removeItem(at: imageURL)
            try? fileManager.removeItem(at: originalURL)
            throw error
        }
        return item
    }

    func image(for item: InspirationItem) -> UIImage? {
        let key = item.filename as NSString
        if let cached = imageCache.object(forKey: key) { return cached }
        guard let image = UIImage(contentsOfFile: folder.appendingPathComponent(item.filename).path) else { return nil }
        ImportedStickers.link(image, to: stickerURL(item.id))
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        imageCache.setObject(image, forKey: key, cost: cost)
        return image
    }

    private func stickerURL(_ id: UUID) -> URL {
        folder.appendingPathComponent("\(id.uuidString).sticker")
    }

    /// Original bytes preserve EXIF lens and depth metadata for later shot analysis.
    func originalData(for item: InspirationItem) -> Data? {
        try? Data(contentsOf: folder.appendingPathComponent("\(item.id.uuidString).original"))
    }

    func poseImage(for item: InspirationItem) -> UIImage? {
        if item.subjectIsolated != true, let original = originalData(for: item), let image = UIImage(data: original) {
            ImportedStickers.link(image, to: stickerURL(item.id))
            return image
        }
        return image(for: item)
    }

    func remove(_ item: InspirationItem) throws {
        try remove(ids: [item.id])
    }

    func clearSaved() throws {
        if fileManager.fileExists(atPath: folder.path) { try fileManager.removeItem(at: folder) }
        clearGeneration += 1
        imageCache.removeAllObjects()
        library = []
    }

    func removeForUndo(ids: Set<UUID>) throws -> () throws -> Void {
        let removed = library.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return {} }
        let names = removed.flatMap { [$0.filename, "\($0.id.uuidString).original"] }
            .filter { fileManager.fileExists(atPath: folder.appendingPathComponent($0).path) }
        try? fileManager.removeItem(at: undoFolder)
        try fileManager.createDirectory(at: undoFolder, withIntermediateDirectories: true)
        for name in names {
            try fileManager.copyItem(at: folder.appendingPathComponent(name), to: undoFolder.appendingPathComponent(name))
        }
        let generation = clearGeneration
        try remove(ids: ids)
        return { [weak self] in
            guard let self, generation == self.clearGeneration else { return }
            let current = Set(self.library.map(\.id))
            let missing = removed.filter { !current.contains($0.id) }
            guard !missing.isEmpty else { return }
            do {
                for name in names {
                    try self.fileManager.copyItem(at: self.undoFolder.appendingPathComponent(name), to: self.folder.appendingPathComponent(name))
                }
                try self.persist((self.library + missing).sorted { $0.createdAt > $1.createdAt })
            } catch {
                self.deleteFiles(missing)
                throw error
            }
            try? self.fileManager.removeItem(at: self.undoFolder)
        }
    }

    @discardableResult
    func setNeedsReview(_ needsReview: Bool, for item: InspirationItem, sceneLabels: [String: Double]? = nil) throws -> InspirationItem? {
        guard let index = library.firstIndex(where: { $0.id == item.id }) else { return nil }
        var updated = library
        updated[index].needsReview = needsReview
        if let sceneLabels { updated[index].sceneLabels = sceneLabels }
        try persist(updated)
        return updated[index]
    }

    func fillMissingLabels() async {
        let generation = clearGeneration
        let missing = items.filter { $0.sceneLabels == nil }
        guard !missing.isEmpty else { return }
        var found: [UUID: [String: Double]] = [:]
        for item in missing {
            let url = folder.appendingPathComponent(item.filename)
            let labels = await Task.detached(priority: .utility) {
                (try? Data(contentsOf: url)).map(ReferenceSearch.classify) ?? [:]
            }.value
            guard generation == clearGeneration else { return }
            found[item.id] = labels
        }
        var updated = library
        var changed = false
        for index in updated.indices {
            if let labels = found[updated[index].id], updated[index].sceneLabels == nil {
                updated[index].sceneLabels = labels
                changed = true
            }
        }
        if changed { try? persist(updated) }
    }

    func remove(ids: Set<UUID>) throws {
        let removed = library.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        let updated = library.filter { !ids.contains($0.id) }
        // Commit the index once for the whole selection before deleting files.
        try persist(updated)
        deleteFiles(removed)
    }

    private func persist(_ updated: [InspirationItem]) throws {
        try JSONEncoder().encode(updated).write(to: indexURL, options: .lockedWithPhone)
        library = updated
    }

    private func deleteFiles(_ removed: [InspirationItem]) {
        for item in removed { imageCache.removeObject(forKey: item.filename as NSString) }
        for item in removed {
            let imageURL = folder.appendingPathComponent(item.filename)
            let originalURL = folder.appendingPathComponent("\(item.id.uuidString).original")
            ImportedStickers.forget(stickerURL(item.id))
            for url in [imageURL, originalURL, stickerURL(item.id)] {
                do {
                    try fileManager.removeItem(at: url)
                } catch let error as CocoaError where error.code == .fileNoSuchFile {
                    continue
                } catch {
                    #if DEBUG
                    print("[InspirationStore] Failed to remove \(url.lastPathComponent): \(error.localizedDescription)")
                    #endif
                }
            }
        }
    }
}
