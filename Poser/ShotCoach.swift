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
struct PhotoDetails: Codable {
    enum Hands: String, Codable { case inPockets, onLapOrKnees, touchingFaceOrHair, other }
    enum Prop: String, Codable { case phone, cup }
    private enum CodingKeys: String, CodingKey { case looksAtCamera, smiling, hands, prop, pockets, touches, isMirror }

    /// What `read` says about each library photo, saved ahead of time by Tools/ReferenceLibrary/details.sh.
    static let bundled: [String: PhotoDetails] = {
        guard let url = Bundle.main.url(forResource: "details", withExtension: "json", subdirectory: "PinterestLibrary"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: PhotoDetails].self, from: data)) ?? [:]
    }()

    var looksAtCamera: Bool?
    var smiling: Bool?
    var hands: Hands?
    var prop: Prop?
    /// Wrists whose hand is in a pocket, from a close look at each hand by a hip.
    var pockets: [PoseJoint]?
    /// What each hand holds or rests on.
    var touches: [Touch]?
    /// They took it themselves, in a mirror.
    var isMirror: Bool?
    struct Touch: Codable, Equatable {
        let hand: PoseJoint
        /// Ready to be said, such as "a railing".
        let object: String
        let isHeld: Bool
    }
    /// How close the nearest wrist is to where each hand position would put it, in torso lengths.
    var wristGaps: [Hands: CGFloat] = [:]

    /// The one detail most worth fixing, or nil when nothing clearly differs.
    static func tip(reference: PhotoDetails, shot: PhotoDetails) -> String? {
        if let prop = reference.prop {
            if shot.prop != prop { return "Ask them to hold a \(prop.rawValue)" }
        } else if let current = shot.hands, current != reference.hands, !shot.mayAlreadyHave(reference.hands) {
            switch reference.hands {
            case .inPockets: return "Ask them to put a hand in their pocket"
            case .onLapOrKnees: return "Ask them to rest their hands on their lap or knees"
            case .touchingFaceOrHair: return "Ask them to bring a hand to their face or hair"
            case .other, nil: break
            }
        }
        if let target = reference.looksAtCamera, let current = shot.looksAtCamera, target != current {
            return target ? "Ask them to look at the camera" : "Ask them to look away from the camera"
        }
        guard let target = reference.smiling, let current = shot.smiling, target != current else { return nil }
        return target ? "Ask them to smile" : "Ask them to relax their smile"
    }

    /// The model sometimes misses a hand that is already in place, so a wrist close to it wins.
    private func mayAlreadyHave(_ target: Hands?) -> Bool {
        target.flatMap { wristGaps[$0] }.map { $0 < Self.wristGapLimit } ?? false
    }

    func isInPocket(_ wrist: PoseJoint) -> Bool {
        guard let pockets, !pockets.isEmpty else { return hands == .inPockets }
        return pockets.contains(wrist)
    }

    func support(of hand: PoseJoint) -> String? { touches?.first { $0.hand == hand && !$0.isHeld }?.object }
    /// Something to lean on, so not the ground.
    var support: String? { touches?.first { !$0.isHeld && Self.supports.values.contains($0.object) }?.object }
    /// `tip` already covers a phone or cup it saw in the whole photo.
    var heldObject: String? { prop == nil ? touches?.first(where: \.isHeld)?.object : nil }

    static let wristGapLimit: CGFloat = 0.4

    /// Nil when the phone can't run the model (needs iOS 27 and Apple Intelligence) or it fails.
    /// `subject` says which person to read, from the top left. Without it, the biggest one.
    /// `body` is that person in 3D, which shows where to look closer.
    static func read(_ image: UIImage, subject: CGRect? = nil, body: Body3D? = nil) async -> PhotoDetails? {
        guard hasModel else { return withoutModel(image, subject: subject) }
        var details = await readPerson(image, subject: subject)
        if let body, #available(iOS 27.0, *), case .available = SystemLanguageModel.default.availability {
            let pockets = await pockets(in: image, body: body)
            let touches = await touches(in: image, body: body, skipping: pockets)
            if details != nil || !pockets.isEmpty || !touches.isEmpty {
                details = details ?? PhotoDetails()
                details?.pockets = pockets
                details?.touches = touches
                details?.isMirror = await isMirrorSelfie(image, body: body, touches: touches)
            }
        }
        return details
    }

    private static var hasModel: Bool {
        if #available(iOS 27.0, *), case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    /// Phones without the model can still tell that someone isn't smiling: right 142 of 145 times. "Smiling" was right
    /// 44 of 58 times, so it isn't used.
    private static func withoutModel(_ image: UIImage, subject: CGRect?) -> PhotoDetails? {
        guard let person = croppedToPerson(image, subject: subject), let face = person.face else { return nil }
        let size = image.size, box = face.boundingBox, side = box.width * size.width * 2
        let close = square(of: image, around: CGPoint(x: box.midX * size.width, y: (1 - box.midY) * size.height), side: side)
        let detector = CIDetector(ofType: CIDetectorTypeFace, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        guard let close, let seen = detector?.features(in: CIImage(cgImage: close), options: [CIDetectorSmile: true]).first as? CIFaceFeature,
              !seen.hasSmile else { return nil }
        var details = PhotoDetails()
        details.smiling = false
        return details
    }

    private static func square(of image: UIImage, around point: CGPoint, side: CGFloat) -> CGImage? {
        let scale = 640 / side, format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 640, height: 640), format: format).image { _ in
            image.draw(in: CGRect(x: 320 - point.x * scale, y: 320 - point.y * scale, width: image.size.width * scale, height: image.size.height * scale))
        }.cgImage
    }

    /// The model's words for things worth asking for, and how to say them. Anything else stays unsaid.
    private static let holdable = words([
        "a phone": "phone smartphone cellphone", "a cup": "cup mug coffee glass drink coffeecup", "a bottle": "bottle", "a can": "can",
        "a book": "book magazine", "a newspaper": "newspaper", "flowers": "flower flowers bouquet", "an umbrella": "umbrella",
        "a camera": "camera", "a hat": "hat cap", "a bag": "bag handbag purse tote backpack", "a guitar": "guitar", "a skateboard": "skateboard"
    ])
    private static let supports = words([
        "a railing": "rail railing handrail banister balustrade bar balcony", "a fence": "fence gate", "a wall": "wall", "a tree": "tree trunk",
        "a pole": "pole post lamppost column pillar", "a table": "table desk", "a counter": "counter", "a ledge": "ledge window windowsill sill",
        "a car": "car vehicle", "a door": "door doorway doorframe", "a rock": "rock boulder"
    ])
    private static let grounds = words([
        "the ground": "ground floor pavement sidewalk sand", "the grass": "grass", "the steps": "step steps stair stairs", "the bench": "bench"
    ])
    private static func words(_ phrases: [String: String]) -> [String: String] {
        phrases.reduce(into: [:]) { all, phrase in phrase.value.split(separator: " ").forEach { all[String($0)] = phrase.key } }
    }

    /// The last word that means something, so "metal railing" is a railing.
    static func phrase(for object: String, isHeld: Bool, isLow: Bool) -> String? {
        let known = isHeld ? holdable : isLow ? supports.merging(grounds) { $1 } : supports
        return object.lowercased().split { !$0.isLetter }.reversed().lazy.compactMap { known[String($0)] }.first
    }

    /// Two looks, one closer than the other, have to name the same thing. The model likes to say a hand rests on whatever is
    /// behind it, so the body has to allow it: a hand on their own body or hanging down rests on nothing else.
    @available(iOS 27.0, *)
    static func touches(in image: UIImage, body: Body3D, skipping pockets: [PoseJoint]) async -> [Touch] {
        let shape = BodyShape(body, aspect: image.size.width / image.size.height), isLow = shape.posture == .sitting || shape.isLow
        var found: [Touch] = []
        for (hand, isLeft) in [(PoseJoint.leftWrist, true), (.rightWrist, false)] where shape.shown.contains(hand) && !pockets.contains(hand) {
            let spot = shape.handSpot(isLeft: isLeft)
            func look(_ meters: CGFloat) async -> Touch? {
                guard let seen = await lookAtHand(isLeft: isLeft, in: image, body: body, meters: meters),
                      seen.use == .holdingAnObject || seen.use == .restingOnSomething && spot == nil,
                      let object = phrase(for: seen.object, isHeld: seen.use == .holdingAnObject, isLow: isLow) else { return nil }
                return Touch(hand: hand, object: object, isHeld: seen.use == .holdingAnObject)
            }
            if let touch = await look(0.7), await look(1.1) == touch { found.append(touch) }
        }
        return found
    }

    /// The model alone also says this about people who only hold a phone, a third of the time. Someone who takes a mirror
    /// selfie faces the mirror with the phone up, and with that it was right 35 of 38 times and found 35 of 41.
    @available(iOS 27.0, *)
    static func isMirrorSelfie(_ image: UIImage, body: Body3D, touches: [Touch]) async -> Bool {
        let shape = BodyShape(body, aspect: image.size.width / image.size.height)
        let holding = touches.filter { $0.isHeld && ["a phone", "a camera"].contains($0.object) }.map(\.hand)
        let lowest = shape.back.y - 0.35 * simd_length(shape.back)
        guard let yaw = shape.yawDegrees, abs(yaw) < 75, holding.contains(where: { shape.joints[$0]!.y > lowest }) else { return false }
        let side = max(image.size.width, image.size.height)
        guard let picture = square(of: image, around: CGPoint(x: image.size.width / 2, y: image.size.height / 2), side: side) else { return false }
        let seen = try? await LanguageModelSession().respond(
            to: Prompt {
                "Look at how this photo of a person was taken."
                Attachment(picture)
            },
            generating: SeenShot.self,
            options: GenerationOptions(sampling: .greedy)
        ).content
        return seen?.way == .mirrorSelfie
    }

    /// True only when every hand that shows is clearly not holding anything.
    static func handsAreEmpty(in image: UIImage, body: Body3D) async -> Bool {
        guard #available(iOS 27.0, *), hasModel else { return false }
        let hands = [(PoseJoint.leftWrist, true), (.rightWrist, false)].filter { body.visible[$0.0] != nil }
        for (_, isLeft) in hands {
            guard let seen = await lookAtHand(isLeft: isLeft, in: image, body: body, meters: 0.7),
                  seen.use != .holdingAnObject, seen.use != .cannotTell else { return false }
        }
        return !hands.isEmpty
    }

    @available(iOS 27.0, *)
    private static func lookAtHand(isLeft: Bool, in image: UIImage, body: Body3D, meters: CGFloat) async -> SeenTouch? {
        let size = image.size, wrist = body.points[isLeft ? .leftWrist : .rightWrist]!, elbow = body.points[isLeft ? .leftElbow : .rightElbow]!
        // The hand is a little past the wrist.
        let point = CGPoint(x: (wrist.x + (wrist.x - elbow.x) * 0.3) * size.width, y: (wrist.y + (wrist.y - elbow.y) * 0.3) * size.height)
        guard let picture = square(of: image, around: point, side: body.pointsPerMeter * size.height * meters) else { return nil }
        return try? await LanguageModelSession().respond(
            to: Prompt {
                "This picture is centered on one hand of a person."
                Attachment(picture)
            },
            generating: SeenTouch.self,
            options: GenerationOptions(sampling: .greedy)
        ).content
    }

    /// Asked about the whole person, the model misses half the pockets. Close up it still misses some, but "in a pocket"
    /// was never wrong on 48 people without one. Its other answers were often wrong, so they aren't used.
    @available(iOS 27.0, *)
    private static func pockets(in image: UIImage, body: Body3D) async -> [PoseJoint] {
        let size = image.size, shape = BodyShape(body, aspect: size.width / size.height), side = body.pointsPerMeter * size.height * 0.8
        var found: [PoseJoint] = []
        for (wrist, isLeft) in [(PoseJoint.leftWrist, true), (.rightWrist, false)] where shape.shown.contains(wrist) && shape.handSpot(isLeft: isLeft) == .hip {
            let point = body.points[wrist]!
            guard let picture = square(of: image, around: CGPoint(x: point.x * size.width, y: point.y * size.height), side: side) else { continue }
            let seen = try? await LanguageModelSession().respond(
                to: Prompt {
                    "This picture is centered on one hand or wrist of a person. Say where that hand is."
                    Attachment(picture)
                },
                generating: SeenHand.self,
                options: GenerationOptions(sampling: .greedy)
            ).content
            if seen?.place == .insidePocket { found.append(wrist) }
        }
        return found
    }

    private static func readPerson(_ image: UIImage, subject: CGRect?) async -> PhotoDetails? {
        guard #available(iOS 27.0, *), case .available = SystemLanguageModel.default.availability,
              let person = await Task.detached(operation: { croppedToPerson(image, subject: subject) }).value else { return nil }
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

    private static func croppedToPerson(_ image: UIImage, subject: CGRect?) -> Person? {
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
        let wanted = subject.map { CGRect(x: $0.minX, y: 1 - $0.maxY, width: $0.width, height: $0.height) } ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        func shown(_ box: CGRect) -> CGFloat {
            let shared = box.intersection(wanted)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        guard let box = request.results?.map(\.boundingBox).max(by: { shown($0) < shown($1) }), shown(box) > 0 else { return nil }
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

/// When to look for a detail, and how long to show it. One look each time the pose settles, since a look takes a second or more.
struct DetailTips {
    private var heldSince: Date?
    private var lastCheck = Date.distantPast
    private var needsCheck = true
    private var candidate: String?
    private var next: String?
    private var shownSince: Date?
    private var given: Set<String> = []

    /// Call with every reading. True when it's time to look at a frame.
    mutating func shouldCheck(isMatched: Bool, now: Date = Date()) -> Bool {
        guard isMatched else {
            heldSince = nil
            candidate = nil
            next = nil
            shownSince = nil
            needsCheck = true
            return false
        }
        heldSince = heldSince ?? now
        // People are often still moving when the pose first matches.
        guard needsCheck, let heldSince, now.timeIntervalSince(heldSince) >= 0.7, now.timeIntervalSince(lastCheck) >= 10 else { return false }
        needsCheck = false
        lastCheck = now
        return true
    }

    /// Two looks have to agree, because one alone was wrong about three times as often. True when a second is needed.
    /// The same detail is only asked for once.
    mutating func found(_ tip: String?) -> Bool {
        let first = candidate
        candidate = nil
        guard heldSince != nil, let tip, !given.contains(tip) else { return false }
        if first == nil {
            candidate = tip
            return true
        }
        guard first == tip else { return false }
        next = tip
        shownSince = nil
        return false
    }

    /// The tip to show instead of "take the shot".
    mutating func current(now: Date = Date()) -> String? {
        guard let tip = next else { return nil }
        given.insert(tip)
        let since = shownSince ?? now
        shownSince = since
        if now.timeIntervalSince(since) < 6 { return tip }
        next = nil
        return nil
    }
}

@Generable
private struct SeenShot {
    @Generable enum Way { case mirrorSelfie, takenBySomeoneElse, cannotTell }

    @Guide(description: "How the photo was taken. A mirror selfie shows the person's reflection, pointing the phone or camera that takes the photo at the mirror.") var way: Way
}

@Generable
private struct SeenTouch {
    @Generable enum Use { case holdingAnObject, restingOnSomething, touchingTheirOwnBodyOrClothes, notTouchingAnything, cannotTell }

    @Guide(description: "What the hand in the middle of the picture is doing") var use: Use
    @Guide(description: "The object that hand is holding or resting on, in one or two plain words. Say nothing if there is none.") var object: String
}

@Generable
private struct SeenHand {
    @Generable enum Place { case insidePocket, restingOnHipOrWaist, hangingFree, holdingSomething, touchingSomethingElse, notVisible }

    @Guide(description: "Where the hand at the end of the arm in the middle of the picture is") var place: Place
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
