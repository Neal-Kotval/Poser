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
                     pins: ["1991", "3666", "867717053234267492", "890446157610396726", "408068416299773881", "922112092441919718", "722405596527161412", "837669599475951542", "232216924529967529"]),
        PoseCategory(title: "With a drink", aliases: ["holding a coffee", "coffee", "cup", "drinking"],
                     pins: ["1120833426002425867", "1051731319256218806", "1128222144176516756", "883409283182108059", "11610911540574936", "524458319119396302", "91760911153194531", "796081671652540514", "252764597833674037", "22095854416207081"]),
        PoseCategory(title: "Arms up", aliases: ["raised arm", "arms raised", "hand up"],
                     pins: ["1058", "0634", "1091", "1057712662502407347", "528961918754021925", "865183778420689639", "832532681159169710", "596164069472652111", "890446157610396732", "751960469076714173"])
    ]

    @MainActor private static var last: (terms: [Substring], poses: [ReferenceAsset]) = ([], [])

    /// Keeps the last answer, because the page asks again every time a card scrolls into view.
    @MainActor static func poses(matching query: String) -> [ReferenceAsset] {
        let terms = ReferenceCatalog.searchTerms(query)
        if terms != last.terms { last = (terms, find(terms, query: query)) }
        return last.poses
    }

    private static func find(_ terms: [Substring], query: String) -> [ReferenceAsset] {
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
    let stickers: [Int: Sticker]

    private typealias Found = (box: CGRect, topHalf: Bool, body: Body3D?)

    /// A library photo, where everyone was cut out ahead of time.
    static func library(_ people: [ReferenceAsset], in photo: UIImage) -> ImportInspection {
        var found: [Person] = [], stickers: [Int: Sticker] = [:]
        for (index, asset) in people.enumerated() {
            guard let sticker = asset.sticker, let body = asset.body else { continue }
            let box = sticker.frame.applying(CGAffineTransform(scaleX: 1 / sticker.source.width, y: 1 / sticker.source.height))
            found.append(Person(id: index, box: box, topHalf: hidesLegs(body, in: box)))
            stickers[index] = sticker
        }
        return ImportInspection(photo: photo, people: found, selections: [:], stickers: stickers)
    }

    private static func hidesLegs(_ body: Body3D, in box: CGRect) -> Bool {
        ![PoseJoint.leftKnee, .rightKnee].contains { body.visible[$0].map(box.contains) == true }
    }

    static func inspect(_ image: UIImage, includeStickers: Bool) async throws -> ImportInspection {
        try await Task.detached(priority: .userInitiated) {
            let normalized = image.resized(maxDimension: 1400)
            guard let pixels = normalized.cgImage else { throw InspirationStoreError.imageEncodingFailed }
            let handler = VNImageRequestHandler(cgImage: pixels)
            let detected = try posed(in: pixels, using: handler)
            var people = detected.enumerated().map { Person(id: $0.offset, box: $0.element.box, topHalf: $0.element.topHalf) }
            var selections: [Int: UIImage] = [:]
            var stickers: [Int: Sticker] = [:]
            if includeStickers, !people.isEmpty {
                let context = CIContext()
                let photo = CIImage(cgImage: pixels)
                let masks = PersonMasks.make(for: detected.map(\.body), size: photo.extent.size, using: handler, context: context)
                people = withoutStrays(people, cutOut: Set(masks.keys)).map { person in
                    Person(id: person.id, box: masks[person.id]?.box ?? person.box, topHalf: person.topHalf)
                }
                for person in people {
                    guard let mask = masks[person.id]?.image else { continue }
                    let bounds = photo.extent
                    let box = person.box
                    let subject = CGRect(x: box.minX * bounds.width, y: (1 - box.maxY) * bounds.height,
                                         width: box.width * bounds.width, height: box.height * bounds.height)
                    if let made = StickerCutout.cut(subject, from: photo, mask: mask, context: context) {
                        stickers[person.id] = Sticker(image: UIImage(cgImage: made.image), frame: made.frame, source: bounds.size)
                    }
                    if people.count > 1 {
                        let background = CIImage(color: CIColor(red: 0.18, green: 0.18, blue: 0.18)).cropped(to: bounds)
                        let alone = photo.applyingFilter("CIBlendWithMask", parameters: [
                            kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask
                        ])
                        if let output = context.createCGImage(alone, from: subject.integral) {
                            selections[person.id] = UIImage(cgImage: output)
                        }
                    }
                }
            }
            return ImportInspection(photo: normalized, people: people, selections: selections, stickers: stickers)
        }.value
    }

    /// Everyone whose pose can be copied. Vision says who is there and the 3D model says whether their pose is in the photo.
    private static func posed(in pixels: CGImage, using handler: VNImageRequestHandler) throws -> [Found] {
        let joints = VNDetectHumanBodyPoseRequest(), whole = VNDetectHumanRectanglesRequest(), upper = VNDetectHumanRectanglesRequest()
        let faces = VNDetectFaceRectanglesRequest(), labels = VNClassifyImageRequest()
        whole.upperBodyOnly = false
        upper.upperBodyOnly = true
        try handler.perform([joints])
        for request in [whole, upper, faces, labels] { VisionRunner.perform(request, on: handler) }
        func boxes(_ request: VNImageBasedRequest) -> [CGRect] {
            (request.results as? [VNDetectedObjectObservation] ?? []).map(\.boundingBox)
                .map { CGRect(x: $0.minX, y: 1 - $0.maxY, width: $0.width, height: $0.height) }
        }
        let bodies = (joints.results ?? []).map(Pose2DReader.points).compactMap(Pose2DReader.box)
            .map { $0.insetBy(dx: -max(0.035, $0.width * 0.2), dy: -$0.height * 0.11).intersection(CGRect(x: 0, y: 0, width: 1, height: 1)) }
        let spotted = agreed(whole: boxes(whole), upper: boxes(upper), bodies: bodies, faces: boxes(faces),
                             labeled: (labels.results ?? []).contains { $0.identifier == "people" && $0.confidence >= 0.35 })
        let found = spotted.sorted { $0.height > $1.height }.prefix(6).compactMap { box -> Found? in
            // Kept without a body, so the person is told the model failed and not that no one is there.
            guard let body = BodyReader.read(CIImage(cgImage: pixels), person: box) else { return (box, false, nil) }
            // The model draws a whole body even for a pair of legs, and then the head and shoulders end up outside the photo.
            let top = [body.head, body.points[.leftShoulder]!, body.points[.rightShoulder]!]
            guard top.filter(CGRect(x: 0, y: 0, width: 1, height: 1).contains).count >= 2 else { return nil }
            return (box, hidesLegs(body, in: box), body)
        }
        let tallest = found.map(\.box.height).max() ?? 0
        return found.filter { $0.box.height >= tallest * 0.5 }.sorted { $0.box.midX < $1.box.midX }
    }

    /// Where at least two of Vision's detectors see a person. Each one alone is fooled by dogs, clocks or fire hydrants.
    static func agreed(whole: [CGRect], upper: [CGRect], bodies: [CGRect], faces: [CGRect], labeled: Bool) -> [CGRect] {
        func meets(_ a: CGRect, _ b: CGRect) -> Bool {
            let shared = a.intersection(b)
            return !shared.isNull && shared.width * shared.height > 0.3 * min(a.width * a.height, b.width * b.height)
        }
        var spots: [CGRect] = []
        // Overlapping boxes are one person seen by two detectors, but two people hugging when the same detector drew both.
        for boxes in [whole, upper, bodies] {
            spots += boxes.filter { box in !spots.contains { meets($0, box) } }
        }
        return spots.filter { spot in
            let seen = [whole + upper, bodies, faces].map { $0.contains { meets($0, spot) } } + [labeled]
            return seen.filter { $0 }.count >= 2
        }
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

/// Cuts each person out on their own, even when they touch.
enum PersonMasks {
    private struct Labels {
        let width: Int, height: Int, values: [UInt8]

        init?(_ observation: VNInstanceMaskObservation?) {
            guard let mask = observation?.instanceMask, CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8,
                  CVPixelBufferLockBaseAddress(mask, .readOnly) == kCVReturnSuccess else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
            guard let address = CVPixelBufferGetBaseAddress(mask) else { return nil }
            let columns = CVPixelBufferGetWidth(mask), stride = CVPixelBufferGetBytesPerRow(mask)
            width = columns
            height = CVPixelBufferGetHeight(mask)
            values = (0..<height).flatMap { UnsafeRawBufferPointer(start: address + $0 * stride, count: columns) }
        }

        subscript(point: CGPoint) -> Int {
            let x = min(width - 1, max(0, Int(point.x * CGFloat(width)))), y = min(height - 1, max(0, Int(point.y * CGFloat(height))))
            return Int(values[y * width + x])
        }

        /// The instance most of the body is on.
        func under(_ body: Body3D) -> Int? {
            let points = body.visible.values
            var votes: [Int: Int] = [:]
            for point in points where self[point] > 0 { votes[self[point], default: 0] += 1 }
            guard let best = votes.max(by: { $0.value < $1.value }), best.value * 2 >= points.count else { return nil }
            return best.key
        }
    }

    /// The lift has the crisp edges but keeps people who touch in one piece, so each part of it goes to the closest 3D body.
    /// Vision's own person masks settle close calls, and stand in for someone the lift missed.
    static func make(for bodies: [Body3D?], size: CGSize, using handler: VNImageRequestHandler,
                     context: CIContext) -> [Int: (image: CIImage, box: CGRect)] {
        let lift = VNGenerateForegroundInstanceMaskRequest(), persons = VNGeneratePersonInstanceMaskRequest()
        for request in [lift, persons] { VisionRunner.perform(request, on: handler) }
        let lifted = Labels(lift.results?.first), separate = Labels(persons.results?.first)
        let extent = CGRect(origin: .zero, size: size)
        let own = bodies.map { $0.flatMap { separate?.under($0) } }
        let pieces = bodies.map { $0.flatMap { lifted?.under($0) } }
        var made: [Int: (image: CIImage, box: CGRect)] = [:]
        for (index, body) in bodies.enumerated() {
            guard let body, let source = pieces[index] == nil ? persons.results?.first : lift.results?.first,
                  let label = pieces[index] ?? own[index],
                  let buffer = try? source.generateScaledMaskForImage(forInstances: IndexSet(integer: label), from: handler) else { continue }
            var mask = fitted(CIImage(cvPixelBuffer: buffer), to: extent)
            let others = bodies.indices.filter { $0 != index && pieces[index] != nil && pieces[$0] == pieces[index] }
            if !others.isEmpty {
                let rivals = others.map { (body: bodies[$0]!, label: own[$0]) }
                let share = territory(of: (body, own[index]), against: rivals, size: size, separate: separate)
                mask = mask.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: fitted(share, to: extent)])
            }
            if let box = bounds(of: mask, context: context) { made[index] = (mask, box) }
        }
        return made
    }

    /// White where this body is closer than everyone it shares a piece with.
    private static func territory(of person: (body: Body3D, label: Int?), against rivals: [(body: Body3D, label: Int?)],
                                  size: CGSize, separate: Labels?) -> CIImage {
        let scale = 320 / max(size.width, size.height)
        let width = max(1, Int(size.width * scale)), height = max(1, Int(size.height * scale))
        let aspect = size.width / size.height
        func cost(_ who: (body: Body3D, label: Int?), _ point: CGPoint, _ label: Int?) -> CGFloat {
            max(-0.03, who.body.distance(to: point, aspect: aspect)) - (who.label != nil && who.label == label ? 0.1 : 0)
        }
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let point = CGPoint(x: (CGFloat(x) + 0.5) / CGFloat(width), y: (CGFloat(y) + 0.5) / CGFloat(height))
                let label = separate?[point]
                let mine = cost(person, point, label)
                if rivals.allSatisfy({ mine <= cost($0, point, label) }) { pixels[y * width + x] = 255 }
            }
        }
        return CIImage(bitmapData: Data(pixels), bytesPerRow: width, size: CGSize(width: width, height: height), format: .L8, colorSpace: nil)
    }

    private static func fitted(_ image: CIImage, to extent: CGRect) -> CIImage {
        image.clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: extent.width / image.extent.width, y: extent.height / image.extent.height))
            .cropped(to: extent)
    }

    private static func bounds(of mask: CIImage, context: CIContext) -> CGRect? {
        let scale = 320 / max(mask.extent.width, mask.extent.height)
        let width = max(1, Int(mask.extent.width * scale)), height = max(1, Int(mask.extent.height * scale))
        var pixels = [UInt8](repeating: 0, count: width * height)
        context.render(fitted(mask, to: CGRect(x: 0, y: 0, width: width, height: height)), toBitmap: &pixels, rowBytes: width,
                       bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .R8, colorSpace: nil)
        let filled = pixels.indices.filter { pixels[$0] > 127 }
        guard let top = filled.first, let bottom = filled.last else { return nil }
        let columns = filled.map { $0 % width }
        let left = columns.min()!, right = columns.max()!
        return CGRect(x: CGFloat(left) / CGFloat(width), y: CGFloat(top / width) / CGFloat(height),
                      width: CGFloat(right - left + 1) / CGFloat(width), height: CGFloat(bottom / width - top / width + 1) / CGFloat(height))
    }
}
