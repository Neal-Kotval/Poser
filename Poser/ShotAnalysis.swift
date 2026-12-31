import CoreImage
import Foundation
import UIKit
import Vision
import ImageIO

struct ShotRecipe: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let camera: String
    let pose: String
    let light: String
    let framing: String
    let tags: [String]

    static let presets: [ShotRecipe] = [
        .init(id: "street", title: "Street portrait", subtitle: "Make the city your backdrop", symbol: "building.2.crop.circle", camera: "Move until the subject fills the same part of the frame as the reference.", pose: "Stand a step from the wall. Turn your shoulders 30° and look past the lens.", light: "Face toward open sky; keep bright windows to one side.", framing: "Place the face near an upper third. Leave space in the direction of the gaze.", tags: ["street", "building", "city", "outdoor"]),
        .init(id: "nature", title: "Among the trees", subtitle: "A portrait with natural depth", symbol: "tree", camera: "Match the subject's size and the background lines in the reference.", pose: "Walk slowly toward the camera or lean against a tree.", light: "Look for open shade. Keep patches of direct sun off the face.", framing: "Put the subject in the middle third with foliage on both sides.", tags: ["tree", "forest", "garden", "plant", "nature", "outdoor"]),
        .init(id: "cafe", title: "Window light", subtitle: "A relaxed indoor portrait", symbol: "cup.and.saucer", camera: "Move until the table and subject match the reference framing.", pose: "Turn toward the window, rest one arm on the table, and relax your shoulders.", light: "Put the window 45° to the subject's face. Turn off overhead lights.", framing: "Include a little foreground table and keep the eyes on the upper third.", tags: ["indoor", "restaurant", "food", "room", "cafe"]),
        .init(id: "sunset", title: "Golden outline", subtitle: "Use the last light of the day", symbol: "sun.horizon", camera: "Move until the full silhouette and horizon match the reference.", pose: "Stand sideways with a clear gap between arms and body.", light: "Place the sun behind the subject, just outside the frame.", framing: "Keep the horizon level and near the lower third.", tags: ["sunset", "sky", "beach", "water", "landscape"])
    ]
}

struct PhotoAnalysis {
    let labels: [String]
    let subjectPoint: CGPoint?
    let hasPerson: Bool
    let poseSkeleton: PoseSkeleton?
    let faceDistanceMeters: Double?
    let subjectBox: CGRect?
    let geometry: ShotGeometry
    var shotSpec: ShotSpec
    let summary: String
    let recipe: ShotRecipe
    let light: PhotoLight?
    /// Head and torso joints in photo coordinates. Their spacing shows subject size even when
    /// the body runs past the edge, where an outline stops growing.
    let torsoJoints: [PoseJoint: CGPoint]
    /// The one on the right, when two people pose together. Everything else is about the one on the left.
    var partner: ShotSpec? = nil
    /// From left to right.
    var people: [ShotSpec] { [shotSpec] + [partner].compactMap { $0 } }
}

/// Where a face points, in degrees. Seen straight on, both are zero.
struct FaceTurn: Codable, Equatable {
    /// Positive to their left.
    let yaw: Double
    /// Positive when they look down.
    let pitch: Double

    init(yaw: Double, pitch: Double) {
        self.yaw = yaw
        self.pitch = pitch
    }

    init?(_ face: VNFaceObservation) {
        guard let yaw = face.yaw?.doubleValue, let pitch = face.pitch?.doubleValue else { return nil }
        self.init(yaw: yaw * 180 / .pi, pitch: pitch * 180 / .pi)
    }
}

enum FaceLight {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Whether a detected face is the subject's. A box alone also covers the wall around a raised arm.
    static func belongs(_ face: CGRect, outline: [CGPoint], personBox: CGRect?) -> Bool {
        let center = CGPoint(x: face.midX, y: face.midY)
        if outline.count >= 3 { return ShotSpecEstimator.jointsInside(outline, [center]) == 1 }
        return personBox?.contains(center) ?? true
    }

    /// How much brighter the face is than the whole photo, in stops. Negative means darker.
    /// `faceBox` is normalized with a top-left origin and `image` is already upright.
    static func stops(in image: CIImage, faceBox: CGRect) -> Double? {
        let frame = image.extent
        let face = CGRect(x: frame.minX + faceBox.minX * frame.width, y: frame.minY + (1 - faceBox.maxY) * frame.height,
                          width: faceBox.width * frame.width, height: faceBox.height * frame.height)
        // The middle of the box, to leave out hair and background.
        let inner = face.insetBy(dx: face.width * 0.22, dy: face.height * 0.22).intersection(frame)
        guard !inner.isNull, inner.width >= 12, inner.height >= 12,
              let faceLevel = level(of: image, in: inner), let sceneLevel = level(of: image, in: frame) else { return nil }
        return log2((faceLevel + 0.001) / (sceneLevel + 0.001))
    }

    private static func level(of image: CIImage, in rect: CGRect) -> Double? {
        guard let space = CGColorSpace(name: CGColorSpace.linearSRGB) else { return nil }
        let average = image.applyingFilter("CIAreaAverage", parameters: ["inputExtent": CIVector(cgRect: rect)])
        var pixel = [Float](repeating: 0, count: 4)
        context.render(average, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBAf, colorSpace: space)
        return max(0, Double(0.2126 * pixel[0] + 0.7152 * pixel[1] + 0.0722 * pixel[2]))
    }
}

/// Brightness in stops. Never compares one face's brightness with another's, which would
/// mistake skin tone for bad light; a face is only compared with its own other side.
struct PhotoLight: Codable, Equatable {
    let backgroundStops: Double
    /// Fraction of the background that is pure white.
    let blownBackground: Double
    /// Positive when the image-left side of the face is brighter.
    let faceSideStops: Double?

    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Shrinks a camera frame first, so it is cheap enough to run several times a second.
    static func measure(_ image: CIImage, outline: [CGPoint], subjectBox: CGRect?) -> PhotoLight? {
        let longest = max(image.extent.width, image.extent.height)
        guard longest > 0 else { return nil }
        let scale = min(1, 512 / longest)
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return context.createCGImage(small, from: small.extent).flatMap {
            measure(UIImage(cgImage: $0), outline: outline, subjectBox: subjectBox, faceBox: nil)
        }
    }

    static func measure(_ image: UIImage, outline: [CGPoint], subjectBox: CGRect?, faceBox: CGRect?) -> PhotoLight? {
        let side = 512
        var pixels = [UInt8](repeating: 0, count: side * side)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.translateBy(x: 0, y: CGFloat(side))
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
            UIGraphicsPopContext()
            return true
        }
        guard drawn else { return nil }

        let subject = CGMutablePath()
        if outline.count >= 3 {
            subject.addLines(between: outline)
            subject.closeSubpath()
        } else if let box = subjectBox ?? faceBox {
            subject.addRect(box)
        }
        var total = 0.0, count = 0.0, blown = 0.0
        for y in stride(from: 0, to: side, by: 4) {
            for x in stride(from: 0, to: side, by: 4) {
                let point = CGPoint(x: (CGFloat(x) + 0.5) / CGFloat(side), y: (CGFloat(y) + 0.5) / CGFloat(side))
                if subject.contains(point) { continue }
                let value = pixels[y * side + x]
                total += linear(value)
                count += 1
                if value >= 250 { blown += 1 }
            }
        }
        // A subject filling the frame leaves too little background to judge.
        guard count >= 800 else { return nil }
        return PhotoLight(backgroundStops: log2(total / count + 0.001), blownBackground: blown / count,
                          faceSideStops: faceBox.flatMap { faceSide($0, pixels: pixels, side: side) })
    }

    private static func faceSide(_ box: CGRect, pixels: [UInt8], side: Int) -> Double? {
        // The middle of the box, to leave out hair and background.
        let inner = box.insetBy(dx: box.width * 0.2, dy: box.height * 0.2)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !inner.isNull else { return nil }
        let columns = Int(inner.minX * CGFloat(side))..<Int(inner.maxX * CGFloat(side))
        let rows = Int(inner.minY * CGFloat(side))..<Int(inner.maxY * CGFloat(side))
        guard columns.count >= 12, rows.count >= 12 else { return nil }
        let half = columns.count / 2
        var left = 0.0, right = 0.0
        for y in rows {
            for offset in 0..<half {
                left += linear(pixels[y * side + columns.lowerBound + offset])
                right += linear(pixels[y * side + columns.upperBound - 1 - offset])
            }
        }
        let area = Double(half * rows.count)
        return log2((left / area + 0.001) / (right / area + 0.001))
    }

    private static func linear(_ value: UInt8) -> Double { pow(Double(value) / 255, 2.2) }
}

enum PoseJoint: String, CaseIterable, Codable {
    case nose, neck
    case leftShoulder, rightShoulder, leftElbow, rightElbow, leftWrist, rightWrist
    case leftHip, rightHip, leftKnee, rightKnee, leftAnkle, rightAnkle

    /// The same joint on the other side.
    var mirrored: PoseJoint {
        let name = rawValue.hasPrefix("left") ? "right" + rawValue.dropFirst(4) : rawValue.hasPrefix("right") ? "left" + rawValue.dropFirst(5) : rawValue
        return PoseJoint(rawValue: name) ?? self
    }
}

struct PoseSkeleton: Codable {
    let points: [PoseJoint: CGPoint]

    subscript(_ joint: PoseJoint) -> CGPoint? { points[joint] }

    /// Supplies a complete outline for the illustrated guide without changing
    /// which joints Vision actually found for scoring or pose cues.
    func displayingMissingJoints(fallback: PoseSkeleton? = nil) -> PoseSkeleton {
        guard let leftShoulder = points[.leftShoulder],
              let rightShoulder = points[.rightShoulder] else { return self }
        let example = fallback ?? Self.example(for: ShotRecipe.presets[1])
        let shoulderCenter = CGPoint(x: (leftShoulder.x + rightShoulder.x) / 2,
                                     y: (leftShoulder.y + rightShoulder.y) / 2)
        let exampleShoulderCenter = CGPoint(
            x: ((example[.leftShoulder]?.x ?? 0.38) + (example[.rightShoulder]?.x ?? 0.62)) / 2,
            y: ((example[.leftShoulder]?.y ?? 0.28) + (example[.rightShoulder]?.y ?? 0.28)) / 2
        )
        let signedWidth = rightShoulder.x - leftShoulder.x
        let scale = min(max(hypot(signedWidth, rightShoulder.y - leftShoulder.y) / 0.24, 0.7), 1.4)
        let horizontalScale = signedWidth < 0 ? -scale : scale
        var completed = points
        for joint in PoseJoint.allCases {
            guard let fallback = example[joint] else { continue }
            let guide = CGPoint(
                x: shoulderCenter.x + (fallback.x - exampleShoulderCenter.x) * horizontalScale,
                y: shoulderCenter.y + (fallback.y - exampleShoulderCenter.y) * scale
            )
            guard let detected = points[joint] else {
                completed[joint] = guide
                continue
            }
            // The drawing should stay legible if Vision puts a wrist or ankle far from
            // its body. Keep the unmodified detection in `points` for matching.
            let radius: CGFloat = switch joint {
            case .leftWrist, .rightWrist, .leftAnkle, .rightAnkle: 0.28
            case .leftElbow, .rightElbow, .leftKnee, .rightKnee: 0.20
            default: 1
            }
            let offset = CGVector(dx: detected.x - guide.x, dy: detected.y - guide.y)
            let length = hypot(offset.dx, offset.dy)
            if length > radius {
                completed[joint] = CGPoint(x: guide.x + offset.dx * radius / length,
                                           y: guide.y + offset.dy * radius / length)
            }
        }
        return PoseSkeleton(points: completed)
    }

    static func example(for recipe: ShotRecipe) -> PoseSkeleton {
        var points: [PoseJoint: CGPoint] = [
            .nose: CGPoint(x: 0.50, y: 0.12), .neck: CGPoint(x: 0.50, y: 0.23),
            .leftShoulder: CGPoint(x: 0.38, y: 0.28), .rightShoulder: CGPoint(x: 0.62, y: 0.28),
            .leftElbow: CGPoint(x: 0.30, y: 0.43), .rightElbow: CGPoint(x: 0.70, y: 0.43),
            .leftWrist: CGPoint(x: 0.27, y: 0.57), .rightWrist: CGPoint(x: 0.73, y: 0.57),
            .leftHip: CGPoint(x: 0.43, y: 0.55), .rightHip: CGPoint(x: 0.57, y: 0.55),
            .leftKnee: CGPoint(x: 0.42, y: 0.74), .rightKnee: CGPoint(x: 0.60, y: 0.74),
            .leftAnkle: CGPoint(x: 0.40, y: 0.94), .rightAnkle: CGPoint(x: 0.63, y: 0.94)
        ]
        if recipe.id == "street" {
            points[.rightElbow] = CGPoint(x: 0.69, y: 0.44)
            points[.rightWrist] = CGPoint(x: 0.75, y: 0.58)
            points[.leftKnee] = CGPoint(x: 0.38, y: 0.74)
        }
        return PoseSkeleton(points: points)
    }

    /// `aspect` is the photo's width over its height. Without it a wide photo squeezes every pose sideways.
    /// `second` is another pass over the same photo. It only fills in joints the first one missed.
    static func detected(from observation: VNHumanBodyPoseObservation, aspect: CGFloat,
                         second: VNHumanBodyPoseObservation? = nil) -> PoseSkeleton? {
        let names: [(PoseJoint, VNHumanBodyPoseObservation.JointName)] = [
            (.nose, .nose), (.neck, .neck),
            (.leftShoulder, .leftShoulder), (.rightShoulder, .rightShoulder),
            (.leftElbow, .leftElbow), (.rightElbow, .rightElbow),
            (.leftWrist, .leftWrist), (.rightWrist, .rightWrist),
            (.leftHip, .leftHip), (.rightHip, .rightHip),
            (.leftKnee, .leftKnee), (.rightKnee, .rightKnee),
            (.leftAnkle, .leftAnkle), (.rightAnkle, .rightAnkle)
        ]
        var raw: [PoseJoint: CGPoint] = [:]
        for (key, name) in names {
            let found = [observation, second].lazy.compactMap { try? $0?.recognizedPoint(name) }.first { $0.confidence > 0.28 }
            if let found {
                raw[key] = CGPoint(x: found.location.x * aspect, y: 1 - found.location.y)
            }
        }
        guard raw.count >= 6,
              raw[.leftShoulder] != nil, raw[.rightShoulder] != nil else { return nil }
        return normalized(raw)
    }

    static func normalized(_ raw: [PoseJoint: CGPoint]) -> PoseSkeleton? {
        guard raw.count >= 6, raw[.leftShoulder] != nil, raw[.rightShoulder] != nil else { return nil }
        let xs = raw.values.map(\.x)
        let ys = raw.values.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max() else { return nil }
        let height = max(maxY - minY, 0.1)
        let scale = min(0.82 / height, 0.64 / max(maxX - minX, 0.1))
        let centerX = (minX + maxX) / 2
        let normalized = raw.mapValues { point in
            CGPoint(x: 0.5 + (point.x - centerX) * scale,
                    y: 0.10 + (point.y - minY) * scale)
        }
        return PoseSkeleton(points: normalized)
    }

    var shortCue: String {
        for side in ["left", "right"] {
            let shoulder = side == "left" ? points[.leftShoulder] : points[.rightShoulder]
            let wrist = side == "left" ? points[.leftWrist] : points[.rightWrist]
            if let shoulder, let wrist, wrist.y < shoulder.y - 0.07 {
                return "Raise your \(side) arm"
            }
        }
        if let left = points[.leftAnkle], let right = points[.rightAnkle],
           abs(left.x - right.x) > 0.25 { return "Stand with feet apart" }
        if points[.leftWrist] != nil || points[.rightWrist] != nil { return "Match the arm positions" }
        return "Match the visible pose"
    }
}

enum AnalysisService {
    /// An import's saved cutout, made now if it isn't there yet. It tells the body model which person to read.
    private static func importedCutout(of image: UIImage) async -> BodyReader.Cutout? {
        guard ImportedStickers.file(for: image) != nil, await StickerRenderer.sticker(from: image) != nil,
              let sticker = ImportedStickers.sticker(for: image), let picture = sticker.image.uprightCIImage else { return nil }
        let frame = sticker.frame.applying(CGAffineTransform(scaleX: 1 / sticker.source.width, y: 1 / sticker.source.height))
        return BodyReader.Cutout(image: picture, frame: frame)
    }

    /// `body` is the pose worked out ahead of time for a library photo. Without one, the phone reads it itself.
    static func analyze(_ image: UIImage, imageData: Data? = nil, body known: Body3D? = nil) async throws -> PhotoAnalysis {
        guard let cgImage = image.cgImage else { throw AnalysisError.invalidImage }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        let cutout = known == nil ? await importedCutout(of: image) : nil
        return await Task.detached(priority: .userInitiated) {
            // Decode the same original photo used by ShotSpecEstimator when available, so the
            // displayed skeleton and measured setup refer to the same oriented image.
            let handler = imageData.map { VNImageRequestHandler(data: $0, orientation: orientation) }
                ?? VNImageRequestHandler(cgImage: cgImage, orientation: orientation)
            let classify = VNClassifyImageRequest()
            let person = VNDetectHumanBodyPoseRequest()
            let face = VNDetectFaceRectanglesRequest()
            let salient = VNGenerateAttentionBasedSaliencyImageRequest()
            // Vision models are not available in every simulator/runtime. Keep the
            // reference flow usable when one model cannot initialize.
            try? handler.perform([classify])
            if let error = VisionRunner.perform(person, on: handler) {
                print("[AnalysisService] 2D pose failed: \(error)")
            }
            try? handler.perform([face])
            try? handler.perform([salient])

            let observations = Array((classify.results ?? []).prefix(15))
            let labels = observations.prefix(8).map(\.identifier)
            let everyone = VNDetectHumanRectanglesRequest()
            everyone.upperBodyOnly = false
            VisionRunner.perform(everyone, on: handler)
            let uprightAspect = orientation.swapsDimensions
                ? CGFloat(cgImage.height) / CGFloat(cgImage.width) : CGFloat(cgImage.width) / CGFloat(cgImage.height)
            let main = person.results.flatMap(Pose2DReader.mainPerson)
            let subject = (everyone.results ?? []).map(\.boundingBox).max { $0.width * $0.height < $1.width * $1.height }
                .map { CGRect(x: $0.minX, y: 1 - $0.maxY, width: $0.width, height: $0.height) }
                ?? main.flatMap { Pose2DReader.box(Pose2DReader.points($0)) }.map { $0.insetBy(dx: -$0.width * 0.1, dy: -$0.height * 0.1) }
            let body = known ?? (subject ?? cutout?.frame).flatMap { BodyReader.read(CIImage(cgImage: cgImage).oriented(orientation), person: $0, cutout: cutout) }
            // Vision also finds passersby and faces on posters, so take whoever the body belongs to.
            func miss(_ person: VNHumanBodyPoseObservation) -> CGFloat {
                let seen = Pose2DReader.points(person)
                return body?.named(like: seen, aspect: uprightAspect).miss(seen, aspect: uprightAspect) ?? .infinity
            }
            // The phone's own reading is rougher, so it needs more room before Vision counts as someone else.
            let limit: CGFloat = known == nil ? 0.3 : 0.15
            let closest = (person.results ?? []).min { miss($0) < miss($1) }.flatMap { miss($0) < limit ? $0 : nil }
            let pose = body == nil ? main : closest
            // Decoding the photo another way finds joints that sat right at Vision's limit.
            let secondPass = VNDetectHumanBodyPoseRequest()
            if pose != nil, imageData != nil {
                try? VNImageRequestHandler(cgImage: cgImage, orientation: orientation).perform([secondPass])
            }
            let second = pose.flatMap { first in
                (secondPass.results ?? []).first { Pose2DReader.isSamePerson(first, $0) }
            }
            var poseSkeleton = pose.flatMap { PoseSkeleton.detected(from: $0, aspect: uprightAspect, second: second) }
            var torso = Pose2DReader.torso(pose.map(Pose2DReader.points) ?? [:])
            // An import’s own 3D body stands in only when Vision has no joints for that person.
            if let solid = known ?? (pose == nil ? body : nil), PoseMatcher.compare(reference: poseSkeleton, live: poseSkeleton) == nil,
               let skeleton = PoseSkeleton.normalized(solid.visible.mapValues { CGPoint(x: $0.x * uprightAspect, y: $0.y) }) {
                poseSkeleton = skeleton
                torso = Pose2DReader.torso(solid.visible)
            }
            let primaryFace = face.results?.max(by: {
                $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
            })
            let faceBox = primaryFace.map {
                CGRect(x: $0.boundingBox.minX, y: 1 - $0.boundingBox.maxY,
                       width: $0.boundingBox.width, height: $0.boundingBox.height)
            }
            let point: CGPoint?
            if let pose, let nose = try? pose.recognizedPoint(.nose), nose.confidence > 0.25 {
                point = CGPoint(x: nose.location.x, y: 1 - nose.location.y)
            } else if let faceBox {
                point = CGPoint(x: faceBox.midX, y: faceBox.midY)
            } else if let box = salient.results?.first?.salientObjects?.first?.boundingBox {
                point = CGPoint(x: box.midX, y: 1 - box.midY)
            } else {
                point = nil
            }
            let scores = ShotRecipe.presets.map { recipe in
                observations.reduce(Float.zero) { score, observation in
                    let label = observation.identifier.lowercased()
                    let matches = recipe.tags.filter { label.contains($0) }.count
                    return score + Float(matches) * observation.confidence
                }
            }
            let bestIndex = scores.enumerated().max(by: { $0.element < $1.element })?.offset ?? 0
            let recipe = scores[bestIndex] > 0.04 ? ShotRecipe.presets[bestIndex] : ShotRecipe.presets[0]
            let summary: String
            if observations.isEmpty && pose == nil && primaryFace == nil && point == nil {
                summary = "Image analysis is unavailable on this device. Use this shot plan as a starting point."
            } else if pose == nil && primaryFace != nil {
                summary = "We found the subject's face. Distance is approximate; set height and tilt to match the reference."
            } else if pose == nil {
                summary = "We found the main focal area and scene cues. Use this setup as a starting point."
            } else {
                summary = "We found a person in the frame. Match their position, then refine your angle and light."
            }
            var estimate = ShotSpecEstimator.estimate(cgImage: cgImage, orientation: orientation, imageData: imageData,
                                                      subjectHeightMeters: ShotSpecEstimator.defaultSubjectHeight,
                                                      pose2D: pose, reusePose2D: true)
            // Posters and album covers have faces too.
            let subjectFace = faceBox.flatMap {
                FaceLight.belongs($0, outline: estimate.spec.silhouette,
                                  personBox: estimate.spec.subjectBox?.insetBy(dx: -0.03, dy: -0.05)) ? $0 : nil
            }
            estimate.spec.faceLight = subjectFace.flatMap {
                FaceLight.stops(in: CIImage(cgImage: cgImage).oriented(orientation), faceBox: $0)
            }
            if subjectFace != nil { estimate.spec.faceTurn = primaryFace.flatMap(FaceTurn.init) }
            let light = PhotoLight.measure(image, outline: estimate.spec.silhouette,
                                           subjectBox: estimate.spec.subjectBox, faceBox: faceBox)
            estimate.spec.light = light
            estimate.spec.torsoJoints = torso
            // Vision can miss someone small or in the dark, and the guide still needs a place to go.
            estimate.spec.subjectBox = estimate.spec.subjectBox ?? body.flatMap { Pose2DReader.box($0.visible) }
            let outline = CGMutablePath()
            outline.addLines(between: estimate.spec.silhouette)
            let inPhoto = CGRect(x: 0, y: 0, width: 1, height: 1), hasOutline = estimate.spec.silhouette.count >= 3
            estimate.spec.body = body?.trimmed { hasOutline ? outline.contains($0) : inPhoto.contains($0) }
            if let body, let person = FrameMapping.boundingBox(of: estimate.spec.silhouette) ?? estimate.spec.subjectBox,
               let quick = BodyReader.quicklySettled(CIImage(cgImage: cgImage).oriented(orientation), person: person),
               quick.miss(body, aspect: uprightAspect) < 0.3 {
                estimate.spec.quickBody = quick
            }
            estimate.spec.hands = body.map { HandReader.hands(of: [$0], aspect: uprightAspect, using: handler)[0] }
            estimate.spec.seenJoints = pose.flatMap { seen in body.map { Set($0.matched(Pose2DReader.points(seen), aspect: uprightAspect).keys) } }
            estimate.spec.body = estimate.spec.body?.withoutHiddenArm(seen: estimate.spec.seenJoints, hands: estimate.spec.hands,
                                                                          outline: estimate.spec.silhouette, aspect: uprightAspect)
            let orientedSize = orientation.swapsDimensions
                ? CGSize(width: cgImage.height, height: cgImage.width)
                : CGSize(width: cgImage.width, height: cgImage.height)
            let focalMM = imageData.flatMap(LensModel.equivalentFocalLength(imageData:))
                ?? LensModel.phoneMainEquivalentMM
            let focalPixels = LensModel.focalLengthPixels(imageSize: orientedSize, equivalentMM: focalMM)
            let faceDistance = primaryFace.flatMap {
                FaceDistanceEstimator.distance(focalPixels: focalPixels,
                                               imageWidth: orientedSize.width,
                                               faceWidthFraction: $0.boundingBox.width)
            }
            #if DEBUG
            print("[ShotSpec] source \(estimate.spec.source.rawValue)\n\(estimate.diagnostics.text)")
            #endif
            let poseGeometry = ShotGeometryEstimator.estimate(observation: pose, recipe: recipe)
            let geometry = estimate.spec.shotGeometry(fallback: poseGeometry)
            return PhotoAnalysis(labels: labels, subjectPoint: point, hasPerson: pose != nil || primaryFace != nil,
                                 poseSkeleton: poseSkeleton, faceDistanceMeters: faceDistance,
                                 subjectBox: estimate.spec.subjectBox ?? faceBox,
                                 geometry: geometry, shotSpec: estimate.spec,
                                 summary: summary, recipe: recipe,
                                 light: light,
                                 torsoJoints: torso)
        }.value
    }
}

enum AnalysisError: LocalizedError {
    case invalidImage
    var errorDescription: String? {
        switch self {
        case .invalidImage: "This image could not be opened. Try another photo."
        }
    }
}
