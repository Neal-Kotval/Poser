import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import Vision
import simd

/// User placement in normalized live-frame coordinates, after reference fitting.
struct PoseGuidePlacement: Equatable {
    var scale: CGFloat = 1
    var offset: CGSize = .zero
    static let identity = PoseGuidePlacement()

    func applying(to points: [CGPoint]) -> [CGPoint] {
        guard let bounds = FrameMapping.boundingBox(of: points) else { return points }
        return points.map {
            CGPoint(x: bounds.midX + ($0.x - bounds.midX) * scale + offset.width,
                    y: bounds.midY + ($0.y - bounds.midY) * scale + offset.height)
        }
    }

    func applying(to bounds: CGRect) -> CGRect {
        CGRect(x: bounds.midX + offset.width - bounds.width * scale / 2,
               y: bounds.midY + offset.height - bounds.height * scale / 2,
               width: bounds.width * scale, height: bounds.height * scale)
    }

    func constrained(baseBounds: CGRect, visibleBounds: CGRect) -> PoseGuidePlacement {
        let safeScale = scale.isFinite ? min(2.5, max(0.5, scale)) : 1
        let x = offset.width.isFinite ? baseBounds.midX + offset.width : baseBounds.midX
        let y = offset.height.isFinite ? baseBounds.midY + offset.height : baseBounds.midY
        return PoseGuidePlacement(scale: safeScale, offset: CGSize(
            width: min(visibleBounds.maxX, max(visibleBounds.minX, x)) - baseBounds.midX,
            height: min(visibleBounds.maxY, max(visibleBounds.minY, y)) - baseBounds.midY))
    }
}

/// Magnetic alignment uses preview-sized thresholds, independent of camera cropping.
enum PoseGuideSnapping {
    struct Lines: Equatable {
        var vertical: CGFloat?
        var horizontal: CGFloat?
    }
    struct Result {
        var placement: PoseGuidePlacement
        var lines: Lines
    }

    static func snap(_ placement: PoseGuidePlacement, base: CGRect, viewport: CGRect,
                     threshold: CGSize, retaining previous: Lines = Lines()) -> Result {
        let box = placement.applying(to: base)
        func alignment(minimum: CGFloat, middle: CGFloat, maximum: CGFloat,
                       low: CGFloat, center: CGFloat, high: CGFloat,
                       threshold: CGFloat, previous: CGFloat?) -> (delta: CGFloat, line: CGFloat)? {
            var candidates = [(delta: center - middle, line: center)]
            if maximum - minimum <= high - low {
                candidates += [(low - minimum, low), (high - maximum, high)]
            }
            // A wider release zone prevents flickering when a finger pauses at a guide.
            if let previous, let retained = candidates.first(where: { $0.line == previous }),
               abs(retained.delta) <= threshold * 1.7 { return retained }
            return candidates.filter { abs($0.delta) <= threshold }
                .min { abs($0.delta) < abs($1.delta) }
        }
        let x = alignment(minimum: box.minX, middle: box.midX, maximum: box.maxX,
                          low: viewport.minX, center: viewport.midX, high: viewport.maxX,
                          threshold: threshold.width, previous: previous.vertical)
        let y = alignment(minimum: box.minY, middle: box.midY, maximum: box.maxY,
                          low: viewport.minY, center: viewport.midY, high: viewport.maxY,
                          threshold: threshold.height, previous: previous.horizontal)
        var result = placement
        result.offset.width += x?.delta ?? 0
        result.offset.height += y?.delta ?? 0
        return Result(placement: result, lines: Lines(vertical: x?.line, horizontal: y?.line))
    }
}

/// What the live camera currently sees, in the same terms as `ShotSpec`.
struct LiveReading {
    /// Width divided by height after applying the video orientation.
    var frameAspect: CGFloat?
    var cameraHeightRatio: Double?
    var distanceMeters: Double?
    var subjectYawDegrees: Double?
    var visionPitchDegrees: Double?
    /// Normalized to the live frame, top-left origin.
    var subjectBox: CGRect?
    /// `subjectBox` is only a face, so it says nothing about how a body is framed.
    var isFaceOnly = false
    var pose: PoseSkeleton?
    var joints: [PoseJoint: CGPoint] = [:]
    var silhouette: [CGPoint] = []
    /// Present when LiDAR depth let Vision measure the subject instead of assuming 1.8 m.
    var measuredSubjectHeight: Double?
    /// See `FaceLight.stops`.
    var faceLight: Double?
    var light: PhotoLight?
    /// See `ShotSpec.torsoJoints`.
    var torsoJoints: [PoseJoint: CGPoint] = [:]
}

/// Chooses one person to follow when Vision finds several. The reference position
/// starts the selection; proximity to the previous frame prevents score hopping.
enum LiveSubjectSelector {
    static func select(boxes: [CGRect], targetX: CGFloat, previousBox: CGRect?) -> Int? {
        boxes.indices.filter { index in
            let box = boxes[index]
            return box.width > 0.03 && box.height > 0.06 && box.midX.isFinite && box.midY.isFinite
        }.min { lhs, rhs in
            cost(boxes[lhs], targetX: targetX, previousBox: previousBox) <
                cost(boxes[rhs], targetX: targetX, previousBox: previousBox)
        }
    }

    private static func cost(_ box: CGRect, targetX: CGFloat, previousBox: CGRect?) -> CGFloat {
        let referenceOffset = abs(box.midX - targetX)
        let prominence = min(box.width * box.height, 1)
        guard let previousBox else { return referenceOffset - prominence * 0.2 }
        let movement = hypot(box.midX - previousBox.midX, box.midY - previousBox.midY)
        let sizeChange = abs(box.height - previousBox.height)
        return movement * 3 + sizeChange + referenceOffset * 0.3 - prominence * 0.1
    }
}

final class LiveFrameAnalyzer {
    #if DEBUG
    private static let failureReportLock = NSLock()
    private static var lastFailureReport: String?
    #endif
    let subjectHeightMeters: Double
    let minimumInterval: TimeInterval
    private var lastRun = Date.distantPast
    private var previousSubjectBox: CGRect?

    init(subjectHeightMeters: Double = ShotSpecEstimator.defaultSubjectHeight, minimumInterval: TimeInterval = 0.25) {
        self.subjectHeightMeters = subjectHeightMeters
        self.minimumInterval = minimumInterval
    }

    /// Returns nil when throttled. Enable `isCameraIntrinsicMatrixDeliveryEnabled` on the video
    /// connection so distances use the real lens instead of an assumed one.
    func analyze(_ sampleBuffer: CMSampleBuffer, targetX: CGFloat = 0.5,
                 orientation: CGImagePropertyOrientation = .right) -> LiveReading? {
        let now = Date()
        guard now.timeIntervalSince(lastRun) >= minimumInterval,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return nil }
        lastRun = now

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let frameSize = orientation.swapsDimensions ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let delivered = CMGetAttachment(sampleBuffer, key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix,
                                        attachmentModeOut: nil) as? Data
        let focalPixels = delivered.flatMap(LensModel.focalPixels(fromIntrinsics:))
            ?? LensModel.focalLengthPixels(imageSize: frameSize, equivalentMM: LensModel.phoneMainEquivalentMM)
        let intrinsics = LensModel.intrinsicsData(width: width, height: height, focalPixels: focalPixels)
        // Keep the sample buffer's camera metadata when the device supplies it. Vision can use
        // the delivered intrinsics and any depth attachment directly.
        let options: [VNImageOption: Any] = delivered == nil ? [.cameraIntrinsics: intrinsics as CFData] : [:]
        let handler = VNImageRequestHandler(cmSampleBuffer: sampleBuffer, orientation: orientation, options: options)
        var reading = Self.reading(using: handler, frameSize: frameSize, focalPixels: focalPixels,
                                   subjectHeightMeters: subjectHeightMeters, targetX: targetX,
                                   previousSubjectBox: previousSubjectBox)
        Self.measureLight(in: CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation), using: handler, for: &reading)
        previousSubjectBox = reading.subjectBox
        return reading
    }

    /// `image` is the frame the handler reads, already upright.
    static func measureLight(in image: CIImage, using handler: VNImageRequestHandler, for reading: inout LiveReading) {
        guard let subjectBox = reading.subjectBox else { return }
        reading.light = PhotoLight.measure(image, outline: reading.silhouette, subjectBox: subjectBox)
        let request = VNDetectFaceRectanglesRequest()
        try? handler.perform([request])
        let faces = (request.results ?? []).map {
            CGRect(x: $0.boundingBox.minX, y: 1 - $0.boundingBox.maxY,
                   width: $0.boundingBox.width, height: $0.boundingBox.height)
        }
        // Joint boxes can stop at the nose, so match on the center with some room above.
        let person = subjectBox.insetBy(dx: -0.03, dy: -0.05)
        guard let face = faces.filter({
            FaceLight.belongs($0, outline: reading.silhouette, personBox: person)
        })
            .max(by: { $0.width < $1.width }) else { return }
        reading.faceLight = FaceLight.stops(in: image, faceBox: face)
    }

    static func reading(using handler: VNImageRequestHandler, frameSize: CGSize, focalPixels: Double,
                        subjectHeightMeters: Double, targetX: CGFloat = 0.5,
                        previousSubjectBox: CGRect? = nil) -> LiveReading {
        let pose2D = VNDetectHumanBodyPoseRequest()
        let pose3D = VNDetectHumanBodyPose3DRequest()
        let failures = [("2D pose", VisionRunner.perform(pose2D, on: handler)),
                        ("3D pose", VisionRunner.perform(pose3D, on: handler))]
            .compactMap { name, error in error.map { "\(name): \($0)" } }
        #if DEBUG
        let report = failures.joined(separator: " | ")
        let shouldLog: Bool = {
            failureReportLock.lock()
            defer { failureReportLock.unlock() }
            guard report != lastFailureReport else { return false }
            lastFailureReport = report
            return true
        }()
        if shouldLog {
            print(report.isEmpty ? "[LiveCoach] Vision requests ok" : "[LiveCoach] Vision failed: \(report)")
        }
        #endif

        var reading = LiveReading()
        reading.frameAspect = frameSize.width / max(frameSize.height, 1)
        let observations = pose2D.results ?? []
        let boxes = observations.map { Pose2DReader.box(Pose2DReader.points($0)) ?? .null }
        let selectedIndex = LiveSubjectSelector.select(boxes: boxes, targetX: targetX,
                                                        previousBox: previousSubjectBox)
        let observation2D = selectedIndex.map { observations[$0] }
        let points = observation2D.map(Pose2DReader.points) ?? [:]
        reading.subjectBox = Pose2DReader.box(points)
        reading.joints = points
        reading.torsoJoints = Pose2DReader.torso(points)
        reading.pose = observation2D.flatMap { PoseSkeleton.detected(from: $0, aspect: reading.frameAspect ?? 3.0 / 4.0) }
        // Joints are often missing when someone is seated, turned away, or close up. Their outline still
        // works, but segmentation also finds "people" in bedding and blur, so something else must agree.
        var hint = Array(points.values)
        if reading.pose == nil {
            let faces = VNDetectFaceRectanglesRequest()
            let upperBodies = VNDetectHumanRectanglesRequest()
            let fullBodies = VNDetectHumanRectanglesRequest()
            fullBodies.upperBodyOnly = false
            try? handler.perform([faces, upperBodies, fullBodies])
            func pick(_ found: [VNDetectedObjectObservation]?) -> CGRect? {
                let boxes = (found ?? []).filter { $0.confidence > 0.5 }.map {
                    CGRect(x: $0.boundingBox.minX, y: 1 - $0.boundingBox.maxY,
                           width: $0.boundingBox.width, height: $0.boundingBox.height)
                }
                return LiveSubjectSelector.select(boxes: boxes, targetX: targetX, previousBox: previousSubjectBox).map { boxes[$0] }
            }
            let face = pick(faces.results)
            guard let found = face ?? pick(fullBodies.results) ?? pick(upperBodies.results) else {
                reading.subjectBox = nil
                reading.torsoJoints = [:]
                return reading
            }
            if observation2D == nil {
                reading.subjectBox = face
                hint = [CGPoint(x: found.midX, y: found.midY)]
            }
        }
        let segmentation = VNGeneratePersonSegmentationRequest()
        segmentation.qualityLevel = .balanced
        segmentation.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try? handler.perform([segmentation])
        let combined = segmentation.results?.first.map {
            ShotSpecEstimator.silhouettePoints(mask: $0.pixelBuffer, personBox: observation2D == nil ? nil : reading.subjectBox)
        } ?? []
        if observations.count == 1, ShotSpecEstimator.jointsInside(combined, hint) * 5 >= hint.count * 4 {
            reading.silhouette = combined
        } else {
            // The combined mask can join the subject to someone else, or miss part of them.
            let instances = VNGeneratePersonInstanceMaskRequest()
            try? handler.perform([instances])
            reading.silhouette = ShotSpecEstimator.bestSilhouette(
                combined: combined, people: instances.results?.first.map(ShotSpecEstimator.instanceOutlines) ?? [],
                joints: hint, jointsAreSubject: true)
        }
        // Both framing boxes now describe the visible outline when it is available.
        // Joint boxes omit hair, clothes, and hands outside the detected skeleton.
        let outlineBox = FrameMapping.boundingBox(of: reading.silhouette)
        reading.isFaceOnly = observation2D == nil && outlineBox == nil && reading.subjectBox != nil
        reading.subjectBox = outlineBox ?? reading.subjectBox
        if let span = Pose2DReader.noseToAnkle(points) {
            reading.distanceMeters = BodyFrameGeometry.pinholeDistance(
                focalPixels: focalPixels, subjectHeightMeters: subjectHeightMeters,
                visibleFraction: Pose2DReader.noseToAnkleFraction, spanPixels: Double(span * frameSize.height))
        }

        if let body = pose3D.results?.first, Pose2DReader.hasFullBodyEvidence(points),
           let personBox = Pose2DReader.box(points),
           let projected = Pose3DReader.subjectBox(body),
           Pose2DReader.boxesLikelySamePerson(personBox, projected.box),
           Pose3DReader.isUsable(body), let placement = Pose3DReader.placement(body),
           BodyFrameGeometry.isPlausible(placement),
           let scale = BodyFrameGeometry.scale(bodyHeight: Double(body.bodyHeight),
                                                heightIsMeasured: body.heightEstimation == .measured,
                                                assumedHeight: subjectHeightMeters) {
            let measured = body.heightEstimation == .measured
            let height = Double(body.bodyHeight)
            // Match the reference estimator: retain true meters when depth measured height,
            // otherwise scale Vision's arbitrary body frame to the assumed subject height.
            let distance = placement.horizontalDistance * scale
            if distance.isFinite, (0.3...20).contains(distance) {
                reading.cameraHeightRatio = placement.heightRatio
                reading.distanceMeters = distance
                reading.subjectYawDegrees = placement.subjectYawDegrees
                reading.visionPitchDegrees = placement.pitchDegrees
                if measured { reading.measuredSubjectHeight = height }
            }
        }
        return reading
    }
}

struct CoachInstruction: Equatable {
    enum Kind: String, Equatable {
        case findSubject, stepBack, stepCloser, raisePhone, lowerPhone, subjectTurnRight, subjectTurnLeft
        case tiltUp, tiltDown, level, panLeft, panRight, adjustPose, faceShadow, sceneLight, checkSetup, hold

        /// The few words under a moving arrow. Nil when only text can explain the tip.
        var arrowCaption: String? {
            switch self {
            case .stepBack: "Step back"
            case .stepCloser: "Step closer"
            case .raisePhone: "Raise phone"
            case .lowerPhone: "Lower phone"
            case .subjectTurnRight: "Turn to their right"
            case .subjectTurnLeft: "Turn to their left"
            case .tiltUp: "Aim up"
            case .tiltDown: "Aim down"
            case .panLeft: "Aim left"
            case .panRight: "Aim right"
            case .level: "Straighten"
            case .findSubject, .adjustPose, .faceShadow, .sceneLight, .checkSetup, .hold: nil
            }
        }
    }

    let kind: Kind
    let text: String
    let symbol: String
    /// Meters for steps, degrees for turns and tilts, centimeters for height changes.
    let amount: Double?
    let targetHeight: CameraHeightBucket?
    var correction: PoseJoint?

    var shootText: String {
        switch kind {
        case .findSubject: return "Bring them back into view"
        case .stepBack: return "Move the phone back"
        case .stepCloser: return "Move the phone closer"
        case .panLeft: return "Turn the phone a little left"
        case .panRight: return "Turn the phone a little right"
        case .hold: return "Looks good. Take the shot"
        case .checkSetup: return "Use the photo as your guide"
        case .faceShadow: return "Ask them to face the light"
        case .sceneLight:
            if text == Self.sceneTooDark.text { return "Find a brighter spot" }
            if text == Self.sceneTooBright.text { return "Find some shade" }
            return "Turn the phone away from the bright background"
        case .adjustPose:
            if let correction {
                let side = correction.rawValue.hasPrefix("left") ? "left" : "right"
                let limb = text.contains("leg") ? "leg" : "arm"
                let part = "their \(side) \(limb)"
                if text.hasPrefix("Raise") { return "Ask them to raise \(part)" }
                if text.hasPrefix("Lower") { return "Ask them to lower \(part)" }
                if text.hasSuffix("outward") { return "Ask them to move \(part) out" }
                if text.hasSuffix("inward") { return "Ask them to bring \(part) in" }
                return "Ask them to move \(part)"
            }
            if text.hasPrefix("Turn") { return "Ask them to turn around" }
            if text.hasPrefix("Lie") { return "Ask them to lie back" }
            if text.hasPrefix("Sit") { return "Ask them to straighten up" }
            if text.hasPrefix("Level") { return "Ask them to level their shoulders" }
            if text.contains("lean") { return "Ask them to lean like the photo" }
            return "Ask them to copy the photo"
        default: return text
        }
    }

    init(_ kind: Kind, _ text: String, symbol: String, amount: Double? = nil, targetHeight: CameraHeightBucket? = nil) {
        self.kind = kind
        self.text = text
        self.symbol = symbol
        self.amount = amount
        self.targetHeight = targetHeight
    }

    static let findSubject = CoachInstruction(.findSubject, "Get your subject in the frame", symbol: "person.crop.rectangle")
    /// Where to stand, shown until the camera sees the subject.
    static func start(for spec: ShotSpec) -> CoachInstruction {
        let height = spec.heightBucket.map { "Phone \($0.position)" }
        let distance = spec.distanceMeters.map { "\(ShotSpec.steps($0)) away" }
        guard height != nil || distance != nil else { return findSubject }
        let text = height.map { h in distance.map { "\(h), \($0)" } ?? h } ?? "Stand \(distance ?? "")"
        return CoachInstruction(.findSubject, text, symbol: "person.crop.rectangle")
    }
    static let level = CoachInstruction(.level, "Straighten the phone", symbol: "level")
    static let panLeft = CoachInstruction(.panLeft, "Turn the phone slightly left", symbol: "arrow.left")
    static let panRight = CoachInstruction(.panRight, "Turn the phone slightly right", symbol: "arrow.right")
    static let aimUp = CoachInstruction(.tiltUp, "Aim the phone slightly up", symbol: "arrow.up")
    static let aimDown = CoachInstruction(.tiltDown, "Aim the phone slightly down", symbol: "arrow.down")
    static let faceShadow = CoachInstruction(.faceShadow, "Face is in shadow. Turn them toward the light", symbol: "sun.max")
    static let backgroundTooBright = CoachInstruction(.sceneLight, "Background is too bright. Turn so the light is on their face", symbol: "sun.max")
    static let sceneTooDark = CoachInstruction(.sceneLight, "Much darker than the photo. Find more light", symbol: "sun.min")
    static let sceneTooBright = CoachInstruction(.sceneLight, "Much brighter than the photo. Find some shade", symbol: "sun.max")
    static let checkSetup = CoachInstruction(.checkSetup, "Compare with the photo, then shoot", symbol: "viewfinder")
    static let hold = CoachInstruction(.hold, "Looks right. Take the shot", symbol: "checkmark.circle.fill")

    static func stepBack(meters: Double?) -> CoachInstruction {
        CoachInstruction(.stepBack, meters.map { "Take \(ShotSpec.steps($0)) back" } ?? "Step back a little",
                         symbol: "arrow.down", amount: meters)
    }

    static func stepCloser(meters: Double?) -> CoachInstruction {
        CoachInstruction(.stepCloser, meters.map { "Take \(ShotSpec.steps($0)) closer" } ?? "Step a little closer",
                         symbol: "arrow.up", amount: meters)
    }

    static func changeHeight(by centimeters: Double, to target: CameraHeightBucket, from current: CameraHeightBucket) -> CoachInstruction {
        let raise = centimeters > 0
        let verb = raise ? "Raise" : "Lower"
        let text = target != current
            ? "\(verb) the phone \(target.phrase)"
            : "\(verb) the phone a little"
        return CoachInstruction(raise ? .raisePhone : .lowerPhone, text,
                                symbol: raise ? "arrow.up.to.line" : "arrow.down.to.line",
                                amount: abs(centimeters), targetHeight: target)
    }

    /// Positive degrees mean the subject should turn to their right.
    static func subjectTurn(degrees: Double) -> CoachInstruction {
        let turn = "Ask them to turn\(abs(degrees) < 45 ? " a little" : "") to their"
        return degrees > 0
            ? CoachInstruction(.subjectTurnRight, "\(turn) right", symbol: "arrow.turn.up.right", amount: abs(degrees))
            : CoachInstruction(.subjectTurnLeft, "\(turn) left", symbol: "arrow.turn.up.left", amount: abs(degrees))
    }

    static func tilt(degrees: Double) -> CoachInstruction {
        let text = ShotGeometry.tiltLabel(degrees: degrees)
        return degrees > 0
            ? CoachInstruction(.tiltUp, text, symbol: "arrow.uturn.up", amount: abs(degrees))
            : CoachInstruction(.tiltDown, text, symbol: "arrow.uturn.down", amount: abs(degrees))
    }

    static func adjustPose(_ cue: String) -> CoachInstruction {
        CoachInstruction(.adjustPose, cue, symbol: "figure.stand")
    }

}

extension CameraHeightBucket {
    var position: String {
        switch self {
        case .ground: "near the ground"
        case .knee: "at knee height"
        case .hip: "at hip height"
        case .chest: "at chest height"
        case .eye: "at eye level"
        case .overhead: "above your head"
        }
    }

    var phrase: String {
        switch self {
        case .ground: "to the ground"
        case .knee: "to knee height"
        case .hip: "to hip height"
        case .chest: "to chest height"
        case .eye: "to eye level"
        case .overhead: "above your head"
        }
    }
}

struct CoachTolerances {
    /// Coarse distance steps in meters; finer framing is left to the subject-size check.
    var distanceFraction = 0.25
    var heightRatio = 0.10
    var yawDegrees = 25.0
    var pitchDegrees = 8.0
    var rollDegrees = 4.0
    /// Tilted enough to fix before anything else. Smaller tilts wait until the framing is right.
    var largeRollDegrees = 12.0
    /// A tip already showing stays until the problem is this fraction of its limit, so it can't flicker.
    var releaseFraction = 0.6
    var centerOffset = 0.08
    var sizeFraction = 0.12
    /// Wider, because turning the body also changes the spacing between joints.
    var torsoSizeFraction = 0.2
    var poseScore = 85
    /// Stops. Skin tone alone can put a well-lit face about two stops below a bright scene, so
    /// the fixed limit stays past that. The drop compares a person only with themselves.
    var faceShadow = 2.3
    var faceShadowDrop = 1.5
    /// Stops between the live background and the reference's.
    var sceneLight = 1.5
    var blownBackground = 0.25
    /// Light can't always be fixed, so the tip gives way to the shutter after this long.
    var lightTipSeconds = 6.0
    /// How long a framing tip may stay up without helping.
    var stuckSeconds = 8.0
}

/// Turns live readings into one instruction at a time, using visible framing and pose
/// before inferred 3D camera measurements.
final class LiveCoach {
    let spec: ShotSpec
    let tolerances: CoachTolerances
    let switchAfter: Int
    /// The reference subject's box in live-frame coordinates.
    private(set) var targetBox: CGRect?
    private(set) var instruction: CoachInstruction?
    private(set) var poseMatch: PoseMatch?

    private let referencePose: PoseSkeleton?
    private let referenceFocalRatio: CGFloat
    /// Moving the guide only moves the target. The coach keeps what it already knows about the subject.
    var guidePlacement: PoseGuidePlacement {
        didSet {
            placeTarget()
            givenUp = [:]
            attempts = [:]
        }
    }
    private var liveAspect: CGFloat
    private let smoothing = 0.35
    private var smoothed = LiveReading()
    private var roll: Double?
    private var pendingText: String?
    private var pendingCount = 0
    private var lastReadingAt: Date?
    private var bestFaceLight: Double?
    private var lightTipSince: Date?
    private var clock = Date()
    private var sinceLastUpdate = 0.0
    private var attempts: [CoachInstruction.Kind: (error: CGFloat, seconds: Double)] = [:]
    private var givenUp: [CoachInstruction.Kind: CGFloat] = [:]
    private let referenceBox: CGRect?
    private(set) var hasFreshReading = false

    init(spec: ShotSpec, referencePose: PoseSkeleton? = nil, liveAspect: CGFloat = 3.0 / 4.0,
         tolerances: CoachTolerances = CoachTolerances(), switchAfter: Int = 3,
         guidePlacement: PoseGuidePlacement = .identity) {
        self.spec = spec
        self.guidePlacement = guidePlacement
        self.liveAspect = liveAspect
        self.referencePose = referencePose
        self.tolerances = tolerances
        self.switchAfter = switchAfter
        let focalRatio: CGFloat
        switch spec.focalSource {
        case .exif(let millimeters) where millimeters > 0:
            focalRatio = CGFloat(LensModel.phoneMainEquivalentMM / millimeters)
        default:
            focalRatio = 1
        }
        referenceFocalRatio = focalRatio
        referenceBox = FrameMapping.boundingBox(of: spec.silhouette) ?? spec.subjectBox
        placeTarget()
    }

    private func placeTarget() {
        targetBox = FrameMapping.mapTarget(silhouette: spec.silhouette, fallback: spec.subjectBox,
                                           fromAspect: spec.imageAspect, intoAspect: liveAspect,
                                           focalRatio: referenceFocalRatio).map { guidePlacement.applying(to: $0) }
    }

    /// Call on every motion update. Pass `reading` only when a new Vision result is available.
    /// Roll is zero when the phone is level. Vision pitch is compared only with Vision pitch.
    @discardableResult
    func update(reading: LiveReading?, pitchDegrees _: Double, rollDegrees: Double,
                now: Date = Date()) -> CoachInstruction {
        sinceLastUpdate = min(1, max(0, now.timeIntervalSince(clock)))
        clock = now
        // One missed frame isn't an empty scene: keep the last reading until it goes stale below.
        if let reading, reading.subjectBox != nil || smoothed.subjectBox == nil {
            absorb(reading)
            lastReadingAt = now
            hasFreshReading = true
        } else if let lastReadingAt, now.timeIntervalSince(lastReadingAt) > 1.5 {
            smoothed = LiveReading()
            bestFaceLight = nil
            lightTipSince = nil
            poseMatch = nil
            givenUp = [:]
            attempts = [:]
            hasFreshReading = false
        }
        roll = blend(roll, rollDegrees)
        return settle(evaluate())
    }

    func evaluate() -> CoachInstruction {
        guard let box = smoothed.subjectBox else { return .start(for: spec) }
        let limits = tolerances
        if let roll, abs(roll) > limits.largeRollDegrees { return .level }
        if smoothed.isFaceOnly, spec.silhouette.count >= 3 { return .checkSetup }
        if let target = targetBox, let fix = framingFix(box, target: target) { return fix }
        if let roll, abs(roll) > limit(limits.rollDegrees, .level) { return .level }
        if let poseMatch, poseMatch.score < limits.poseScore {
            var fix = CoachInstruction.adjustPose(poseMatch.cue)
            fix.correction = poseMatch.correction
            return fix
        }
        if spec.silhouette.count >= 3 && smoothed.silhouette.count < 3 && poseMatch == nil { return .checkSetup }
        if let target = spec.subjectYawDegrees, let live = smoothed.subjectYawDegrees {
            let delta = Self.angleDifference(target, live)
            if abs(delta) > limits.yawDegrees { return .subjectTurn(degrees: delta) }
        }
        if let target = spec.cameraHeightRatio, let live = smoothed.cameraHeightRatio,
           abs(target - live) > limits.heightRatio {
            return .changeHeight(by: (target - live) * spec.subjectHeightMeters * 100,
                                 to: CameraHeightBucket(ratio: target), from: CameraHeightBucket(ratio: live))
        }
        if let targetPitch = spec.pitchDegrees, let livePitch = smoothed.visionPitchDegrees {
            let delta = targetPitch - livePitch
            if abs(delta) > limits.pitchDegrees { return .tilt(degrees: delta) }
        }
        if let measured = spec.distanceMeters, let live = smoothed.distanceMeters, measured > 0 {
            let target = measured / Double(guidePlacement.scale)
            let error = (live - target) / target
            if error > limits.distanceFraction { return .stepCloser(meters: live - target) }
            if error < -limits.distanceFraction { return .stepBack(meters: target - live) }
        }
        // Last, so a spot with no better light never hides the other guidance.
        if let tip = lightTip {
            let since = lightTipSince ?? clock
            lightTipSince = since
            if clock.timeIntervalSince(since) < limits.lightTipSeconds { return tip }
        } else {
            lightTipSince = nil
        }
        if (spec.distanceMeters != nil && smoothed.distanceMeters == nil)
            || (spec.cameraHeightRatio != nil && smoothed.cameraHeightRatio == nil)
            || (spec.subjectYawDegrees != nil && smoothed.subjectYawDegrees == nil)
            || (spec.pitchDegrees != nil && smoothed.visionPitchDegrees == nil)
            || ((referencePose != nil || spec.silhouette.count >= 3) && poseMatch == nil)
            || !givenUp.isEmpty {
            return .checkSetup
        }
        return .hold
    }

    /// Aim first: a body running past the edge has no reliable size until it is back in the frame.
    private func framingFix(_ box: CGRect, target: CGRect) -> CoachInstruction? {
        if let fix = cutOffFix(box, target: target), canStillHelp(fix.kind, error: 2) { return fix }
        let torso = torsoFraming(box, target: target)
        let size = torso?.size ?? box.height / max(target.height, 0.01)
        let sizeLimit = torso == nil ? tolerances.sizeFraction : tolerances.torsoSizeFraction
        let offset = torso?.offset ?? CGSize(width: box.midX - target.midX, height: box.midY - target.midY)
        // Compare sizes as ratios: half as big is as wrong as twice as big.
        let sizeError = size >= 1 ? size - 1 : 1 / max(size, 0.01) - 1
        let sizeFix: CoachInstruction = size > 1 ? .stepBack(meters: nil) : .stepCloser(meters: nil)
        // When one fits inside the other, aiming only swaps which end is off. Distance fixes both.
        // A body cut off by the frame only looks small.
        let isWhole = torso == nil && box.minY > 0.01 && box.maxY < 0.97
        let inside = isWhole && box.minY > target.minY - 0.03 && box.maxY < target.maxY + 0.03
        let around = box.minY < target.minY + 0.03 && box.maxY > target.maxY - 0.03
        let sizeIsOff = sizeError > limit(sizeLimit, sizeFix.kind)
        let sizeStep: (fix: CoachInstruction, error: CGFloat, limit: CGFloat) = (sizeFix, sizeError, sizeLimit)
        let fixes = [
            (offset.width < 0 ? .panLeft : .panRight, abs(offset.width), tolerances.centerOffset),
            sizeIsOff && (size < 1 ? inside : around) ? sizeStep
                : (offset.height < 0 ? .aimUp : .aimDown, abs(offset.height), tolerances.centerOffset),
            sizeStep
        ]
        return fixes.first { $0.error > limit($0.limit, $0.fix.kind) && canStillHelp($0.fix.kind, error: $0.error) }?.fix
    }

    /// False once a tip has been up for a while without the photo getting any closer, such as
    /// "step back" against a wall. It returns if things get clearly worse.
    private func canStillHelp(_ kind: CoachInstruction.Kind, error: CGFloat) -> Bool {
        if let accepted = givenUp[kind] {
            if error < accepted * 1.4 { return false }
            givenUp[kind] = nil
        }
        guard instruction?.kind == kind else { return true }
        guard let attempt = attempts[kind], error > attempt.error * 0.9 else {
            attempts[kind] = (error, 0)
            return true
        }
        // Counts only while this tip shows, so a quick "aim left" in between doesn't start it over.
        attempts[kind]?.seconds += sinceLastUpdate
        guard attempt.seconds + sinceLastUpdate > tolerances.stuckSeconds else { return true }
        givenUp[kind] = error
        attempts[kind] = nil
        return false
    }

    private func limit(_ value: CGFloat, _ kind: CoachInstruction.Kind) -> CGFloat {
        instruction?.kind == kind ? value * tolerances.releaseFraction : value
    }

    /// Position and size from joints both photos show, for when either body runs past the edge or
    /// has its feet hidden, and its outline says little about how close or centered it is.
    private func torsoFraming(_ box: CGRect, target: CGRect) -> (offset: CGSize, size: CGFloat)? {
        guard let source = referenceBox, source.width > 0, source.height > 0,
              feetHidden || [box, source].contains(where: { $0.minY < 0.01 || $0.maxY > 0.99 }) else { return nil }
        let shared = spec.torsoJoints.keys.filter { smoothed.torsoJoints[$0] != nil }
        guard shared.count >= 3 else { return nil }
        let aspect = smoothed.frameAspect ?? 3.0 / 4.0
        func measure(_ points: [CGPoint]) -> (center: CGPoint, spread: CGFloat) {
            let count = CGFloat(points.count)
            let center = CGPoint(x: points.map(\.x).reduce(0, +) / count, y: points.map(\.y).reduce(0, +) / count)
            return (center, points.map { hypot(($0.x - center.x) * aspect, $0.y - center.y) }.reduce(0, +))
        }
        let wanted = measure(shared.compactMap { spec.torsoJoints[$0] }.map {
            CGPoint(x: target.minX + ($0.x - source.minX) / source.width * target.width,
                    y: target.minY + ($0.y - source.minY) / source.height * target.height)
        })
        let live = measure(shared.compactMap { smoothed.torsoJoints[$0] })
        guard wanted.spread > 0.02 else { return nil }
        return (CGSize(width: live.center.x - wanted.center.x, height: live.center.y - wanted.center.y),
                live.spread / wanted.spread)
    }

    /// An outline stops at the photo's edge, so a cut-off subject can look centered and the right size.
    private func cutOffFix(_ box: CGRect, target: CGRect) -> CoachInstruction? {
        guard let source = referenceBox else { return nil }
        // The guide is fitted inside the frame, so the reference itself says whether it was cut off.
        let top = box.minY < 0.01 && min(source.minY, target.minY) > 0.03
        let bottom = box.maxY > 0.99 && max(source.maxY, target.maxY) < 0.97
        // Already taller than wanted with part of them missing: no angle will fit the rest.
        if top || bottom, box.height > target.height * (1 + tolerances.sizeFraction) { return .stepBack(meters: nil) }
        if bottom { return top || box.minY < 0.05 ? .stepBack(meters: nil) : .aimDown }
        if top { return box.maxY > 0.95 ? .stepBack(meters: nil) : .aimUp }
        return nil
    }

    private var feetHidden: Bool {
        guard let referencePose, let live = smoothed.pose else { return false }
        let ankles: [PoseJoint] = [.leftAnkle, .rightAnkle]
        return ankles.contains { referencePose[$0] != nil } && !ankles.contains { live[$0] != nil }
    }

    private var lightTip: CoachInstruction? {
        if faceIsInShadow { return .faceShadow }
        guard let target = spec.light, let live = smoothed.light else { return nil }
        if live.blownBackground - target.blownBackground > tolerances.blownBackground { return .backgroundTooBright }
        let change = live.backgroundStops - target.backgroundStops
        if change < -tolerances.sceneLight { return .sceneTooDark }
        return change > tolerances.sceneLight ? .sceneTooBright : nil
    }

    private var faceIsInShadow: Bool {
        guard let light = smoothed.faceLight else { return false }
        // A reference with a shadowed face is probably a silhouette on purpose.
        if let target = spec.faceLight, light > target - 0.5 { return false }
        return light < -tolerances.faceShadow
            || (light < -1 && (bestFaceLight ?? light) - light > tolerances.faceShadowDrop)
    }

    private func settle(_ next: CoachInstruction) -> CoachInstruction {
        guard let current = instruction, current.shootText != next.shootText else {
            instruction = next
            pendingText = nil
            pendingCount = 0
            return next
        }
        if pendingText == next.shootText {
            pendingCount += 1
        } else {
            pendingText = next.shootText
            pendingCount = 1
        }
        guard pendingCount >= switchAfter else { return current }
        instruction = next
        pendingText = nil
        pendingCount = 0
        return next
    }

    private func absorb(_ reading: LiveReading) {
        if let aspect = reading.frameAspect, aspect.isFinite, aspect > 0, aspect != liveAspect {
            liveAspect = aspect
            placeTarget()
        }
        guard let box = reading.subjectBox else {
            smoothed = LiveReading()
            bestFaceLight = nil
            lightTipSince = nil
            poseMatch = nil
            return
        }
        let previous = smoothed.subjectBox
        smoothed.subjectBox = previous.map { old in
            CGRect(x: blend(old.minX, box.minX), y: blend(old.minY, box.minY),
                   width: blend(old.width, box.width), height: blend(old.height, box.height))
        } ?? box
        smoothed.cameraHeightRatio = reading.cameraHeightRatio.map { blend(smoothed.cameraHeightRatio, $0) }
        smoothed.distanceMeters = reading.distanceMeters.map { blend(smoothed.distanceMeters, $0) }
        smoothed.subjectYawDegrees = reading.subjectYawDegrees.map { new in
            smoothed.subjectYawDegrees.map { $0 + smoothing * Self.angleDifference(new, $0) } ?? new
        }
        smoothed.visionPitchDegrees = reading.visionPitchDegrees
        smoothed.faceLight = reading.faceLight.map { blend(smoothed.faceLight, $0) }
        if let light = smoothed.faceLight { bestFaceLight = max(bestFaceLight ?? light, light) }
        smoothed.light = reading.light.map { new in
            PhotoLight(backgroundStops: blend(smoothed.light?.backgroundStops, new.backgroundStops),
                       blownBackground: blend(smoothed.light?.blownBackground, new.blownBackground),
                       faceSideStops: new.faceSideStops)
        }
        smoothed.torsoJoints = reading.torsoJoints.reduce(into: [:]) { result, joint in
            result[joint.key] = smoothed.torsoJoints[joint.key].map {
                CGPoint(x: blend($0.x, joint.value.x), y: blend($0.y, joint.value.y))
            } ?? joint.value
        }
        smoothed.isFaceOnly = reading.isFaceOnly
        smoothed.frameAspect = reading.frameAspect
        smoothed.pose = reading.pose
        poseMatch = PoseMatcher.compare(reference: referencePose, live: reading.pose)
        smoothed.silhouette = reading.silhouette
        smoothed.measuredSubjectHeight = reading.measuredSubjectHeight
    }

    private func blend(_ old: Double?, _ new: Double) -> Double {
        old.map { $0 + smoothing * (new - $0) } ?? new
    }

    private func blend(_ old: CGFloat, _ new: CGFloat) -> CGFloat {
        old + CGFloat(smoothing) * (new - old)
    }

    /// `a - b` wrapped into -180...180.
    static func angleDifference(_ a: Double, _ b: Double) -> Double {
        var delta = (a - b).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return delta
    }
}

/// Maps reference-image coordinates into the live frame by angular size. The reference is
/// treated as a centered crop of a 3:4 capture; focalRatio accounts for a different lens.
enum FrameMapping {
    static func boundingBox(of points: [CGPoint]) -> CGRect? {
        guard points.count >= 3, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max(),
              maxX - minX > 0.03, maxY - minY > 0.03 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func map(_ point: CGPoint, fromAspect: CGFloat, intoAspect: CGFloat,
                    focalRatio: CGFloat = 1) -> CGPoint {
        let source = CGSize(width: fromAspect, height: 1)
        let destination = CGSize(width: intoAspect, height: 1)
        let sourceDiagonal = diagonal(LensModel.captureFrame(containing: source))
        let destinationDiagonal = diagonal(LensModel.captureFrame(containing: destination))
        let scale = destinationDiagonal / sourceDiagonal * focalRatio
        return CGPoint(x: 0.5 + (point.x - 0.5) * scale * source.width / destination.width,
                       y: 0.5 + (point.y - 0.5) * scale * source.height / destination.height)
    }

    static func map(_ rect: CGRect, fromAspect: CGFloat, intoAspect: CGFloat,
                    focalRatio: CGFloat = 1) -> CGRect {
        let topLeft = map(CGPoint(x: rect.minX, y: rect.minY), fromAspect: fromAspect,
                          intoAspect: intoAspect, focalRatio: focalRatio)
        let bottomRight = map(CGPoint(x: rect.maxX, y: rect.maxY), fromAspect: fromAspect,
                              intoAspect: intoAspect, focalRatio: focalRatio)
        return CGRect(x: topLeft.x, y: topLeft.y, width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)
    }

    /// The part of a live frame that a tall phone preview actually shows. Aspect fill crops
    /// the sides of a 3:4 frame to roughly the middle 60%.
    static let visibleRegion = CGRect(x: 0.2, y: 0.04, width: 0.6, height: 0.92)

    /// Maps a reference outline into the live frame, then keeps it inside `visibleRegion`.
    /// A landscape or wide-lens reference with an off-center subject otherwise maps past the
    /// edge of a portrait preview, leaving a guide nobody can line up with.
    static func mapOutline(_ points: [CGPoint], fromAspect: CGFloat, intoAspect: CGFloat,
                           focalRatio: CGFloat = 1) -> [CGPoint] {
        let mapped = points.map { map($0, fromAspect: fromAspect, intoAspect: intoAspect, focalRatio: focalRatio) }
        guard let box = boundingBox(of: mapped) else { return mapped }
        let fit = fitting(box)
        return mapped.map(fit)
    }

    /// The live-frame target box, placed exactly where `mapOutline` draws the guide.
    static func mapTarget(silhouette: [CGPoint], fallback: CGRect?, fromAspect: CGFloat,
                          intoAspect: CGFloat, focalRatio: CGFloat = 1) -> CGRect? {
        if let box = boundingBox(of: mapOutline(silhouette, fromAspect: fromAspect,
                                                intoAspect: intoAspect, focalRatio: focalRatio)) {
            return box
        }
        guard let fallback else { return nil }
        let mapped = map(fallback, fromAspect: fromAspect, intoAspect: intoAspect, focalRatio: focalRatio)
        let fit = fitting(mapped)
        let topLeft = fit(CGPoint(x: mapped.minX, y: mapped.minY))
        let bottomRight = fit(CGPoint(x: mapped.maxX, y: mapped.maxY))
        return CGRect(x: topLeft.x, y: topLeft.y, width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)
    }

    /// Shrinks a box only if it is larger than the visible region, then slides it inside.
    private static func fitting(_ box: CGRect) -> (CGPoint) -> CGPoint {
        let region = visibleRegion
        guard box.width > 0, box.height > 0 else { return { $0 } }
        let scale = min(1, region.width / box.width, region.height / box.height)
        let halfWidth = box.width * scale / 2
        let halfHeight = box.height * scale / 2
        let centerX = min(max(box.midX, region.minX + halfWidth), region.maxX - halfWidth)
        let centerY = min(max(box.midY, region.minY + halfHeight), region.maxY - halfHeight)
        return { point in
            CGPoint(x: centerX + (point.x - box.midX) * scale,
                    y: centerY + (point.y - box.midY) * scale)
        }
    }

    /// Where a normalized live-frame point appears in a preview that shows the frame with aspect fill.
    static func viewPoint(_ point: CGPoint, frameAspect: CGFloat, viewSize: CGSize) -> CGPoint {
        let scale = max(viewSize.width / frameAspect, viewSize.height)
        let shown = CGSize(width: frameAspect * scale, height: scale)
        return CGPoint(x: (viewSize.width - shown.width) / 2 + point.x * shown.width,
                       y: (viewSize.height - shown.height) / 2 + point.y * shown.height)
    }

    static func framePoint(_ point: CGPoint, frameAspect: CGFloat, viewSize: CGSize) -> CGPoint {
        guard viewSize.width.isFinite, viewSize.height.isFinite, frameAspect.isFinite,
              viewSize.width > 0, viewSize.height > 0, frameAspect > 0 else { return .zero }
        let scale = max(viewSize.width / frameAspect, viewSize.height)
        return CGPoint(x: (point.x - (viewSize.width - frameAspect * scale) / 2) / (frameAspect * scale),
                       y: (point.y - (viewSize.height - scale) / 2) / scale)
    }

    static func frameTranslation(_ translation: CGSize, frameAspect: CGFloat, viewSize: CGSize) -> CGSize {
        guard viewSize.width.isFinite, viewSize.height.isFinite, frameAspect.isFinite,
              viewSize.width > 0, viewSize.height > 0, frameAspect > 0 else { return .zero }
        let scale = max(viewSize.width / frameAspect, viewSize.height)
        return CGSize(width: translation.width / (frameAspect * scale), height: translation.height / scale)
    }

    /// The reference silhouette in preview coordinates, for drawing the pose cutout.
    static func cutout(for spec: ShotSpec, frameAspect: CGFloat = 3.0 / 4.0, viewSize: CGSize) -> [CGPoint] {
        let focalRatio: CGFloat
        switch spec.focalSource {
        case .exif(let millimeters) where millimeters > 0:
            focalRatio = CGFloat(LensModel.phoneMainEquivalentMM / millimeters)
        default:
            focalRatio = 1
        }
        return mapOutline(spec.silhouette, fromAspect: spec.imageAspect, intoAspect: frameAspect,
                          focalRatio: focalRatio)
            .map { viewPoint($0, frameAspect: frameAspect, viewSize: viewSize) }
    }

    private static func diagonal(_ size: CGSize) -> CGFloat { hypot(size.width, size.height) }
}
