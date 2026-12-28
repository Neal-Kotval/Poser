import CoreGraphics
import Foundation
import FoundationModels
import UIKit
import Vision

/// Tips built only from Vision measurements. Runs offline and never sends a photo anywhere.
enum LocalShotCoach {
    /// Nil when nothing could be measured; empty when everything measured already matches.
    /// Pass `guide` for a shot taken with the live outline, so tips aim at where it was drawn.
    static func tips(reference: PhotoAnalysis, shot: PhotoAnalysis, guide: PoseGuidePlacement? = nil) -> [String]? {
        let match = PoseMatcher.compare(reference: reference.poseSkeleton, live: shot.poseSkeleton)
        return tips(reference: reference.shotSpec.withSubjectBox(reference.subjectBox),
                    shot: shot.shotSpec.withSubjectBox(shot.subjectBox), match: match,
                    referenceLight: reference.light, shotLight: shot.light,
                    sizeRatio: sizeRatio(reference: reference, shot: shot), guide: guide)
    }

    /// How much larger the subject is in the shot, from joints visible in both photos.
    private static func sizeRatio(reference: PhotoAnalysis, shot: PhotoAnalysis) -> CGFloat? {
        let shared = reference.torsoJoints.keys.filter { shot.torsoJoints[$0] != nil }
        guard shared.count >= 3 else { return nil }
        func spread(_ analysis: PhotoAnalysis) -> CGFloat {
            let points = shared.compactMap { analysis.torsoJoints[$0] }
                .map { CGPoint(x: $0.x * analysis.shotSpec.imageAspect, y: $0.y) }
            let x = points.map(\.x).reduce(0, +) / CGFloat(points.count)
            let y = points.map(\.y).reduce(0, +) / CGFloat(points.count)
            return points.map { hypot($0.x - x, $0.y - y) }.reduce(0, +)
        }
        let target = spread(reference)
        return target > 0.02 ? spread(shot) / target : nil
    }

    static func tips(reference: ShotSpec, shot: ShotSpec, match: PoseMatch?,
                     referenceLight: PhotoLight? = nil, shotLight: PhotoLight? = nil,
                     sizeRatio: CGFloat? = nil, guide: PoseGuidePlacement? = nil) -> [String]? {
        // Most important first: only the first three are shown.
        var tips: [String] = []
        var measured = match != nil
        let boxes = subjectBoxes(reference: reference, shot: shot, guide: guide)

        if let boxes {
            measured = true
            if boxes.current.minY < 0.01, boxes.target.minY > 0.03 { tips.append("Leave some space above the head.") }
            if boxes.current.maxY > 0.99, boxes.target.maxY < 0.97 { tips.append("Leave some space at the bottom so nothing is cut off.") }
        }
        if let referenceLight, let shotLight {
            measured = true
            if let tip = lightTip(reference: referenceLight, shot: shotLight) { tips.append(tip) }
        }
        if let match, match.score < 85 { tips.append("\(match.cue).") }
        let change: Double? = reference.distanceMeters.flatMap { measuredDistance in
            shot.distanceMeters.map { $0 - measuredDistance / Double(guide?.scale ?? 1) }
        }
        if change != nil { measured = true }
        if let change, let distance = reference.distanceMeters, abs(change) >= max(0.5, distance * 0.2) {
            tips.append("Step \(change > 0 ? "closer" : "back") about \(number(abs(change))) m.")
        } else if let boxes, boxes.target.height > 0 {
            let cutOff = boxes.current.minY < 0.01 || boxes.current.maxY > 0.99
            let ratio = sizeRatio.map { $0 * boxes.source.height / boxes.target.height }
                ?? (change == nil && !cutOff ? boxes.current.height / boxes.target.height : 1)
            if ratio > 1.25 { tips.append("Step back a little.") }
            if ratio < 0.8 { tips.append("Step a little closer.") }
        }
        if let boxes {
            let x = boxes.target.midX - boxes.current.midX
            let y = boxes.target.midY - boxes.current.midY
            if abs(x) > 0.08 || abs(y) > 0.08 {
                let side = abs(x) >= abs(y) ? (x > 0 ? "further right" : "further left") : (y > 0 ? "lower" : "higher")
                tips.append("Reframe so the subject sits \(side) in the photo.")
            }
        }
        if let target = reference.cameraHeightMeters, let current = shot.cameraHeightMeters {
            measured = true
            if abs(target - current) >= 0.2 {
                tips.append("\(target > current ? "Raise" : "Lower") the phone about \(number(abs(target - current))) m.")
            }
        }
        if let target = reference.pitchDegrees, let current = shot.pitchDegrees {
            measured = true
            if abs(target - current) >= 8 {
                tips.append("Tilt the phone \(target > current ? "up" : "down") about \(Int(abs(target - current).rounded()))°.")
            }
        }
        if let target = reference.subjectYawDegrees, let current = shot.subjectYawDegrees {
            measured = true
            let turn = (target - current).remainder(dividingBy: 360)
            if abs(turn) >= 25 {
                tips.append("Turn your body about \(Int((abs(turn) / 5).rounded()) * 5)° to your \(turn > 0 ? "right" : "left").")
            }
        }
        return measured ? Array(tips.prefix(3)) : nil
    }

    /// Outlines and joint boxes differ in size, so both photos must use the same kind.
    private static func subjectBoxes(reference: ShotSpec, shot: ShotSpec,
                                     guide: PoseGuidePlacement?) -> (source: CGRect, target: CGRect, current: CGRect)? {
        let outlines = FrameMapping.boundingBox(of: reference.silhouette).flatMap { target in
            FrameMapping.boundingBox(of: shot.silhouette).map { (target, $0) }
        }
        guard let (source, current) = outlines ?? reference.subjectBox.flatMap({ target in
            shot.subjectBox.map { (target, $0) }
        }) else { return nil }
        guard let guide else {
            return (source, FrameMapping.map(source, fromAspect: reference.imageAspect, intoAspect: shot.imageAspect), current)
        }
        var focalRatio: CGFloat = 1
        if case .exif(let millimeters) = reference.focalSource, millimeters > 0 {
            focalRatio = CGFloat(LensModel.phoneMainEquivalentMM / millimeters)
        }
        return FrameMapping.mapTarget(silhouette: outlines == nil ? [] : reference.silhouette, fallback: source,
                                      fromAspect: reference.imageAspect, intoAspect: shot.imageAspect,
                                      focalRatio: focalRatio).map { (source, guide.applying(to: $0), current) }
    }

    private static func lightTip(reference: PhotoLight, shot: PhotoLight) -> String? {
        if shot.blownBackground - reference.blownBackground > 0.25 {
            return "The background is too bright. Turn so the light is on the subject's face, not behind them."
        }
        let change = shot.backgroundStops - reference.backgroundStops
        if change < -1.5 { return "The scene is much darker than the reference. Find more light or raise the exposure." }
        if change > 1.5 { return "The scene is much brighter than the reference. Find shade or lower the exposure." }
        if let target = reference.faceSideStops, let current = shot.faceSideStops,
           abs(target) > 0.6, abs(target - current) > 0.8 {
            return "Turn so the light hits the \(target > 0 ? "left" : "right") side of the face, as seen in the photo."
        }
        return nil
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }
}

/// Things the pose score can't show: gaze, a smile, what the hands are doing, and what they hold.
/// Only includes details that were right often enough on test photos. Leaning and crossed arms were not.
struct PhotoDetails {
    enum Hands { case inPockets, onLapOrKnees, touchingFaceOrHair, other }
    enum Prop: String { case phone, cup }

    var looksAtCamera: Bool?
    var smiling: Bool?
    var hands: Hands?
    var prop: Prop?
    /// How close the nearest wrist is to where each hand position would put it, in torso lengths.
    var wristGaps: [Hands: CGFloat] = [:]

    /// The one detail most worth fixing, or nil when nothing clearly differs.
    static func tip(reference: PhotoDetails, shot: PhotoDetails) -> String? {
        if let prop = reference.prop {
            if shot.prop != prop { return "Hold a \(prop.rawValue) like in the reference." }
        } else if let current = shot.hands, current != reference.hands, !shot.mayAlreadyHave(reference.hands) {
            switch reference.hands {
            case .inPockets: return "Put a hand in your pocket like in the reference."
            case .onLapOrKnees: return "Rest your hands on your lap or knees like in the reference."
            case .touchingFaceOrHair: return "Bring a hand to your face or hair like in the reference."
            case .other, nil: break
            }
        }
        if let target = reference.looksAtCamera, let current = shot.looksAtCamera, target != current {
            return target ? "Look at the camera like in the reference." : "Look away from the camera like in the reference."
        }
        guard let target = reference.smiling, let current = shot.smiling, target != current else { return nil }
        return target ? "Smile like in the reference." : "Relax your smile like in the reference."
    }

    /// The model sometimes misses a hand that is already in place, so a wrist close to it wins.
    private func mayAlreadyHave(_ target: Hands?) -> Bool {
        target.flatMap { wristGaps[$0] }.map { $0 < Self.wristGapLimit } ?? false
    }

    static let wristGapLimit: CGFloat = 0.4

    /// Nil when the phone can't run the model (needs iOS 27 and Apple Intelligence) or it fails.
    static func read(_ image: UIImage) async -> PhotoDetails? {
        guard #available(iOS 27.0, *), case .available = SystemLanguageModel.default.availability,
              let person = await Task.detached(operation: { croppedToPerson(image) }).value else { return nil }
        let session = LanguageModelSession()
        guard let seen = try? await session.respond(
            to: Prompt {
                "Describe the main person in this photo. Choose cannotTell when it is not clearly visible."
                Attachment(person.crop)
            },
            generating: SeenDetails.self,
            options: GenerationOptions(sampling: .greedy)
        ).content else { return nil }
        return PhotoDetails(seen, person: person)
    }

    fileprivate struct Person {
        let crop: CGImage
        let face: VNFaceObservation?
        let wristGaps: [Hands: CGFloat]
    }

    private static func croppedToPerson(_ image: UIImage) -> Person? {
        let scale = min(1, 1200 / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let upright = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cgImage = upright.cgImage else { return nil }
        let request = VNDetectHumanRectanglesRequest()
        let faces = VNDetectFaceRectanglesRequest()
        let poses = VNDetectHumanBodyPoseRequest()
        try? VNImageRequestHandler(cgImage: cgImage).perform([request, faces, poses])
        guard let box = request.results?.map(\.boundingBox).max(by: { $0.width * $0.height < $1.width * $1.height }) else {
            return nil
        }
        let person = CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                            width: box.width * size.width, height: box.height * size.height)
        let inset = -0.12 * max(person.width, person.height)
        guard let crop = cgImage.cropping(to: person.insetBy(dx: inset, dy: inset).integral
            .intersection(CGRect(origin: .zero, size: size))) else { return nil }
        let face = faces.results?.filter { box.contains(CGPoint(x: $0.boundingBox.midX, y: $0.boundingBox.midY)) }
            .max { $0.boundingBox.width < $1.boundingBox.width }
        let gaps = (poses.results ?? []).compactMap { pose -> [Hands: CGFloat]? in
            guard let neck = try? pose.recognizedPoint(.neck), neck.confidence > 0.3, box.contains(neck.location) else { return nil }
            return wristGaps(in: pose, size: size)
        }.first
        return Person(crop: crop, face: face, wristGaps: gaps ?? [:])
    }

    private static func wristGaps(in pose: VNHumanBodyPoseObservation, size: CGSize) -> [Hands: CGFloat] {
        func points(_ joints: [VNHumanBodyPoseObservation.JointName]) -> [CGPoint] {
            joints.compactMap { try? pose.recognizedPoint($0) }.filter { $0.confidence > 0.3 }
                .map { CGPoint(x: $0.location.x * size.width, y: $0.location.y * size.height) }
        }
        guard let neck = points([.neck]).first, let root = points([.root]).first else { return [:] }
        let torso = max(hypot(neck.x - root.x, neck.y - root.y), 1)
        let wrists = points([.leftWrist, .rightWrist])
        func gap(_ joints: [VNHumanBodyPoseObservation.JointName]) -> CGFloat? {
            let targets = points(joints)
            return wrists.flatMap { wrist in targets.map { hypot(wrist.x - $0.x, wrist.y - $0.y) / torso } }.min()
        }
        var gaps: [Hands: CGFloat] = [:]
        gaps[.touchingFaceOrHair] = gap([.nose, .leftEye, .rightEye, .leftEar, .rightEar])
        gaps[.inPockets] = gap([.leftHip, .rightHip])
        gaps[.onLapOrKnees] = gap([.leftKnee, .rightKnee, .leftHip, .rightHip])
        return gaps
    }
}

private extension PhotoDetails {
    init(_ seen: SeenDetails, person: Person) {
        wristGaps = person.wristGaps
        if let face = person.face, let yaw = face.yaw.map({ abs($0.doubleValue) }) {
            // Eyes can still meet the camera from a half-turned head, so only a clear turn or drop counts as away.
            if seen.gaze == .lookingAtCamera, yaw < 0.6 {
                looksAtCamera = true
            } else if yaw > 1 || (face.pitch?.doubleValue ?? 0) > 0.4 {
                looksAtCamera = false
            }
        }
        switch seen.mouth {
        case .smiling: smiling = true
        case .notSmiling: smiling = false
        case .cannotTell: break
        }
        switch seen.hands {
        case .inPockets: hands = .inPockets
        case .onLapOrKnees: hands = .onLapOrKnees
        case .touchingFaceOrHair: hands = .touchingFaceOrHair
        case .cannotTell: break
        default: hands = .other
        }
        guard seen.hands == .holdingObject || seen.hands == .touchingFaceOrHair else { return }
        switch seen.prop {
        case .phone: prop = .phone
        case .cup: prop = .cup
        default: break
        }
    }
}

/// The model picks from every option, including ones no tip uses, so it isn't pushed into a wrong answer.
@Generable
private struct SeenDetails {
    @Generable enum Gaze { case lookingAtCamera, lookingDown, lookingAway, cannotTell }
    @Generable enum Mouth { case smiling, notSmiling, cannotTell }
    @Generable enum Hands {
        case inPockets, atSides, holdingObject, touchingFaceOrHair, onHips, crossedArms
        case onLapOrKnees, onRailingWallOrGround, raisedOrStretchedOut, cannotTell
    }
    @Generable enum Prop { case phone, cup, book, flowers, camera, bag, other, none }

    @Guide(description: "Where the main person is looking") var gaze: Gaze
    @Guide(description: "The main person's mouth") var mouth: Mouth
    @Guide(description: "What the main person's hands are doing") var hands: Hands
    @Guide(description: "The object in the main person's hand") var prop: Prop
}
