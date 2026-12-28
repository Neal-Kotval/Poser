import Foundation
import UIKit

/// Matches a scene scan against the bundled references and saved inspiration, on device.
enum ReferenceSearch {
    /// Labels for every bundled reference, made ahead of time by Tools/ReferenceLibrary/scene_labels.swift.
    static let referenceLabels: [String: SceneLabels] = {
        guard let url = Bundle.main.url(forResource: "scene-labels", withExtension: "json", subdirectory: "PinterestLibrary"),
              let data = try? Data(contentsOf: url),
              let labels = try? JSONDecoder().decode([String: [String: Double]].self, from: data) else { return [:] }
        return labels.mapValues(SceneLabels.init)
    }()

    static func sceneMatches(for image: UIImage, inspiration: [SceneCandidate], limit: Int = 24) async -> [SceneMatch] {
        await Task.detached(priority: .userInitiated) {
            let matcher = SceneMatcher(scene: image)
            let references = ReferenceCatalog.items.compactMap { reference in
                autoreleasepool {
                    reference.preview.map {
                        matcher.match(SceneCandidate(id: reference.id, image: $0),
                                      labels: referenceLabels[reference.assetName])
                    }
                }
            }
            let saved = inspiration.map { candidate in autoreleasepool { matcher.match(candidate) } }
            return Array((references + saved).sorted {
                $0.score == $1.score ? $0.id.uuidString < $1.id.uuidString : $0.score > $1.score
            }.prefix(limit))
        }.value
    }
}
