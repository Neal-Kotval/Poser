import CoreGraphics
import Foundation

enum CameraHeightBucket: String, CaseIterable {
    case ground, knee, hip, chest, eye, overhead

    init(ratio: Double) {
        switch ratio {
        case ..<0.15: self = .ground
        case ..<0.35: self = .knee
        case ..<0.6: self = .hip
        case ..<0.8: self = .chest
        case ..<1.0: self = .eye
        default: self = .overhead
        }
    }

    var label: String {
        switch self {
        case .ground: "Ground level"
        case .knee: "Knee height"
        case .hip: "Hip height"
        case .chest: "Chest height"
        case .eye: "Eye level"
        case .overhead: "Above head"
        }
    }
}

/// How the camera was held for a photo, which shows in its lines and horizon.
struct PhotoTilt: Codable, Equatable {
    /// Positive when the camera points up.
    let pitchDegrees: Double
    /// How far the lens sees, in photo heights.
    let focalHeights: Double

    /// Worked out ahead of time by Tools/ReferenceLibrary/tilts.py. Photos it wasn't sure about are left out.
    static let bundled: [String: PhotoTilt] = {
        guard let url = Bundle.main.url(forResource: "tilts", withExtension: "json", subdirectory: "PinterestLibrary"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: PhotoTilt].self, from: data)) ?? [:]
    }()

    /// How many degrees the camera is above someone at this height in the picture.
    func degreesAbove(_ y: CGFloat) -> Double { -pitchDegrees - atan((0.5 - Double(y)) / focalHeights) * 180 / .pi }
}

/// Where the reference photo was taken from. Camera height and angles are relative to the
/// subject's body; distance is absolute for a subject of `subjectHeightMeters`.
struct ShotSpec: Codable, Equatable {
    enum Source: String, Codable { case pose3D, pose2D, fallback }
    enum FocalSource: Codable, Equatable { case exif(millimeters: Double), assumedPhoneLens }

    let source: Source
    /// Camera height above the ground divided by the subject's height.
    let cameraHeightRatio: Double?
    /// Horizontal distance from the photographer to the subject, in meters.
    let distanceMeters: Double?
    let distanceIsApproximate: Bool
    /// Positive when the camera is tilted up.
    let pitchDegrees: Double?
    /// Positive when the camera sits toward the subject's left side.
    let subjectYawDegrees: Double?
    let horizonDegrees: Double?
    /// Normalized to the reference image, top-left origin.
    var subjectBox: CGRect?
    /// Normalized to the reference image, top-left origin.
    let silhouette: [CGPoint]
    let subjectHeightMeters: Double
    let focalSource: FocalSource
    /// Reference image width divided by height.
    let imageAspect: CGFloat
    /// See `FaceLight.stops`. Nil when no face was readable.
    var faceLight: Double? = nil
    var faceTurn: FaceTurn? = nil
    var light: PhotoLight? = nil
    /// Head and torso joints in photo coordinates. Unlike an outline, their spacing keeps growing
    /// when the body runs past the edge.
    var torsoJoints: [PoseJoint: CGPoint] = [:]
    var body: Body3D? = nil
    /// The same person read by the model the live camera uses. See `PoseMatcher.compare(references:live:doubt:)`.
    var quickBody: Body3D? = nil
    /// Joints Vision sees anywhere in the photo, by the body's names. Without them, a limb is hidden. Nil when Vision didn't find the person.
    var seenJoints: Set<PoseJoint>? = nil
    /// See `HandReader.hands`.
    var hands: [PoseJoint: CGPoint]? = nil
    var tilt: PhotoTilt? = nil

    init(source: Source, cameraHeightRatio: Double? = nil, distanceMeters: Double? = nil,
         distanceIsApproximate: Bool = true, pitchDegrees: Double? = nil, subjectYawDegrees: Double? = nil,
         horizonDegrees: Double? = nil, subjectBox: CGRect? = nil, silhouette: [CGPoint] = [],
         subjectHeightMeters: Double = ShotSpecEstimator.defaultSubjectHeight,
         focalSource: FocalSource = .assumedPhoneLens, imageAspect: CGFloat = 3.0 / 4.0) {
        self.source = source
        self.cameraHeightRatio = cameraHeightRatio
        self.distanceMeters = distanceMeters
        self.distanceIsApproximate = distanceIsApproximate
        self.pitchDegrees = pitchDegrees
        self.subjectYawDegrees = subjectYawDegrees
        self.horizonDegrees = horizonDegrees
        self.subjectBox = subjectBox
        self.silhouette = silhouette
        self.subjectHeightMeters = subjectHeightMeters
        self.focalSource = focalSource
        self.imageAspect = imageAspect
    }

    var heightBucket: CameraHeightBucket? { cameraHeightRatio.map(CameraHeightBucket.init(ratio:)) }

    func withSubjectBox(_ box: CGRect?) -> ShotSpec {
        var copy = self
        copy.subjectBox = box ?? subjectBox
        return copy
    }

    var cameraHeightMeters: Double? { cameraHeightRatio.map { $0 * subjectHeightMeters } }

    var distanceLabel: String? { distanceMeters.map(Self.formatDistance) }

    /// Walking steps, which are easier to judge on location than meters.
    static func steps(_ meters: Double) -> String {
        let count = max(1, Int((meters / 0.75).rounded()))
        return count == 1 ? "a step" : "about \(count) steps"
    }

    static func formatDistance(_ meters: Double) -> String {
        let roundedMeters = max(0.5, (meters * 2).rounded() / 2)
        let roundedFeet = max(1.5, (meters * 3.28084 * 2).rounded() / 2)
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
        return "≈\(roundedMeters.formatted(style)) m (\(roundedFeet.formatted(style)) ft)"
    }

    func shotGeometry(fallback: ShotGeometry) -> ShotGeometry {
        ShotGeometry(
            cameraHeightMeters: cameraHeightMeters.map { max(0.15, $0) } ?? fallback.cameraHeightMeters,
            distanceMeters: distanceMeters.map { max(0.5, ($0 * 2).rounded() / 2) } ?? fallback.distanceMeters,
            tiltDegrees: pitchDegrees.map { Int(($0 / 5).rounded()) * 5 } ?? fallback.tiltDegrees,
            inferredFromPose: source != .fallback,
            spec: self
        )
    }
}
