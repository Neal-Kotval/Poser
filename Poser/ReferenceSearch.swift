import Foundation
import UIKit
import Vision
import ImageIO

/// Matches a scene scan against the bundled references and saved inspiration, on device.
enum ReferenceSearch {
    static func sceneMatches(for image: UIImage, inspiration: [SceneCandidate], limit: Int = 24,
                             preferredSettings: [String: Double]? = nil) async -> [SceneMatch] {
        let settings: [String: Double]
        if let preferredSettings {
            settings = preferredSettings
        } else {
            settings = SceneIntent.settings(for: await SceneIntent.labels(for: image))
        }
        let references = ReferenceCatalog.items.filter { settings[$0.setting ?? ""] != nil }
        let settingByID = Dictionary(references.map { ($0.id, $0.setting ?? "") },
                                     uniquingKeysWith: { first, _ in first })
        var ranked = await rankCatalogReferences(references, against: image, limit: limit) { match in
            SceneMatch(id: match.id,
                       score: 0.4 * match.score + 0.6 * (settings[settingByID[match.id] ?? ""] ?? 0),
                       explanation: "Related environment idea")
        }
        if ranked.isEmpty {
            ranked = await rankCatalogReferences(ReferenceCatalog.items, against: image, limit: limit)
        }
        let saved = await SceneMatcher.rank(scene: image, candidates: inspiration)
        return Array((ranked + saved).sorted { $0.score > $1.score }.prefix(limit))
    }

    private static func rankCatalogReferences(
        _ references: [ReferenceAsset],
        against scene: UIImage,
        limit: Int,
        transform: (SceneMatch) -> SceneMatch = { $0 }
    ) async -> [SceneMatch] {
        var top: [SceneMatch] = []
        var seen = Set<UUID>()
        let batchSize = 24
        var index = 0
        while index < references.count {
            let end = min(index + batchSize, references.count)
            let slice = references[index..<end]
            index = end
            let batch: [SceneCandidate] = autoreleasepool {
                slice.compactMap { reference in
                    guard seen.insert(reference.id).inserted,
                          let preview = reference.preview else { return nil }
                    return SceneCandidate(id: reference.id, image: preview)
                }
            }
            guard !batch.isEmpty else { continue }
            let scored = await SceneMatcher.rank(scene: scene, candidates: batch, allowFeaturePrints: false)
                .map(transform)
            top.append(contentsOf: scored)
            top.sort { left, right in
                if abs(left.score - right.score) < 0.0001 {
                    return left.id.uuidString < right.id.uuidString
                }
                return left.score > right.score
            }
            if top.count > limit {
                top.removeSubrange(limit...)
            }
        }
        return top
    }

}

/// Vision's broad scene labels become search terms that exist in the reference catalog.
/// This is useful for object-only scans, where the catalog photos also include people.
enum SceneIntent {
    static func labels(for image: UIImage) async -> [String] {
        await Task.detached(priority: .userInitiated) {
            guard let cgImage = image.cgImage else { return [] }
            let request = VNClassifyImageRequest()
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: CGImagePropertyOrientation(image.imageOrientation))
            guard (try? handler.perform([request])) != nil else { return [] }
            return (request.results ?? []).prefix(30)
                .filter { $0.confidence >= 0.12 }
                .map(\.identifier)
        }.value
    }

    static func settings(for labels: [String]) -> [String: Double] {
        var scores: [String: Double] = [:]
        func prefer(_ setting: String, _ score: Double) {
            scores[setting] = max(scores[setting] ?? 0, score)
        }
        for raw in labels {
            let label = raw.lowercased().replacingOccurrences(of: "_", with: " ")
            let words = Set(label.split(whereSeparator: { !$0.isLetter }).map(String.init))
            func has(_ terms: [String]) -> Bool {
                terms.contains { $0.contains(" ") ? label.contains($0) : words.contains($0) }
            }
            if has(["chair", "stool", "table", "tableware", "furniture", "restaurant", "cafe", "coffee", "dining", "kitchen", "interior"]) {
                prefer("cafe", 1)
                prefer("window", 0.65)
            }
            if has(["window", "curtain", "sofa", "couch"]) {
                prefer("window", 1)
                prefer("cafe", 0.7)
            }
            if has(["bench"]) { prefer("park", 1); prefer("garden", 0.65) }
            if has(["beach", "ocean", "sea", "sand"]) { prefer("beach", 1); prefer("waterfront", 0.7) }
            if has(["lake", "river", "waterfront"]) { prefer("waterfront", 1); prefer("landscape", 0.6) }
            if has(["street", "road", "sidewalk", "city"]) { prefer("street", 1); prefer("wall", 0.5) }
            if has(["forest", "tree", "grass", "park"]) { prefer("park", 1); prefer("garden", 0.75) }
            if has(["stair", "step"]) { prefer("stairs", 1) }
            if has(["brick wall", "stone wall"]) { prefer("wall", 1) }
        }
        return scores
    }
}
