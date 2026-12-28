import CoreImage.CIFilterBuiltins
import Foundation
import UIKit
import Vision

/// Matches a scene scan against the bundled references and saved inspiration, on device.
enum ReferenceSearch {
    struct PoseCategory: Identifiable {
        let title: String
        let aliases: [String]
        let pins: [String]

        var id: String { title }

        var references: [ReferenceAsset] {
            let featured = pins.compactMap { ReferenceCatalog.byPin[$0] }
            let featuredIDs = Set(featured.map(\.id))
            let others = ReferenceCatalog.items.filter { $0.pose == title.lowercased() && !featuredIDs.contains($0.id) }
            return featured + others
        }
    }

    static let poseCategories = [
        PoseCategory(title: "Sitting", aliases: ["seated", "sit"], pins: ["953918764893936185", "981644050053146275"]),
        PoseCategory(title: "Standing", aliases: ["stand"], pins: ["15129348744793566"]),
        PoseCategory(title: "Leaning", aliases: ["lean"], pins: ["1071856780159805127"]),
        PoseCategory(title: "Facing away", aliases: ["back to camera", "from behind", "looking away"],
                     pins: ["867717053234267492", "890446157610396726", "408068416299773881", "922112092441919718", "722405596527161412", "837669599475951542", "232216924529967529"]),
        PoseCategory(title: "With a drink", aliases: ["holding a coffee", "coffee", "cup", "drinking"],
                     pins: ["1120833426002425867", "1051731319256218806", "1128222144176516756", "883409283182108059", "11610911540574936", "524458319119396302", "91760911153194531", "796081671652540514", "252764597833674037", "22095854416207081"]),
        PoseCategory(title: "Arms up", aliases: ["raised arm", "arms raised", "hand up"],
                     pins: ["1057712662502407347", "528961918754021925", "865183778420689639", "832532681159169710", "596164069472652111", "890446157610396732", "751960469076714173"])
    ]

    static func poses(matching query: String) -> [ReferenceAsset] {
        let terms = ReferenceCatalog.searchTerms(query)
        guard !terms.isEmpty else { return [] }
        let labeled = poseCategories.filter { category in
            ([category.title] + category.aliases).contains { name in
                let label = ReferenceCatalog.searchTerms(name)
                return terms.allSatisfy { term in label.contains { $0.hasPrefix(term) } }
            }
        }.flatMap(\.references)
        var seen = Set<UUID>()
        return (labeled + ReferenceCatalog.items(matching: nil, query: query)).filter { seen.insert($0.id).inserted }
    }

    /// Labels for every bundled reference, made ahead of time by Tools/ReferenceLibrary/scene_labels.swift.
    static let referenceLabels: [String: SceneLabels] = {
        guard let url = Bundle.main.url(forResource: "scene-labels", withExtension: "json", subdirectory: "PinterestLibrary"),
              let data = try? Data(contentsOf: url),
              let labels = try? JSONDecoder().decode([String: [String: Double]].self, from: data) else { return [:] }
        return labels.mapValues(SceneLabels.init)
    }()

    static func sceneMatches(for image: UIImage, inspiration: [SceneCandidate], limit: Int = 24) async -> [SceneMatch] {
        guard limit > 0 else { return [] }
        let ranking = Task.detached(priority: .userInitiated) {
            let matcher = SceneMatcher(scene: image)
            var matches: [SceneMatch] = []
            for reference in ReferenceCatalog.items {
                if Task.isCancelled { return [SceneMatch]() }
                let match = autoreleasepool {
                    reference.preview.map {
                        matcher.match(SceneCandidate(id: reference.id, image: $0),
                                      labels: referenceLabels[reference.assetName])
                    }
                }
                if let match { matches.append(match) }
            }
            for candidate in inspiration {
                if Task.isCancelled { return [] }
                matches.append(autoreleasepool { matcher.match(candidate) })
            }
            return Array(matches.sorted {
                $0.score == $1.score ? $0.id.uuidString < $1.id.uuidString : $0.score > $1.score
            }.prefix(limit))
        }
        return await withTaskCancellationHandler {
            await ranking.value
        } onCancel: {
            ranking.cancel()
        }
    }
}

struct ImportInspection {
    struct Person: Identifiable {
        let id: Int
        let box: CGRect
        let topHalf: Bool
    }

    let photo: UIImage
    let people: [Person]
    let selections: [Int: UIImage]
    let outlines: [Int: UIImage]

    static func inspect(_ image: UIImage, includeOutlines: Bool) async throws -> ImportInspection {
        try await Task.detached(priority: .userInitiated) {
            let normalized = image.resized(maxDimension: 1400)
            guard let pixels = normalized.cgImage else { throw InspirationStoreError.imageEncodingFailed }
            let request = VNDetectHumanBodyPoseRequest()
            let handler = VNImageRequestHandler(cgImage: pixels)
            try handler.perform([request])
            let detected = (request.results ?? []).compactMap { observation -> (box: CGRect, topHalf: Bool, points: [PoseJoint: CGPoint])? in
                let points = Pose2DReader.points(observation)
                guard let box = Pose2DReader.box(points) else { return nil }
                let legs = points[.leftKnee] != nil || points[.rightKnee] != nil
                    || points[.leftAnkle] != nil || points[.rightAnkle] != nil
                return (box, !legs, points)
            }.sorted { $0.box.midX < $1.box.midX }
            var people = detected.enumerated().map { index, person in
                let box = person.box.insetBy(dx: -max(0.035, person.box.width * 0.2), dy: -person.box.height * 0.11)
                    .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                return Person(id: index, box: box, topHalf: person.topHalf)
            }
            var selections: [Int: UIImage] = [:]
            var outlines: [Int: UIImage] = [:]
            if includeOutlines, !people.isEmpty {
                let maskRequest = VNGenerateForegroundInstanceMaskRequest()
                try? handler.perform([maskRequest])
                if let masks = maskRequest.results?.first {
                    let context = CIContext()
                    var assigned: [Int: Int] = [:]
                    for person in people.sorted(by: { $0.box.width * $0.box.height > $1.box.width * $1.box.height }) {
                        if let instance = instance(in: masks, around: detected[person.id].points), !assigned.values.contains(instance) {
                            assigned[person.id] = instance
                        }
                    }
                    people = withoutStrays(people, cutOut: Set(assigned.keys))
                    for person in people {
                        guard let instance = assigned[person.id],
                              let buffer = try? masks.generateMaskedImage(ofInstances: IndexSet(integer: instance),
                                                                           from: handler, croppedToInstancesExtent: false)
                        else { continue }
                        let cutout = CIImage(cvPixelBuffer: buffer)
                        let bounds = cutout.extent
                        let expanded = cutout.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 5])
                        let outline = CIFilter.blendWithAlphaMask()
                        outline.inputImage = CIImage(color: .white).cropped(to: bounds)
                        outline.backgroundImage = CIImage(color: .clear).cropped(to: bounds)
                        outline.maskImage = expanded
                        if let stroke = outline.outputImage,
                           let output = context.createCGImage(cutout.composited(over: stroke), from: bounds) {
                            outlines[person.id] = UIImage(cgImage: output)
                        }
                        if people.count > 1 {
                            let box = person.box
                            let crop = CGRect(x: box.minX * bounds.width, y: (1 - box.maxY) * bounds.height,
                                              width: box.width * bounds.width, height: box.height * bounds.height)
                            let background = CIImage(color: CIColor(red: 0.18, green: 0.18, blue: 0.18)).cropped(to: bounds)
                            if let output = context.createCGImage(cutout.composited(over: background), from: crop.integral) {
                                selections[person.id] = UIImage(cgImage: output)
                            }
                        }
                    }
                }
            }
            return ImportInspection(photo: normalized, people: people, selections: selections, outlines: outlines)
        }.value
    }

    /// Someone without a cutout of their own is usually a bystander at the edge, or the same person found twice.
    static func withoutStrays(_ people: [Person], cutOut: Set<Int>) -> [Person] {
        let found = people.filter { cutOut.contains($0.id) }
        guard let tallest = found.map(\.box.height).max() else { return people }
        return people.filter { person in
            if cutOut.contains(person.id) { return true }
            let area = person.box.width * person.box.height
            let covered = found.contains {
                let shared = $0.box.intersection(person.box)
                return !shared.isNull && shared.width * shared.height > area * 0.5
            }
            return !covered && person.box.height >= tallest * 0.5
        }
    }

    private static func instance(in observation: VNInstanceMaskObservation, around points: [PoseJoint: CGPoint]) -> Int? {
        let mask = observation.instanceMask
        guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8 else { return nil }
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(mask) else { return nil }
        let width = CVPixelBufferGetWidth(mask)
        let height = CVPixelBufferGetHeight(mask)
        let stride = CVPixelBufferGetBytesPerRow(mask)
        var votes: [Int: Int] = [:]
        for point in points.values {
            let x = min(width - 1, max(0, Int(point.x * CGFloat(width))))
            let y = min(height - 1, max(0, Int(point.y * CGFloat(height))))
            let label = Int(address.load(fromByteOffset: y * stride + x, as: UInt8.self))
            if observation.allInstances.contains(label) { votes[label, default: 0] += 1 }
        }
        return votes.max { $0.value < $1.value }?.key
    }

    func image(for person: Person) -> UIImage {
        if let selected = selections[person.id] { return selected }
        guard people.count > 1, let pixels = photo.cgImage else { return photo }
        let width = CGFloat(pixels.width)
        let height = CGFloat(pixels.height)
        let bounds = CGRect(x: person.box.minX * width, y: person.box.minY * height,
                            width: person.box.width * width, height: person.box.height * height)
        return pixels.cropping(to: bounds.integral).map { UIImage(cgImage: $0) } ?? photo
    }
}
