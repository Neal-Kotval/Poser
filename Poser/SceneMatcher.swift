import Foundation
import UIKit
import Vision
import ImageIO

struct SceneCandidate {
    let id: UUID
    let image: UIImage
}

struct SceneMatch: Identifiable {
    let id: UUID
    let score: Double
}

/// What Vision recognizes in a photo ("beach", "stairs", "foliage"), comparable between photos.
struct SceneLabels {
    private let weights: [String: Double]

    init(_ confidences: [String: Double]) {
        // The square root keeps one dominant label from hiding the smaller ones that describe the place.
        let length = sqrt(confidences.values.reduce(0, +))
        weights = length > 0 ? confidences.mapValues { sqrt($0) / length } : [:]
    }

    init(image: UIImage) {
        let request = VNClassifyImageRequest()
        if let cgImage = image.cgImage {
            try? VNImageRequestHandler(cgImage: cgImage, orientation: CGImagePropertyOrientation(image.imageOrientation))
                .perform([request])
        }
        self.init(Dictionary((request.results ?? []).filter { $0.confidence > 0.01 }
            .map { ($0.identifier, Double($0.confidence)) }, uniquingKeysWith: max))
    }

    func similarity(to other: SceneLabels) -> Double {
        weights.reduce(0) { $0 + $1.value * (other.weights[$1.key] ?? 0) }
    }
}

/// Ranks photos by how well they fit a scanned place: mostly the kind of place, then its light and color.
/// When Vision can't label the scan (including some simulators), light and color decide alone.
struct SceneMatcher {
    static let placeWeight = 0.6
    private let labels: SceneLabels
    private let signature: SceneSignature

    init(scene: UIImage) {
        labels = SceneLabels(image: scene)
        signature = SceneSignature(image: scene)
    }

    func match(_ candidate: SceneCandidate, labels candidateLabels: SceneLabels? = nil) -> SceneMatch {
        let place = labels.similarity(to: candidateLabels ?? SceneLabels(image: candidate.image))
        let look = signature.similarity(to: SceneSignature(image: candidate.image))
        return SceneMatch(id: candidate.id, score: Self.placeWeight * place + (1 - Self.placeWeight) * look)
    }
}

private struct SceneSignature {
    private let tiles: [SIMD3<Double>]
    private let meanLight: Double
    private let contrast: Double

    init(image: UIImage) {
        let side = 24
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let upright = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            // UIImage.draw applies imageOrientation before the spatial tiles
            // are sampled. Camera photos commonly arrive as .right.
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let didDraw: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let cgImage = upright.cgImage,
                  let base = buffer.baseAddress,
                  let context = CGContext(data: base, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard didDraw else {
            tiles = Array(repeating: SIMD3<Double>(0, 0, 0), count: 8)
            meanLight = 0
            contrast = 0
            return
        }

        var sums = Array(repeating: SIMD3<Double>(0, 0, 0), count: 9)
        var counts = Array(repeating: 0.0, count: 9)
        var lightSum = 0.0
        var lightSquared = 0.0
        for y in 0..<side {
            for x in 0..<side {
                let offset = (y * side + x) * 4
                let alpha = max(Double(bytes[offset + 3]) / 255, 0.01)
                let rgb = SIMD3<Double>(Double(bytes[offset]) / 255 / alpha,
                                        Double(bytes[offset + 1]) / 255 / alpha,
                                        Double(bytes[offset + 2]) / 255 / alpha)
                let tile = (y / 8) * 3 + x / 8
                sums[tile] += rgb
                counts[tile] += 1
                let light = 0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z
                lightSum += light
                lightSquared += light * light
            }
        }
        // Keep the center tile out: it often contains a person, while the
        // surrounding tiles describe the location a user can recreate.
        tiles = (0..<9).filter { $0 != 4 }.map { sums[$0] / max(counts[$0], 1) }
        meanLight = lightSum / Double(side * side)
        contrast = sqrt(max(0, lightSquared / Double(side * side) - meanLight * meanLight))
    }

    func similarity(to other: SceneSignature) -> Double {
        let tileDistances = zip(tiles, other.tiles).map { left, right in
            simd_length(left - right) / sqrt(3)
        }
        let spatial = max(0, 1 - tileDistances.reduce(0, +) / Double(max(tileDistances.count, 1)))
        let light = max(0, 1 - abs(meanLight - other.meanLight))
        let contrastScore = max(0, 1 - abs(contrast - other.contrast))
        return 0.62 * spatial + 0.25 * light + 0.13 * contrastScore
    }
}
