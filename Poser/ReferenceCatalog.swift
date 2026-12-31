import Foundation
import UIKit

/// Saved poses put together for a trip or a day out. A pose that leaves Saved stops showing here too.
struct PoseBoard: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var poses: [String] = []
    /// Where it is for, which decides the poses offered first. Optional so boards saved without it still open.
    var places: [String]?
}

@MainActor
final class ReferenceLikeStore: ObservableObject {
    @Published private(set) var likedIDs: Set<String>
    @Published private(set) var boards: [PoseBoard]
    private let defaults: UserDefaults
    static let key = "poser.referenceLikes.v1"
    static let boardsKey = "poser.boards.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        likedIDs = Set(defaults.stringArray(forKey: Self.key) ?? [])
        boards = Self.boards(in: defaults, key: Self.boardsKey)
    }

    func reload() {
        likedIDs = Set(defaults.stringArray(forKey: Self.key) ?? [])
        boards = Self.boards(in: defaults, key: Self.boardsKey)
    }

    static func boards(in defaults: UserDefaults, key: String) -> [PoseBoard] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([PoseBoard].self, from: $0) } ?? []
    }

    func setBoards(_ boards: [PoseBoard]) {
        guard let data = try? JSONEncoder().encode(boards) else { return }
        self.boards = boards
        defaults.set(data, forKey: Self.boardsKey)
    }

    /// The board used last comes first.
    func add(_ poses: [String], to board: UUID) {
        var updated = boards
        guard let index = updated.firstIndex(where: { $0.id == board }) else { return }
        for pose in poses where !updated[index].poses.contains(pose) { updated[index].poses.append(pose) }
        updated.insert(updated.remove(at: index), at: 0)
        setBoards(updated)
    }

    func isLiked(_ referenceID: String) -> Bool { likedIDs.contains(referenceID) }

    func clearSaved() {
        likedIDs = []
        boards = []
        defaults.removeObject(forKey: Self.key)
        defaults.removeObject(forKey: Self.boardsKey)
    }

    func toggle(_ referenceID: String) {
        setSaved(referenceID, !isLiked(referenceID))
    }

    func setSaved(_ referenceID: String, _ saved: Bool) {
        if saved { likedIDs.insert(referenceID) }
        else { likedIDs.remove(referenceID) }
        defaults.set(likedIDs.sorted(), forKey: Self.key)
    }
}

private enum ReferencePreviewCache {
    static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 48
        cache.totalCostLimit = 128 * 1024 * 1024
        return cache
    }()
}

/// Everyone in the library photos with more than one person, biggest first. Made ahead of time by Tools/ReferenceLibrary/people.swift.
enum BundledPeople {
    struct Person: Decodable {
        let id: UUID
        let name: String
        let frame: [Double]
        let body: [Double]
    }

    static let photos: [String: [Person]] = {
        guard let url = Bundle.main.url(forResource: "people", withExtension: "json", subdirectory: "PinterestLibrary"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: [Person]].self, from: data)) ?? [:]
    }()
    static let named = Dictionary(uniqueKeysWithValues: photos.values.joined().map { ($0.name, $0) })
    /// The photos copied by two people, from left to right. The sticker with the photo's own name has both.
    static let pairs = photos.filter { $0.value.count == 2 }.compactMapValues { people -> [Person]? in
        people.allSatisfy { $0.body.count >= Body3D.valueCount } ? people.sorted { $0.body[36] < $1.body[36] } : nil
    }
}

struct ReferenceAsset: Identifiable {
    let id: UUID
    let title: String
    let assetName: String
    /// The photo this person shares with someone else who comes first.
    var sharedPhoto: String? = nil
    let credit: String
    let license: String
    let source: URL?
    var setting: String? = nil
    var pose: String? = nil
    var holdsDrink = false
    /// The photo's name without where it came from, like "pin-", "own-" or "dupe-".
    var pin: String { String(assetName[assetName.index(after: assetName.firstIndex(of: "-") ?? assetName.startIndex)...]) }

    var tags: [ReferenceTag] {
        [setting.map { ReferenceTag(kind: .setting, value: $0) },
         pose.map { ReferenceTag(kind: .pose, value: $0) }].compactMap { $0 }
    }

    private var photoName: String { sharedPhoto ?? assetName }

    var tilt: PhotoTilt? { PhotoTilt.bundled[photoName] }

    /// The two people who copy it together, from left to right.
    var pair: [Body3D]? {
        guard let bodies = BundledPeople.pairs[assetName]?.compactMap({ Body3D(values: $0.body) }), bodies.count == 2 else { return nil }
        return bodies
    }
    var isDuo: Bool { BundledPeople.pairs[assetName] != nil }

    /// Everyone to pick from in this photo, or no one when it is only about one person or a pair.
    var people: [ReferenceAsset] {
        isDuo ? [] : (BundledPeople.photos[photoName] ?? []).compactMap { ReferenceCatalog.asset(id: $0.id) }
    }

    /// Each of the pair with the other one blanked out.
    var pairAlone: [UIImage]? {
        let images = (BundledPeople.pairs[assetName] ?? []).compactMap { loadImage(in: "alone", named: $0.name) }
        return images.count == 2 ? images : nil
    }

    /// The photo with everyone else blanked out, so reading it can't mix up two people.
    var alone: UIImage? { BundledPeople.named[assetName] == nil ? nil : loadImage(in: "alone", named: assetName) }

    var image: UIImage? { loadImage(in: "images") }
    var preview: UIImage? { loadImage(in: "previews") }
    /// Feed cards use the original bundled image, decoded off the main thread.
    /// Small previews remain available for scene matching and placeholders.
    var cachedFeedImage: UIImage? {
        guard let url = Bundle.main.url(forResource: photoName, withExtension: "jpg",
                                        subdirectory: "PinterestLibrary/images") else { return nil }
        return ReferencePreviewCache.images.object(forKey: url.path as NSString)
    }
    var feedImage: UIImage? {
        guard let url = Bundle.main.url(forResource: photoName, withExtension: "jpg",
                                        subdirectory: "PinterestLibrary/images") else { return nil }
        let key = url.path as NSString
        if let cached = ReferencePreviewCache.images.object(forKey: key) { return cached }
        guard let original = UIImage(contentsOfFile: url.path) else { return nil }
        let decoded = original.preparingForDisplay() ?? original
        let cost = decoded.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        ReferencePreviewCache.images.setObject(decoded, forKey: key, cost: cost)
        return decoded
    }
    var imageData: Data? {
        guard let url = Bundle.main.url(forResource: photoName, withExtension: "jpg",
                                        subdirectory: "PinterestLibrary/images") else { return nil }
        return try? Data(contentsOf: url)
    }

    private func loadImage(in folder: String, named name: String? = nil) -> UIImage? {
        guard let url = Bundle.main.url(
            forResource: name ?? photoName,
            withExtension: "jpg",
            subdirectory: "PinterestLibrary/\(folder)"
        ) else { return nil }
        let key = url.path as NSString
        if folder == "previews", let cached = ReferencePreviewCache.images.object(forKey: key) {
            return cached
        }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        if folder == "previews" {
            let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
            ReferencePreviewCache.images.setObject(image, forKey: key, cost: cost)
        }
        return image
    }
}

struct ReferenceTag: Hashable, Identifiable {
    enum Kind: String { case setting, pose }

    let kind: Kind
    let value: String
    var id: String { "\(kind.rawValue):\(value)" }
    var title: String { value == "cafe" ? "Café" : value.capitalized }
}

enum ReferenceCatalog {
    private struct Library: Decodable {
        let references: [Entry]
    }

    private struct Entry: Decodable {
        let id: UUID
        let pinID: String
        let title: String
        let sourceURL: URL?
        let credit: String?
        let license: String?
        let holdsDrink: Bool?
        let setting: String?
        let pose: String?
    }

    /// Every bundled photo, so ones people already saved or used still open.
    static let everything: [ReferenceAsset] = {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json", subdirectory: "PinterestLibrary"),
              let data = try? Data(contentsOf: url),
              let library = try? JSONDecoder().decode(Library.self, from: data) else { return [] }
        return library.references.flatMap { entry in
            let photo = ReferenceAsset(
                id: entry.id,
                title: entry.title,
                assetName: entry.pinID,
                credit: entry.credit ?? "Poser",
                license: entry.license ?? "Our own photo",
                source: entry.sourceURL,
                setting: entry.setting,
                pose: entry.pose,
                holdsDrink: entry.holdsDrink ?? false
            )
            if BundledPeople.pairs[entry.pinID] != nil { return [photo] }
            return [photo] + (BundledPeople.photos[entry.pinID] ?? []).filter { $0.name != entry.pinID }.map { person in
                ReferenceAsset(id: person.id, title: entry.title, assetName: person.name, sharedPhoto: entry.pinID, credit: photo.credit,
                               license: photo.license, source: photo.source, setting: entry.setting, pose: entry.pose)
            }
        }
    }()

    static let hidden: Set<String> = {
        guard let url = Bundle.main.url(forResource: "hidden", withExtension: "json", subdirectory: "PinterestLibrary"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode(Set<String>.self, from: data)) ?? []
    }()

    /// The poses worth suggesting. Photos where the person is too small to cut out are hard to copy, too.
    /// A photo of two people is in here once.
    static let items = everything.filter {
        !hidden.contains($0.assetName) && BundledStickers.frames[$0.assetName] != nil && $0.sharedPhoto == nil
    }
    static let hasDuo = items.contains(where: \.isDuo)
    /// Pairs that are wider than they are tall.
    static let wide = Set(items.filter { asset in
        guard let pair = asset.pair, let size = asset.preview?.size, size.height > 0 else { return false }
        return Body3D.isWide(pair, aspect: size.width / size.height)
    }.map(\.assetName))

    private static let itemsByID: [UUID: ReferenceAsset] = Dictionary(uniqueKeysWithValues: everything.map { ($0.id, $0) })
    static let byName = Dictionary(uniqueKeysWithValues: everything.map { ($0.assetName, $0) })
    static let byPin = Dictionary(uniqueKeysWithValues: items.map { ($0.pin, $0) })

    static func asset(id: UUID) -> ReferenceAsset? {
        itemsByID[id]
    }

    /// Adds the other people in each photo right after it, for lists that show the person and not the photo.
    static func withEveryone(_ ids: [UUID]) -> [UUID] {
        ids.flatMap { id in [id] + (asset(id: id)?.people.map(\.id).filter { $0 != id } ?? []) }
    }

    /// The poses in each place whose bodies look most like the liked ones, closest first. Tags are too loose for this:
    /// some photos tagged walking show someone sitting.
    static func similar(to liked: [ReferenceAsset], perPlace: Int = 8) -> [ReferenceAsset] {
        let targets = liked.compactMap(\.bodyShape)
        let likedIDs = Set(liked.map(\.id))
        guard !targets.isEmpty else { return [] }
        let scored = items.filter { $0.isSharp && !$0.isDuo && !likedIDs.contains($0.id) }.compactMap { asset -> (asset: ReferenceAsset, score: Int)? in
            guard let shape = asset.bodyShape else { return nil }
            // Someone cut off at the chest can match the arms of a full pose, but it is not the same shot.
            let best = targets.filter { $0.showsLegs == shape.showsLegs && $0.isPortrait == shape.isPortrait }.compactMap { PoseMatcher.compare(references: [$0], live: shape)?.score }.max() ?? 0
            return best >= 40 ? (asset, best) : nil
        }.sorted { $0.score > $1.score }
        return placeSettings.values.flatMap { settings in
            scored.filter { settings.contains($0.asset.setting ?? "") }.prefix(perPlace).map(\.asset)
        }
    }

    // Mix once per launch, so taps, filtering, and re-rendering never reshuffle
    // the feed beneath the user.
    static let feedItems = diversified(items)

    static func spacingPersonalPhotos(_ ranked: [ReferenceAsset]) -> [ReferenceAsset] {
        let personal = ranked.filter { $0.assetName.hasPrefix("own-") }
        guard !personal.isEmpty, personal.count < ranked.count else { return ranked }
        let others = ranked.filter { !$0.assetName.hasPrefix("own-") }
        var used = 0
        return ranked.indices.map { index in
            let target = ((index + 1) * personal.count + ranked.count / 2) / ranked.count
            if used < target {
                defer { used += 1 }
                return personal[used]
            }
            return others[index - used]
        }
    }

    private struct FeedGroup: Hashable {
        let setting: String
        let pose: String
    }

    static func diversified(_ references: [ReferenceAsset]) -> [ReferenceAsset] {
        let groups = Dictionary(grouping: references) {
            FeedGroup(setting: $0.setting ?? "", pose: $0.pose ?? "")
        }.mapValues { $0.shuffled() }
        let keys = groups.keys.sorted {
            ($0.setting, $0.pose) < ($1.setting, $1.pose)
        }.shuffled()
        let settingTotals = Dictionary(grouping: references, by: { $0.setting ?? "" }).mapValues(\.count)
        let poseTotals = Dictionary(grouping: references, by: { $0.pose ?? "" }).mapValues(\.count)
        var cursors: [FeedGroup: Int] = [:]
        var shownSettings: [String: Int] = [:]
        var shownPoses: [String: Int] = [:]
        var result: [ReferenceAsset] = []
        result.reserveCapacity(references.count)

        while result.count < references.count {
            var best: FeedGroup?
            var bestScore = Double.infinity
            for key in keys where cursors[key, default: 0] < groups[key, default: []].count {
                var score = 20 * Double(shownSettings[key.setting, default: 0]) / Double(settingTotals[key.setting, default: 1])
                score += 10 * Double(shownPoses[key.pose, default: 0]) / Double(poseTotals[key.pose, default: 1])
                for (distance, previous) in result.suffix(4).reversed().enumerated() {
                    if previous.setting == key.setting {
                        score += distance == 0 ? 1000 : 30 / Double(distance)
                    }
                    if previous.pose == key.pose {
                        score += distance == 0 ? 100 : 10 / Double(distance)
                    }
                }
                if score < bestScore { best = key; bestScore = score }
            }
            guard let key = best, let bucket = groups[key] else { break }
            result.append(bucket[cursors[key, default: 0]])
            cursors[key, default: 0] += 1
            shownSettings[key.setting, default: 0] += 1
            shownPoses[key.pose, default: 0] += 1
        }
        return result
    }

    static let tags: [ReferenceTag] = {
        let settings = Set(items.compactMap(\.setting)).sorted()
        let poses = Set(items.compactMap(\.pose)).sorted()
        return settings.map { ReferenceTag(kind: .setting, value: $0) }
            + poses.map { ReferenceTag(kind: .pose, value: $0) }
    }()

    static func items(matching tag: ReferenceTag?, query: String = "") -> [ReferenceAsset] {
        filter(items, matching: tag.map { [$0] } ?? [], query: query)
    }

    static func feed(matching tag: ReferenceTag?, query: String = "") -> [ReferenceAsset] {
        filter(feedItems, matching: tag.map { [$0] } ?? [], query: query)
    }

    static func feed(matching tags: Set<ReferenceTag>, query: String = "") -> [ReferenceAsset] {
        filter(feedItems, matching: tags, query: query)
    }

    private static func filter(_ references: [ReferenceAsset], matching tags: Set<ReferenceTag>, query: String) -> [ReferenceAsset] {
        let terms = searchTerms(query)
        let settings = Set(tags.filter { $0.kind == .setting }.map(\.value))
        let poses = Set(tags.filter { $0.kind == .pose }.map(\.value))
        return references.filter { asset in
            guard settings.isEmpty || settings.contains(asset.setting ?? ""),
                  poses.isEmpty || poses.contains(asset.pose ?? "") else { return false }
            let text = searchText([asset.title, asset.setting ?? "", asset.pose ?? ""].joined(separator: " "))
            return terms.allSatisfy { term in
                text.contains(term) || term.count > 2 && ("steps".hasPrefix(term) && asset.setting == "stairs"
                    || placeSettings.contains { place, settings in
                        searchText(place).hasPrefix(term) && settings.contains(asset.setting ?? "")
                    })
            }
        }
    }

    /// What each place on the Poses page covers. Searching for a place finds the same photos.
    static let placeSettings: [String: Set<String>] = [
        "Café": ["cafe"],
        "Street": ["street", "wall", "window", "stairs"],
        "Nature": ["park", "garden", "landscape"],
        "Water": ["beach", "waterfront"]
    ]

    static func searchTerms(_ value: String) -> [Substring] {
        searchText(value).split { !$0.isLetter && !$0.isNumber }
    }

    private static func searchText(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
