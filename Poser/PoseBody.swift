import CoreGraphics
import Foundation
import ImageIO
import Metal
import simd

/// The whole person in a photo, including the joints that are hidden or outside it.
struct Body3D: Codable, Equatable {
    static let joints: [PoseJoint] = [.leftShoulder, .rightShoulder, .leftElbow, .rightElbow, .leftWrist, .rightWrist,
                                      .leftHip, .rightHip, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle]
    static let valueCount = 40

    /// In photo coordinates, with a top-left origin.
    private(set) var points: [PoseJoint: CGPoint] = [:]
    private(set) var head: CGPoint
    /// Meters toward the camera, measured from the hips.
    private(set) var depth: [PoseJoint: Float] = [:]
    private(set) var headDepth: Float
    /// From the right ear to the left one, in meters with Y up and Z toward the camera. Library poses don't have it.
    var ears: SIMD3<Float>?
    /// Two points a meter apart, which carry the scale along when the body is moved.
    private var rulerTop = CGPoint.zero, rulerBottom: CGPoint
    /// Hips whose leg the photo doesn't show at all, and how much of the back is left when both are gone.
    private(set) var hiddenLegs: Set<PoseJoint> = []
    private(set) var backShown: Float = 1

    /// Joint and head coordinates, scale, then an optional right-to-left ear vector.
    init?(values: [Double]) {
        guard values.count == Self.valueCount || values.count == Self.valueCount + 3,
              values.allSatisfy(\.isFinite), values[39] > 0 else { return nil }
        for (index, joint) in Self.joints.enumerated() {
            points[joint] = CGPoint(x: values[index * 3], y: values[index * 3 + 1])
            depth[joint] = Float(values[index * 3 + 2])
        }
        head = CGPoint(x: values[36], y: values[37])
        headDepth = Float(values[38])
        rulerBottom = CGPoint(x: 0, y: values[39])
        if values.count > Self.valueCount { ears = SIMD3(Float(values[40]), Float(values[41]), Float(values[42])) }
    }

    var pointsPerMeter: CGFloat { hypot(rulerBottom.x - rulerTop.x, rulerBottom.y - rulerTop.y) }

    var libraryValues: [Double] {
        var values = Self.joints.flatMap { [Double(points[$0]!.x), Double(points[$0]!.y), Double(depth[$0]!)] }
        values += [Double(head.x), Double(head.y), Double(headDepth), Double(pointsPerMeter)]
        if let ears { values += [Double(ears.x), Double(ears.y), Double(ears.z)] }
        return values.map { ($0 * 10_000).rounded() / 10_000 }
    }

    /// `map` has to keep the body's proportions once it is on screen.
    func moved(by map: (CGPoint) -> CGPoint) -> Body3D {
        var copy = self
        copy.points = points.mapValues(map)
        copy.head = map(head)
        copy.rulerTop = map(rulerTop)
        copy.rulerBottom = map(rulerBottom)
        return copy
    }

    /// The same pose after they turned this much to their right, their head turned this much to their left, and the camera
    /// went up this many degrees around them.
    func turned(by turn: Double, head headTurn: Double, tipped tip: Double, aspect: CGFloat) -> Body3D {
        guard turn != 0 || headTurn != 0 || tip != 0, let left = points[.leftHip], let right = points[.rightHip] else { return self }
        let scale = pointsPerMeter, hips = CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)
        let rotation = simd_quatf(angle: Float(tip) * .pi / 180, axis: SIMD3(1, 0, 0)) * simd_quatf(angle: Float(-turn) * .pi / 180, axis: SIMD3(0, 1, 0))
        func placed(_ point: CGPoint, _ depth: Float) -> (CGPoint, Float) {
            let spot = rotation.act(SIMD3(Float((point.x - hips.x) * aspect / scale), Float((hips.y - point.y) / scale), depth))
            return (CGPoint(x: hips.x + CGFloat(spot.x) * scale / aspect, y: hips.y - CGFloat(spot.y) * scale), spot.z)
        }
        var copy = self
        for (joint, point) in points { (copy.points[joint], copy.depth[joint]) = placed(point, depth[joint] ?? 0) }
        (copy.head, copy.headDepth) = placed(head, headDepth)
        copy.ears = ears.map(simd_quatf(angle: Float(headTurn) * .pi / 180, axis: SIMD3(0, 1, 0)).act)
        return copy
    }

    /// How to scale and then move this body so it covers `other`, the same person placed somewhere else.
    func fit(onto other: Body3D) -> (scale: CGFloat, offset: CGSize) {
        let scale = other.pointsPerMeter / pointsPerMeter
        return (scale, CGSize(width: other.head.x - head.x * scale, height: other.head.y - head.y * scale))
    }

    /// Leaves out legs behind a table or outside a mirror, since those are only a guess.
    func trimmed(to onPerson: (CGPoint) -> Bool) -> Body3D {
        func shown(_ a: CGPoint, _ b: CGPoint, from start: CGFloat = 0) -> [CGFloat] {
            stride(from: start, through: 1, by: 0.05).filter { onPerson(CGPoint(x: a.x + (b.x - a.x) * $0, y: a.y + (b.y - a.y) * $0)) }
        }
        // An outline of someone else says nothing about this body.
        let upper = visible.filter { Self.joints.prefix(6).contains($0.key) }
        guard upper.values.filter(onPerson).count * 2 >= upper.count, !upper.isEmpty else { return self }
        var copy = self
        for (hip, knee, ankle) in [(PoseJoint.leftHip, PoseJoint.leftKnee, PoseJoint.leftAnkle), (.rightHip, .rightKnee, .rightAnkle)] {
            let thigh = shown(points[hip]!, points[knee]!, from: 0.3), shin = shown(points[knee]!, points[ankle]!)
            if thigh.count + shin.count < 3 { copy.hiddenLegs.insert(hip) }
        }
        if copy.hiddenLegs.count == 2 {
            func middle(_ a: PoseJoint, _ b: PoseJoint) -> CGPoint {
                CGPoint(x: (points[a]!.x + points[b]!.x) / 2, y: (points[a]!.y + points[b]!.y) / 2)
            }
            copy.backShown = Float(max(0.35, shown(middle(.leftShoulder, .rightShoulder), middle(.leftHip, .rightHip)).last ?? 1))
        }
        return copy
    }

    /// Of the torso.
    var middle: CGPoint {
        let corners = [PoseJoint.leftShoulder, .rightShoulder, .leftHip, .rightHip].compactMap { points[$0] }
        return CGPoint(x: corners.map(\.x).reduce(0, +) / CGFloat(corners.count), y: corners.map(\.y).reduce(0, +) / CGFloat(corners.count))
    }

    /// Around the joints and head, with room for the rest of the head, hands and feet.
    func box(aspect: CGFloat) -> CGRect {
        let room = pointsPerMeter * 0.12
        return points.values.reduce(CGRect(origin: head, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
            .insetBy(dx: -room / aspect, dy: -room)
    }

    static func isWide(_ bodies: [Body3D], aspect: CGFloat) -> Bool {
        let boxes = bodies.map { $0.box(aspect: aspect).intersection(CGRect(x: 0, y: 0, width: 1, height: 1)) }
        let whole = boxes.dropFirst().reduce(boxes.first ?? .zero) { $0.union($1) }
        return whole.width * aspect > whole.height
    }

    /// The joints inside the photo.
    var visible: [PoseJoint: CGPoint] {
        points.filter { (0...1).contains($0.value.x) && (0...1).contains($0.value.y) }
    }

    /// How many meters `point` is from the skin, and below zero inside. Each limb counts as a tube about as thick as a person's.
    func distance(to point: CGPoint, aspect: CGFloat) -> CGFloat {
        func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        func joint(_ name: PoseJoint) -> CGPoint { points[name] ?? head }
        let neck = middle(joint(.leftShoulder), joint(.rightShoulder)), hips = middle(joint(.leftHip), joint(.rightHip))
        var nearest = CGFloat.infinity
        func tube(_ a: CGPoint, _ b: CGPoint, _ radius: CGFloat) {
            let x = (b.x - a.x) * aspect, y = b.y - a.y, length = x * x + y * y
            let along = (point.x - a.x) * aspect * x + (point.y - a.y) * y
            let share = length == 0 ? 0 : min(1, max(0, along / length))
            nearest = min(nearest, hypot((point.x - a.x) * aspect - share * x, point.y - a.y - share * y) / pointsPerMeter - radius)
        }
        tube(head, head, 0.12)
        tube(head, neck, 0.07)
        tube(neck, hips, 0.15)
        for (shoulder, elbow, wrist, hip, knee, ankle) in [
            (PoseJoint.leftShoulder, PoseJoint.leftElbow, PoseJoint.leftWrist, PoseJoint.leftHip, PoseJoint.leftKnee, PoseJoint.leftAnkle),
            (.rightShoulder, .rightElbow, .rightWrist, .rightHip, .rightKnee, .rightAnkle)
        ] {
            tube(joint(shoulder), joint(hip), 0.09)
            tube(joint(shoulder), joint(elbow), 0.06)
            tube(joint(elbow), joint(wrist), 0.05)
            tube(joint(hip), joint(knee), 0.09)
            tube(joint(knee), joint(ankle), 0.06)
        }
        return nearest
    }

    /// How far off `seen` is on average, as a share of the body's size. Infinite when there is too little to compare.
    func miss(_ seen: [PoseJoint: CGPoint], aspect: CGFloat) -> CGFloat {
        let shared = points.filter { seen[$0.key] != nil }
        let xs = points.values.map { $0.x * aspect }, ys = points.values.map(\.y)
        let size = hypot(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
        guard shared.count >= 3, size > 0 else { return .infinity }
        let total = shared.reduce(0) { $0 + hypot(($1.value.x - seen[$1.key]!.x) * aspect, $1.value.y - seen[$1.key]!.y) }
        return total / CGFloat(shared.count) / size
    }

    /// The same for another reading of this person. Whatever is outside the photo is a guess, so it doesn't count.
    func miss(_ other: Body3D, aspect: CGFloat) -> CGFloat {
        let xs = points.values.map { $0.x * aspect }, ys = points.values.map(\.y)
        let size = hypot(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
        guard size > 0 else { return .infinity }
        let gaps = [(head, other.head)] + other.visible.map { (points[$0.key]!, $0.value) }
        return gaps.reduce(0) { $0 + hypot(($1.0.x - $1.1.x) * aspect, $1.0.y - $1.1.y) } / CGFloat(gaps.count) / size
    }

    /// Whether both are readings of one person. Two who hug are still further apart than this, and so are their heads.
    func isSamePerson(as other: Body3D, aspect: CGFloat) -> Bool {
        hypot((head.x - other.head.x) * aspect, head.y - other.head.y) < 0.08 * max(pointsPerMeter, other.pointsPerMeter)
            || max(miss(other, aspect: aspect), other.miss(self, aspect: aspect)) < 0.15
    }

    /// Joints that Vision, which looks on its own, clearly sees somewhere else. One of the two is wrong, and there is no telling which.
    /// `seen` goes by this body's names, see `matched`.
    func disputed(by seen: [PoseJoint: CGPoint], aspect: CGFloat) -> Set<PoseJoint> {
        let room = CGFloat(simd_length(BodyShape(self, aspect: aspect).back)) * pointsPerMeter * 0.35
        return Set(seen.filter { joint, spot in
            points[joint].map { hypot(($0.x - spot.x) * aspect, $0.y - spot.y) > room } ?? false
        }.keys)
    }

    /// Vision's joints under this body's own names.
    func matched(_ seen: [PoseJoint: CGPoint], aspect: CGFloat) -> [PoseJoint: CGPoint] {
        guard named(like: seen, aspect: aspect).points != points else { return seen }
        return Dictionary(uniqueKeysWithValues: seen.map { ($0.key.mirrored, $0.value) })
    }

    /// Ankles whose lower leg isn't on the person, because it is behind something or below the frame.
    func hiddenAnkles(_ onPerson: (CGPoint) -> Bool) -> Set<PoseJoint> {
        Set([(PoseJoint.leftKnee, PoseJoint.leftAnkle), (.rightKnee, .rightAnkle)].filter { knee, ankle in
            let a = points[knee]!, b = points[ankle]!, spots = stride(from: 0.4, through: 1, by: 0.05)
            return spots.filter { onPerson(CGPoint(x: a.x + (b.x - a.x) * $0, y: a.y + (b.y - a.y) * $0)) }.count < 4
        }.map(\.1))
    }

    /// Vision sometimes calls the left side the right one, mostly from behind. This takes on its names, to compare the two.
    func named(like seen: [PoseJoint: CGPoint], aspect: CGFloat) -> Body3D {
        var swapped = self
        for index in stride(from: 0, to: Self.joints.count, by: 2) {
            let left = Self.joints[index], right = Self.joints[index + 1]
            (swapped.points[left], swapped.points[right]) = (points[right], points[left])
            (swapped.depth[left], swapped.depth[right]) = (depth[right], depth[left])
        }
        swapped.ears = ears.map { -$0 }
        swapped.hiddenLegs = Set(hiddenLegs.map { $0 == .leftHip ? .rightHip : .leftHip })
        return swapped.miss(seen, aspect: aspect) < miss(seen, aspect: aspect) ? swapped : self
    }
}

/// A body in meters around its hips, with Y up and Z toward the camera, so it can be compared with one from another photo.
struct BodyShape {
    private(set) var joints: [PoseJoint: SIMD3<Float>]
    private(set) var head: SIMD3<Float>
    private(set) var ears: SIMD3<Float>?
    /// See `HandReader`. As deep as their wrists, by wrist.
    private(set) var hands: [PoseJoint: SIMD3<Float>] = [:]
    /// Joints inside the photo, without legs that are hidden behind something.
    let shown: Set<PoseJoint>

    /// `aspect` is the width of the photo or frame over its height.
    init(_ body: Body3D, aspect: CGFloat, hands places: [PoseJoint: CGPoint] = [:]) {
        let scale = body.pointsPerMeter
        joints = body.points.reduce(into: [:]) {
            $0[$1.key] = SIMD3(Float($1.value.x * aspect / scale), Float(-$1.value.y / scale), body.depth[$1.key] ?? 0)
        }
        let hips = (joints[.leftHip]! + joints[.rightHip]!) / 2
        joints = joints.mapValues { $0 - hips }
        head = SIMD3(Float(body.head.x * aspect / scale), Float(-body.head.y / scale), body.headDepth) - hips
        ears = body.ears
        hands = places.reduce(into: [:]) {
            $0[$1.key] = SIMD3(Float($1.value.x * aspect / scale), Float(-$1.value.y / scale), body.depth[$1.key] ?? 0) - hips
        }
        var hidden: Set<PoseJoint> = []
        if body.hiddenLegs.contains(.leftHip) { hidden.formUnion([.leftKnee, .leftAnkle]) }
        if body.hiddenLegs.contains(.rightHip) { hidden.formUnion([.rightKnee, .rightAnkle]) }
        shown = Set(body.visible.keys).subtracting(hidden)
    }

    func blended(from old: BodyShape?, by amount: Float) -> BodyShape {
        guard let old else { return self }
        var copy = self
        copy.joints = joints.reduce(into: [:]) { $0[$1.key] = simd_mix(old.joints[$1.key]!, $1.value, SIMD3(repeating: amount)) }
        copy.head = simd_mix(old.head, head, SIMD3(repeating: amount))
        copy.hands = hands.reduce(into: [:]) { $0[$1.key] = simd_mix(old.hands[$1.key] ?? $1.value, $1.value, SIMD3(repeating: amount)) }
        if let ears, let before = old.ears { copy.ears = simd_mix(before, ears, SIMD3(repeating: amount)) }
        return copy
    }

    /// Seen from a camera this much higher.
    func tipped(by degrees: Double) -> BodyShape { rotated(by: degrees, around: SIMD3(1, 0, 0)) }

    /// After they turn this much to their right.
    func turned(by degrees: Double) -> BodyShape { rotated(by: -degrees, around: SIMD3(0, 1, 0)) }

    private func rotated(by degrees: Double, around axis: SIMD3<Float>) -> BodyShape {
        let turn = simd_quatf(angle: Float(degrees) * .pi / 180, axis: axis)
        var copy = self
        copy.joints = joints.mapValues { turn.act($0) }
        copy.head = turn.act(head)
        copy.hands = hands.mapValues { turn.act($0) }
        return copy
    }

    /// The same body with one limb in another place.
    func moving(_ places: [PoseJoint: SIMD3<Float>]) -> BodyShape {
        var copy = self
        copy.joints.merge(places) { $1 }
        return copy
    }

    /// Meters around the torso. Times `Body3D.pointsPerMeter`, it says how big someone looks whatever their pose,
    /// and was the steadiest measure of size in tests.
    var torsoLength: Float {
        [line(.leftShoulder, .rightShoulder), line(.rightShoulder, .rightHip), line(.rightHip, .leftHip), line(.leftHip, .leftShoulder)]
            .map(simd_length).reduce(0, +)
    }

    var showsLegs: Bool { shown.contains(.leftKnee) || shown.contains(.rightKnee) }
    /// The same for a photo without the hips.
    var neckAndShoulders: Float {
        simd_length(line(.leftShoulder, .rightShoulder)) + 2 * simd_distance(head, (joints[.leftShoulder]! + joints[.rightShoulder]!) / 2)
    }
    /// Too little of the arms and legs shows to compare them, as in a head and shoulders photo.
    var isPortrait: Bool {
        PoseMatcher.limbs.reduce(0) { $0 + (shown.isSuperset(of: [$1.root, $1.bend]) ? shown.contains($1.end) ? 2 : 1 : 0) } < 2
    }

    func line(_ from: PoseJoint, _ to: PoseJoint) -> SIMD3<Float> { joints[to]! - joints[from]! }

    /// From the hips to the shoulders.
    var back: SIMD3<Float> { (joints[.leftShoulder]! + joints[.rightShoulder]!) / 2 }
    /// Toward their left side.
    private var across: SIMD3<Float> { line(.rightShoulder, .leftShoulder) + line(.rightHip, .leftHip) }

    /// Level directions toward their left and their front. Nil when they lie on their side, which has neither.
    var facing: (left: SIMD3<Float>, front: SIMD3<Float>)? {
        let level = across * SIMD3(1, 0, 1)
        guard simd_length(level) > max(0.05, simd_length(across) * 0.5) else { return nil }
        let left = simd_normalize(level)
        return (left, simd_cross(left, SIMD3(0, 1, 0)))
    }

    /// Positive when the camera is on their left, like `ShotSpec.subjectYawDegrees`.
    var yawDegrees: Double? { facing.map { -Double(atan2($0.front.x, $0.front.z)) * 180 / .pi } }

    /// Which way their head points, positive to their left. The line between the ears shows it from any side.
    var headYawDegrees: Double? {
        ears.flatMap { simd_length(SIMD2($0.x, $0.z)) > 0.05 ? Double(atan2(-$0.z, $0.x)) * 180 / .pi : nil }
    }

    /// How far their upper body tips toward the camera, which is also how far above them the camera is.
    var tipDegrees: Double { Double(asin(max(-1, min(1, back.z / max(simd_length(back), 0.01))))) * 180 / .pi }
}

/// What a pose is about, the way a photographer would say it. Read from the 3D body, so the photo and the live view are
/// understood the same way and it costs nothing per frame.
extension BodyShape {
    enum HandSpot { case aboveHead, face, crossed, together, knee, lap, hip, side }
    enum Posture { case sitting, standing }
    enum LegSpot { case crossed, leftUp, rightUp, leftForward, rightForward }

    /// A foot directly below a named joint gives the person a stopping point.
    func footAnchor(_ ankle: PoseJoint) -> PoseJoint? {
        guard ankle == .leftAnkle || ankle == .rightAnkle, legSpot == nil,
              let posture, abs(tipDegrees) < 15 else { return nil }
        let hip: PoseJoint = ankle == .leftAnkle ? .leftHip : .rightHip
        let knee: PoseJoint = ankle == .leftAnkle ? .leftKnee : .rightKnee
        guard shown.isSuperset(of: [hip, knee, ankle]) else { return nil }
        let down = SIMD3<Float>(0, -1, 0)
        guard Self.degrees(line(knee, ankle), down) < 15 else { return nil }
        if posture == .sitting { return knee }
        return Self.degrees(line(hip, knee), down) < 15 ? hip : nil
    }

    /// Where a hand rests. Nil when it is nowhere in particular.
    func handSpot(isLeft: Bool) -> HandSpot? {
        let sides: [(PoseJoint, PoseJoint, PoseJoint, PoseJoint, PoseJoint)] = [
            (.leftShoulder, .leftElbow, .leftWrist, .leftHip, .leftKnee), (.rightShoulder, .rightElbow, .rightWrist, .rightHip, .rightKnee)
        ]
        let (own, other) = isLeft ? (sides[0], sides[1]) : (sides[1], sides[0])
        func at(_ joint: PoseJoint) -> SIMD3<Float> { joints[joint]! }
        // As if their torso were half a meter long.
        let size = simd_length(back) / 0.5
        let wrist = at(own.2), otherWrist = at(other.2)
        func isNear(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ meters: Float) -> Bool { simd_distance(a, b) < meters * size }
        func gap(to a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
            let line = b - a, share = simd_clamp(simd_dot(wrist - a, line) / max(simd_length_squared(line), 1e-6), 0, 1)
            return simd_distance(wrist, a + line * share)
        }
        if wrist.y > head.y + 0.22 * size { return .aboveHead }
        if isNear(wrist, head, 0.27) { return .face }
        if isNear(wrist, at(other.1), 0.17), isNear(otherWrist, at(own.1), 0.2) { return .crossed }
        if isNear(wrist, otherWrist, 0.14) { return .together }
        if Self.degrees(at(own.4) - at(own.3), -back) > 45, min(gap(to: at(own.3), at(own.4)), gap(to: at(other.3), at(other.4))) < 0.17 * size {
            return isNear(wrist, at(own.4), 0.2) || isNear(wrist, at(other.4), 0.2) ? .knee : .lap
        }
        let elbow = Self.degrees(at(own.0) - at(own.1), wrist - at(own.1))
        if isNear(wrist, at(own.3), 0.24), elbow < 145 { return .hip }
        return elbow > 150 && Self.degrees(wrist - at(own.0), SIMD3(0, -1, 0)) < 25 ? .side : nil
    }

    /// The hand measured from what it rests on, as if their torso were a meter long. Unlike the name of the spot, this doesn't
    /// jump when a reading is slightly off.
    func handOffset(from spot: HandSpot, isLeft: Bool, byHand: Bool = false) -> SIMD3<Float> {
        let base: SIMD3<Float>
        switch spot {
        case .aboveHead, .face: base = head
        case .crossed: base = joints[isLeft ? .rightElbow : .leftElbow]!
        case .together: base = joints[isLeft ? .rightWrist : .leftWrist]!
        case .knee, .lap, .hip: base = joints[isLeft ? .leftHip : .rightHip]!
        case .side: base = joints[isLeft ? .leftShoulder : .rightShoulder]!
        }
        let wrist: PoseJoint = isLeft ? .leftWrist : .rightWrist
        // A hand is only seen flat.
        if byHand, let hand = hands[wrist] { return (hand - base) * SIMD3(1, 1, 0) / max(simd_length(back), 0.01) }
        return (joints[wrist]! - base) / max(simd_length(back), 0.01)
    }

    /// Where a hand near the face is, in words that are true of any hand there. Nil when only the wrist is known.
    func placeByHead(isLeft: Bool) -> String? {
        guard hands[isLeft ? .leftWrist : .rightWrist] != nil else { return nil }
        let offset = handOffset(from: .face, isLeft: isLeft, byHand: true)
        return offset.y > 0.12 ? "to the top of their head" : offset.y < -0.24 ? "to their chin" : abs(offset.x) > 0.22 ? "beside their head" : "to their face"
    }

    /// Nil in between, or when their legs don't show.
    var posture: Posture? {
        guard shown.isSuperset(of: [.leftKnee, .rightKnee]) else { return nil }
        let thighs = [line(.leftHip, .leftKnee), line(.rightHip, .rightKnee)]
        let bend = thighs.map { Self.degrees($0, -back) }
        // Someone standing can bend forward as far, but their legs still point down.
        if bend.min()! > 50, thighs.allSatisfy({ Self.degrees($0, SIMD3(0, -1, 0)) > 35 }) { return .sitting }
        return bend.max()! < 35 ? .standing : nil
    }

    /// Legs folded under them. Crouching and sitting on the ground or a step look too alike to tell apart.
    var isLow: Bool {
        guard shown.isSuperset(of: [.leftKnee, .rightKnee, .leftAnkle, .rightAnkle]) else { return false }
        return [(PoseJoint.leftHip, PoseJoint.leftKnee, PoseJoint.leftAnkle), (.rightHip, .rightKnee, .rightAnkle)].allSatisfy { hip, knee, ankle in
            let reach = line(hip, ankle)
            return Self.degrees(line(knee, hip), line(knee, ankle)) < 75 && reach.y < -0.1 && simd_length(SIMD2(reach.x, reach.z)) < 0.4
        }
    }

    /// Nil when the legs do nothing in particular, or their feet don't show.
    var legSpot: LegSpot? {
        guard let feet = feetOffset else { return nil }
        if posture != .sitting {
            guard standsOnALeg else { return nil }
            if abs(feet.y) > 0.5 { return feet.y > 0 ? .leftUp : .rightUp }
            if abs(feet.z) > 0.76 { return feet.z > 0 ? .leftForward : .rightForward }
        }
        return feet.x < -0.08 ? .crossed : nil
    }

    /// From the right foot to the left one: toward their left, up, and toward their front, as if their torso were a meter long.
    var feetOffset: SIMD3<Float>? {
        guard shown.isSuperset(of: [.leftKnee, .rightKnee, .leftAnkle, .rightAnkle]) else { return nil }
        let left = simd_normalize(line(.rightHip, .leftHip)), front = simd_normalize(simd_cross(left, back))
        let feet = line(.rightAnkle, .leftAnkle)
        return SIMD3(simd_dot(feet, left), feet.y, simd_dot(feet, front)) / max(simd_length(back), 0.01)
    }

    /// Upright on at least one straight leg, which rules out lying down and sitting on steps.
    private var standsOnALeg: Bool {
        let down = SIMD3<Float>(0, -1, 0)
        return posture != .sitting && Self.degrees(back, -down) < 45 && [(PoseJoint.leftHip, PoseJoint.leftKnee, PoseJoint.leftAnkle), (.rightHip, .rightKnee, .rightAnkle)]
            .contains { hip, knee, ankle in Self.degrees(line(hip, knee), down) < 35 && Self.degrees(line(knee, ankle), down) < 35 }
    }

    /// How far their weight is to the side of their feet, as if their torso were a meter long. Someone standing freely stays
    /// near zero, so more means something else holds them up. Nil when they sit or their feet don't show.
    var sideLean: Float? {
        guard standsOnALeg, feetOffset != nil else { return nil }
        func x(_ a: PoseJoint, _ b: PoseJoint) -> Float { (joints[a]!.x + joints[b]!.x) / 2 }
        // Each part's share of a body's weight.
        let weight = 0.08 * head.x + 0.25 * x(.leftShoulder, .rightShoulder) + 0.05 * x(.leftElbow, .rightElbow)
            + 0.05 * x(.leftWrist, .rightWrist) + 0.22 * x(.leftKnee, .rightKnee) + 0.1 * x(.leftAnkle, .rightAnkle)
        let feet = [joints[.leftAnkle]!.x, joints[.rightAnkle]!.x]
        return (weight - min(max(weight, feet.min()!), feet.max()!)) / max(simd_length(back), 0.01)
    }

    static func degrees(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Double {
        Double(acos(max(-1, min(1, simd_dot(a, b) / max(simd_length(a) * simd_length(b), 1e-6))))) * 180 / .pi
    }
}

private enum BundledBodies {
    static let all: [String: [Double]] = {
        guard let url = Bundle.main.url(forResource: "bodies", withExtension: "json", subdirectory: "PinterestLibrary"),
              let data = try? Data(contentsOf: url) else { return [:] }
        let bodies = (try? JSONDecoder().decode([String: [Double]].self, from: data)) ?? [:]
        return bodies.merging(BundledPeople.named.mapValues(\.body)) { $1 }
    }()
}

extension ReferenceAsset {
    /// Worked out ahead of time by Tools/ReferenceLibrary/bodies.py, with a model too big for the phone.
    var body: Body3D? { BundledBodies.all[assetName].flatMap(Body3D.init(values:)) }

    var bodyShape: BodyShape? {
        guard let body, let url = Bundle.main.url(forResource: sharedPhoto ?? assetName, withExtension: "jpg", subdirectory: "PinterestLibrary/previews"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let size = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = size[kCGImagePropertyPixelWidth] as? Double, let height = size[kCGImagePropertyPixelHeight] as? Double,
              height > 0 else { return nil }
        return BodyShape(body, aspect: width / height)
    }
}

/// The smooth 3D body drawn over the camera. It lines up with the photo and keeps the real depth of every joint.
struct PoseBody {
    enum Part: Float {
        case torso, leftArm, rightArm, leftLeg, rightLeg, head
        /// From the body outward. Empty for parts the coaching never points at.
        var joints: [PoseJoint] { PoseBody.limbs.first { $0.part == self }?.joints ?? [] }
    }
    struct Tube {
        let a, b: SIMD3<Float>
        let radius: Float
        let part: Part
        /// Runs smoothly into the torso, like a shoulder. The rest of a limb stays its own shape.
        let melts: Bool
    }

    /// Meters, with Y up and Z toward the camera.
    private(set) var tubes: [Tube] = []
    let joints: [PoseJoint: SIMD3<Float>]
    let pointsPerMeter: Float

    private static let limbs: [(part: Part, joints: [PoseJoint])] = [
        (.leftArm, [.leftShoulder, .leftElbow, .leftWrist]), (.rightArm, [.rightShoulder, .rightElbow, .rightWrist]),
        (.leftLeg, [.leftHip, .leftKnee, .leftAnkle]), (.rightLeg, [.rightHip, .rightKnee, .rightAnkle])
    ]

    static func part(of joint: PoseJoint) -> Part? { limbs.first { $0.joints.contains(joint) }?.part }

    init(_ body: Body3D) {
        let scale = Float(body.pointsPerMeter)
        pointsPerMeter = scale
        func place(_ point: CGPoint, _ depth: Float) -> SIMD3<Float> {
            SIMD3(Float(point.x) / scale, -Float(point.y) / scale, depth)
        }
        let p = Dictionary(uniqueKeysWithValues: body.points.map { ($0.key, place($0.value, body.depth[$0.key] ?? 0)) })
        joints = p

        func add(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ radius: Float, _ part: Part, melts: Bool = false) {
            tubes.append(Tube(a: a, b: b, radius: radius, part: part, melts: melts))
        }
        let skull = place(body.head, body.headDepth)
        add(skull, skull, 0.104, .head)
        let chest = (p[.leftShoulder]! + p[.rightShoulder]!) / 2, hips = (p[.leftHip]! + p[.rightHip]!) / 2
        let across = simd_normalize(p[.leftShoulder]! - p[.rightShoulder]! + SIMD3(1e-5, 0, 0))
        let hipLine = simd_normalize(p[.leftHip]! - p[.rightHip]! + SIMD3(1e-5, 0, 0))
        let collar = simd_mix(chest, hips, SIMD3(repeating: 0.10)), ribs = simd_mix(chest, hips, SIMD3(repeating: 0.12))
        add(collar + across * 0.085, collar - across * 0.085, 0.074, .torso)
        let seat = simd_mix(chest, hips, SIMD3(repeating: body.backShown))
        for side in [Float(-1), 0, 1] { add(ribs + across * 0.07 * side, seat + hipLine * 0.045 * side, 0.075, .torso) }

        for limb in Self.limbs where !body.hiddenLegs.contains(limb.joints[0]) {
            let arm = limb.part == .leftArm || limb.part == .rightArm
            let radius: Float = arm ? 0.045 : 0.058
            let start = simd_mix(p[limb.joints[0]]!, arm ? chest : hips, SIMD3(repeating: arm ? 0.12 : 0.1))
            let bend = p[limb.joints[1]]!
            var end = p[limb.joints[2]]!
            if arm, simd_distance(end, bend) > 0.02 { end += simd_normalize(end - bend) * 0.05 }
            let into = simd_mix(bend, start, SIMD3(repeating: 0.32)), out = simd_mix(bend, end, SIMD3(repeating: 0.32))
            var last = simd_mix(start, into, SIMD3(repeating: 0.4))
            add(start, last, radius, limb.part, melts: true)
            for step in 0...8 {
                let t = SIMD3(repeating: Float(step) / 8)
                let next = simd_mix(simd_mix(into, bend, t), simd_mix(bend, out, t), t)
                add(last, next, radius, limb.part)
                last = next
            }
            add(last, end, radius, limb.part)
        }
    }
}

/// Draws a `PoseBody` once into an image. The body only changes with the pose or the part to fix, so nothing
/// runs while the camera is moving.
final class PoseBodyRenderer: @unchecked Sendable {
    static let shared = PoseBodyRenderer()

    private struct Uniforms {
        var origin: SIMD2<Float>, size: SIMD2<UInt32>
        var pixelsPerMeter: Float, front: Float, back: Float
        /// One bit for each part.
        var focus: UInt32, count: UInt32, pink: UInt32
    }

    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let function = try? device.makeLibrary(source: Self.source, options: nil).makeFunction(name: "body"),
              let pipeline = try? device.makeComputePipelineState(function: function) else { return nil }
        self.queue = queue
        self.pipeline = pipeline
    }

    /// Compiles the shader and draws once, so the first pose doesn't wait for either.
    static func warmUp() {
        Task.detached(priority: .utility) {
            guard let body = Body3D(values: (0..<Body3D.valueCount).map { Double($0 % 7) }) else { return }
            _ = shared?.render(PoseBody(body), focus: [], in: CGSize(width: 32, height: 32), scale: 1)
        }
    }

    /// The image and where it goes, both in the coordinates the body was built from.
    func render(_ body: PoseBody, focus: Set<PoseBody.Part>, isPink: Bool = false, in size: CGSize, scale: CGFloat) -> (image: CGImage, frame: CGRect)? {
        let meters = CGFloat(body.pointsPerMeter)
        let bounds = body.tubes.reduce(CGRect.null) { box, tube in
            [tube.a, tube.b].reduce(box) {
                $0.union(CGRect(x: CGFloat($1.x), y: CGFloat(-$1.y), width: 0, height: 0)
                    .insetBy(dx: -CGFloat(tube.radius + 0.03), dy: -CGFloat(tube.radius + 0.03)))
            }
        }
        let pixels = meters * scale
        let area = CGRect(x: bounds.minX * pixels, y: bounds.minY * pixels, width: bounds.width * pixels, height: bounds.height * pixels)
            .intersection(CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)).integral
        guard !area.isEmpty, area.width.isFinite, area.height.isFinite else { return nil }
        let width = Int(area.width), height = Int(area.height)

        let tubes = body.tubes.flatMap { [SIMD4($0.a, $0.radius), SIMD4($0.b, $0.part.rawValue + ($0.melts ? 0.5 : 0))] }
        let depths = body.tubes.flatMap { [$0.a.z + $0.radius, $0.b.z + $0.radius, $0.a.z - $0.radius, $0.b.z - $0.radius] }
        var uniforms = Uniforms(origin: SIMD2(Float(area.minX), Float(area.minY)), size: SIMD2(UInt32(width), UInt32(height)),
                                pixelsPerMeter: Float(pixels), front: depths.max()! + 0.03, back: depths.min()! - 0.03,
                                focus: focus.reduce(0) { $0 | 1 << UInt32($1.rawValue) }, count: UInt32(body.tubes.count), pink: isPink ? 1 : 0)
        guard let output = queue.device.makeBuffer(length: width * height * 4, options: .storageModeShared),
              let input = queue.device.makeBuffer(bytes: tubes, length: tubes.count * MemoryLayout<SIMD4<Float>>.stride),
              let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else { return nil }
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(input, offset: 0, index: 0)
        encoder.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setBuffer(output, offset: 0, index: 2)
        encoder.dispatchThreadgroups(MTLSize(width: (width + 7) / 8, height: (height + 7) / 8, depth: 1),
                                     threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed,
              let data = CGDataProvider(data: Data(bytes: output.contents(), count: width * height * 4) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return (image, CGRect(x: area.minX / scale, y: area.minY / scale, width: area.width / scale, height: area.height / scale))
    }

    // Compiled when first used, so building the app doesn't need Xcode's separate Metal toolchain.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Tube { float4 a; float4 b; }; // a.w is the radius, b.w the part, plus a half where it melts into the torso
    struct Uniforms { float2 origin; uint2 size; float pixels; float front; float back; uint focus; uint count; uint pink; };

    float capsule(float3 p, float3 a, float3 b, float r) {
        float3 ba = b - a, pa = p - a;
        return length(pa - ba * saturate(dot(pa, ba) / max(dot(ba, ba), 1e-8))) - r;
    }

    float blend(float a, float b, float k) {
        float h = max(k - abs(a - b), 0.0) / k;
        return min(a, b) - h * h * k * 0.25;
    }

    // Limbs melt into the torso but not into each other, so crossed arms and legs stay readable.
    float shape(float3 p, constant Tube *tubes, uint count) {
        float d[6] = {9, 9, 9, 9, 9, 9}, roots[6] = {9, 9, 9, 9, 9, 9};
        for (uint i = 0; i < count; i++) {
            int part = int(tubes[i].b.w);
            float next = capsule(p, tubes[i].a.xyz, tubes[i].b.xyz, tubes[i].a.w);
            if (fract(tubes[i].b.w) > 0.25) roots[part] = min(roots[part], next);
            d[part] = part == 0 ? blend(d[0], next, 0.06) : min(d[part], next);
        }
        float limbs = 9;
        for (int i = 1; i < 5; i++) limbs = min(limbs, min(d[i], blend(d[0], roots[i], 0.05)));
        return min(min(limbs, d[0]), d[5]);
    }

    kernel void body(constant Tube *tubes [[buffer(0)]], constant Uniforms &u [[buffer(1)]],
                     device uchar4 *out [[buffer(2)]], uint2 id [[thread_position_in_grid]]) {
        if (id.x >= u.size.x || id.y >= u.size.y) return;
        device uchar4 &pixel = out[id.y * u.size.x + id.x];
        pixel = uchar4(0);
        float2 at = (u.origin + float2(id) + 0.5) / u.pixels * float2(1, -1);

        float gap = 9;
        for (uint i = 0; i < u.count; i++)
            gap = min(gap, capsule(float3(at, 0), float3(tubes[i].a.xy, 0), float3(tubes[i].b.xy, 0), tubes[i].a.w));
        if (gap > 0.03) return;

        float3 p = float3(at, u.front);
        float near = 9, edge = 0.8 / u.pixels;
        bool hit = false;
        for (int i = 0; i < 90 && p.z > u.back; i++) {
            float d = shape(p, tubes, u.count);
            near = min(near, d);
            if (d < 0.0008) { hit = true; break; }
            p.z -= d;
        }
        if (!hit && near >= edge) return;

        bool fixing = u.focus != 0;
        float3 tint = fixing ? float3(1.15, 1.15, 1.2) : u.pink ? float3(1.25, 0.36, 0.72) : float3(0.28, 0.42, 1.25);
        float base = fixing ? 0.3 : 0.62;
        float3 color = tint;
        float alpha = 1 - near / edge;
        if (hit) {
            float2 e = float2(0.002, 0);
            float3 n = normalize(float3(shape(p + e.xyy, tubes, u.count) - shape(p - e.xyy, tubes, u.count),
                                        shape(p + e.yxy, tubes, u.count) - shape(p - e.yxy, tubes, u.count),
                                        shape(p + e.yyx, tubes, u.count) - shape(p - e.yyx, tubes, u.count)));
            float light = max(0.0, dot(n, normalize(float3(-0.5, 0.8, 0.7)))) * 0.55 + 0.5;
            float rim = pow(1 - saturate(n.z), 2.5);
            float crease = clamp(shape(p + n * 0.05, tubes, u.count) / 0.05, 0.55, 1.0);
            if (fixing) {
                float mine = 9, others = 9;
                for (uint i = 0; i < u.count; i++) {
                    float d = capsule(p, tubes[i].a.xyz, tubes[i].b.xyz, tubes[i].a.w);
                    if ((u.focus >> uint(tubes[i].b.w)) & 1) mine = min(mine, d); else others = min(others, d);
                }
                float heat = saturate((others - mine) / 0.03 + 0.5);
                tint = mix(tint, u.pink ? float3(1.25, 0.30, 0.62) : float3(0.12, 0.78, 1.25), heat);
                base = mix(base, 0.88, heat);
            }
            // A dark line beside anything clearly in front, and a little more light on what is nearer.
            float line = 0;
            for (uint i = 0; i < u.count; i++) {
                float2 a = tubes[i].a.xy, ba = tubes[i].b.xy - a;
                float t = saturate(dot(p.xy - a, ba) / max(dot(ba, ba), 1e-8));
                float beside = length(p.xy - a - ba * t) - tubes[i].a.w;
                float ahead = mix(tubes[i].a.z, tubes[i].b.z, t) - p.z;
                line = max(line, smoothstep(0.0, 0.03, ahead) * (1 - smoothstep(0.004, 0.022, beside)));
            }
            float depth = mix(0.8, 1.15, saturate((p.z - u.back) / max(u.front - u.back, 0.001)));
            color = (tint * light * crease * depth + rim * 0.45) * (1 - 0.6 * line);
            alpha = max(base + (1 - base) * rim, line * 0.85);
        }
        pixel = uchar4(float4(saturate(color) * alpha, alpha) * 255);
    }
    """
}
