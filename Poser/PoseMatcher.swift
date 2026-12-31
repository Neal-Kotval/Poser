import CoreGraphics
import Foundation
import simd

struct PoseMatch {
    let score: Int
    /// Only for flat poses. A 3D body has `fixes`.
    var cue: String
    let comparedJoints: Int
    var correction: PoseJoint?
    /// Degrees they should turn to their right, and that the camera should be higher. Only known from a 3D body.
    var turnDegrees = 0.0
    var riseDegrees = 0.0
    /// What is left to change in the pose itself once the turn and the camera's height are taken out.
    var fixes: [PoseFix] = []
}

/// One arm, leg or lean that differs from the reference.
struct PoseFix {
    enum Move: String, CaseIterable { case raise, lower, outward, inward, forward, back, bend, straighten, left, right }

    /// The end of the limb, or nil for the upper body.
    let joint: PoseJoint?
    let degrees: Double
    /// How many degrees closer to the reference a small move each way brings it.
    let gains: [Move: Double]
    /// Where that hand rests in the reference.
    var spot: BodyShape.HandSpot?
    /// Whether the live hand is about where the reference has it.
    var isNear = false
    /// How far the hand itself is from its place, where 1 is the most that still counts as there. Zero when only the wrist is known.
    var handGap = 0.0
    var isThere: Bool { spot != nil && isNear }
    var best: Move {
        Move.allCases.max { gains[$0, default: -.infinity] < gains[$1, default: -.infinity] } ?? .raise
    }
}

enum PoseMatcher {
    /// Compares the angles of the arms, legs, torso and shoulders. Joint positions and outlines also
    /// change with someone's build and clothes, so they would mark down the right pose.
    static func compare(reference: PoseSkeleton?, live: PoseSkeleton?) -> PoseMatch? {
        guard let reference, let live else { return nil }
        let legs: Set<PoseJoint> = [.leftKnee, .rightKnee, .leftAnkle, .rightAnkle]
        let arms: Set<PoseJoint> = [.leftElbow, .rightElbow, .leftWrist, .rightWrist]
        let shared = Set(reference.points.keys).intersection(live.points.keys)
        let showsLegs = !legs.isDisjoint(with: reference.points.keys)
        // Legs behind a bed or below the frame leave the upper body to compare, if enough of it shows.
        let sharesLegs = showsLegs && !shared.isDisjoint(with: legs)
        guard shared.count >= (sharesLegs ? 5 : 6), !shared.isDisjoint(with: arms) else { return nil }
        let parts = differences(reference: reference, live: live)
        guard !parts.isEmpty else { return nil }

        let score = score(parts)
        func match(_ cue: String) -> PoseMatch { PoseMatch(score: score, cue: cue, comparedJoints: shared.count) }

        if score >= 85 { return match("Pose is close to the reference") }
        if let cue = differentPoseCue(reference: reference, live: live, score: score) { return match(cue) }
        if let worst = parts.max(by: { $0.degrees * $0.weight < $1.degrees * $1.weight }), worst.degrees >= 25 {
            let facingCamera = isFacingCamera(live: live, reference: reference)
            var result = match(worst.cue ?? cue(for: worst.joint, dx: worst.dx, dy: worst.dy, facingCamera: facingCamera))
            if worst.cue == nil { result.correction = worst.joint }
            return result
        }
        // Several small differences and none worth naming: a tip here could not say what to change.
        return PoseMatch(score: max(score, 85), cue: "Pose is close to the reference", comparedJoints: shared.count)
    }

    /// Compares 3D bodies, which also covers limbs that are hidden or point at the camera.
    /// `references` are readings of one photo by different models. Each model has its own habits, so a difference
    /// only counts when all of them show it. `doubt` is extra room in degrees for joints that may be misread.
    /// `exposed` are the ends of live limbs that clearly show although the photo hides them, see `judges`.
    /// `uprightTip` is the `tipDegrees` someone standing straight would have, going by how the phone is held.
    /// `cameraRise` is how much higher the camera has to go, when that is known for both. Then the bodies don't have to show it.
    static func compare(references: [BodyShape], live: BodyShape, doubt: [PoseJoint: Double] = [:],
                        exposed: Set<PoseJoint> = [], uprightTip: Double? = nil, cameraRise: Double? = nil) -> PoseMatch? {
        guard let reference = references.first else { return nil }
        let parts = differences(references: references, live: live, doubt: doubt, exposed: exposed)
        guard !parts.isEmpty else { return nil }
        let score = score(parts)
        // Several small differences and none worth naming.
        let isClose = parts.max { $0.degrees * $0.weight < $1.degrees * $1.weight }.map { $0.degrees < 25 } ?? true
        var match = PoseMatch(score: isClose ? max(score, 85) : score, cue: "", comparedJoints: reference.shown.intersection(live.shown).count)
        let turns = references.map { target in
            target.yawDegrees.flatMap { yaw in live.yawDegrees.map { LiveCoach.angleDifference(yaw, $0) } } ?? 0
        }
        // Nearly the other way around, one reading can say left and the other right.
        match.turnDegrees = agreed(turns.map { turns[0] + LiveCoach.angleDifference($0, turns[0]) })
        // A camera at another height tips the whole body. If tipping it back doesn't help, they are only leaning.
        func wanted(from tip: Double) -> Double { agreed(references.map { $0.tipDegrees - tip }) }
        var rise = wanted(from: live.tipDegrees)
        // A higher camera tips the legs as well, and leaning only the upper body. When the legs don't settle it,
        // the phone's own tilt has to show the difference too.
        func legs(_ body: BodyShape) -> Double {
            let off = differences(references: references, live: body, doubt: doubt, exposed: exposed).filter { [.leftKnee, .rightKnee, .leftAnkle, .rightAnkle].contains($0.joint) }
            return off.reduce(0) { $0 + $1.degrees } / Double(max(off.count, 1))
        }
        if let uprightTip, legs(live) - legs(live.tipped(by: rise)) < abs(rise) * 0.2 { rise = agreed([rise, wanted(from: uprightTip)]) }
        if let cameraRise { match.riseDegrees = cameraRise } else if self.score(differences(references: references, live: live.tipped(by: rise), doubt: doubt, exposed: exposed)) > score { match.riseDegrees = rise }
        match.fixes = fixes(references: references, live: live.turned(by: match.turnDegrees).tipped(by: match.riseDegrees), doubt: doubt, exposed: exposed)
        return match
    }

    /// The readings of the photo that count for a limb. When the photo hides it they are guesses, and any pose that fits one
    /// of them would pass. The first comes from the better model. The others make up for the live model guessing the same way,
    /// so they don't count when the live limb is in plain sight.
    private static func judges(_ references: [BodyShape], _ root: PoseJoint, _ bend: PoseJoint, _ end: PoseJoint, exposed: Set<PoseJoint>) -> [BodyShape] {
        guard let first = references.first, exposed.contains(end) else { return references }
        return references.filter { degrees($0.line(root, bend), first.line(root, bend)) < agreement && degrees($0.line(root, end), first.line(root, end)) < agreement }
    }
    private static let agreement = 40.0

    /// Joints to compare. A knee the photo shows and the live view doesn't is below the frame, so it can't be where the photo has it.
    private static func compared(_ references: [BodyShape], _ live: BodyShape) -> Set<PoseJoint> {
        let first = references[0]
        let below = limbs.filter { limb in
            limb.root == .leftHip || limb.root == .rightHip ? first.shown.isSuperset(of: [limb.root, limb.bend]) && !live.shown.contains(limb.bend)
                && references.allSatisfy { degrees($0.line(limb.root, limb.bend), first.line(limb.root, limb.bend)) < agreement } : false
        }
        return first.shown.intersection(live.shown).union(below.flatMap { [$0.root, $0.bend] })
    }

    /// Limbs in plain sight in the photo that the live camera's model reads as pointing somewhere else entirely. It would
    /// read the right pose just as wrong, so only a person can compare them. `seen` is what Vision found in the photo, if it found anyone.
    static func unreadable(_ references: [BodyShape], seen: Set<PoseJoint>?) -> [PoseJoint] {
        guard references.count > 1 else { return [] }
        let shown = references[0].shown.intersection(seen ?? references[0].shown)
        return limbs.filter { limb in
            shown.isSuperset(of: [limb.root, limb.bend]) && [limb.bend, limb.end].contains { end in
                shown.contains(end) && references.dropFirst().allSatisfy { degrees($0.line(limb.root, end), references[0].line(limb.root, end)) > 60 }
            }
        }.map(\.end)
    }

    /// `live` already faces the way the reference does.
    /// How far a hand can be from its place, in torso lengths. Two readings of the same photo are almost never this far apart.
    private static let handRoom: Float = 0.3
    /// The same for the hand itself. On a retake it moved less than 0.1 in 97 of 100 photos.
    private static let handSpace: Float = 0.25
    /// Where there is no name for the place, people have more room.
    private static let openSpace: Float = 0.4

    /// In the same units as `PoseFix.handGap`. Nil unless both show the hand.
    private static func handGap(_ references: [BodyShape], _ live: BodyShape, from spot: BodyShape.HandSpot?, wrist: PoseJoint) -> Double? {
        guard live.hands[wrist] != nil, references.first?.hands[wrist] != nil else { return nil }
        let isLeft = wrist == .leftWrist, base = spot ?? .side, hand = live.handOffset(from: base, isLeft: isLeft, byHand: true)
        return references.map { Double(simd_distance($0.handOffset(from: base, isLeft: isLeft, byHand: true), hand) / (spot == nil ? openSpace : handSpace)) }.min()
    }

    private static func spot(_ references: [BodyShape], wrist: PoseJoint) -> BodyShape.HandSpot? {
        let spots = Set(references.compactMap { $0.handSpot(isLeft: wrist == .leftWrist) })
        return spots.count == 1 ? references[0].handSpot(isLeft: wrist == .leftWrist) : nil
    }

    /// How far the limbs and head of the same person turned between two readings by the same model.
    static func movement(from old: BodyShape, to new: BodyShape) -> Double {
        let parts = limbs.filter { new.shown.isSuperset(of: [$0.root, $0.bend]) }
            .flatMap { new.shown.contains($0.end) ? [($0.root, $0.bend), ($0.bend, $0.end)] : [($0.root, $0.bend)] }
        let head = old.ears.flatMap { before in new.ears.map { degrees(before, $0) } } ?? 0
        return parts.reduce(head) { max($0, degrees(old.line($1.0, $1.1), new.line($1.0, $1.1))) }
    }

    static func fixes(references: [BodyShape], live: BodyShape, doubt: [PoseJoint: Double], exposed: Set<PoseJoint> = []) -> [PoseFix] {
        guard let first = references.first else { return [] }
        let shown = compared(references, live)
        var fixes: [PoseFix] = []
        for limb in limbs where shown.isSuperset(of: [limb.root, limb.bend]) {
            let showsEnd = shown.contains(limb.end)
            let references = judges(references, limb.root, limb.bend, limb.end, exposed: exposed)
            /// The upper and lower half of the limb, each against the reference that agrees with it most.
            func errors(_ body: BodyShape) -> (upper: Double, lower: Double) {
                let upper = references.map { degrees($0.line(limb.root, limb.bend), body.line(limb.root, limb.bend)) }.min() ?? 0
                guard showsEnd else { return (upper, 0) }
                let lower = references.map { target in
                    let part = degrees(target.line(limb.bend, limb.end), body.line(limb.bend, limb.end))
                    let whole = (target.line(limb.root, limb.end), body.line(limb.root, limb.end))
                    // A slightly bent elbow turns the forearm a lot while the hand barely moves.
                    guard min(simd_length(whole.0), simd_length(whole.1)) > 0.1 else { return part }
                    return (part + degrees(whole.0, whole.1)) / 2
                }.min() ?? 0
                return (upper, lower)
            }
            let now = errors(live)
            let worst = max(now.upper - (doubt[limb.bend] ?? 0), showsEnd ? now.lower - (doubt[limb.end] ?? 0) : 0)
            let isArm = showsEnd && (limb.end == .leftWrist || limb.end == .rightWrist)
            let spot = isArm ? spot(references, wrist: limb.end) : nil
            let gap = isArm ? handGap(references, live, from: spot, wrist: limb.end) : nil
            // Without a place to name, only a wrong angle says which way to move.
            guard worst > 0 || (spot != nil && (gap ?? 0) > 0) else { continue }
            let isLeft = limb.root == .leftShoulder || limb.root == .leftHip
            var gains: [PoseFix.Move: Double] = [:]
            for (move, body) in moves(limb.root, limb.bend, limb.end, of: live, isLeft: isLeft, bends: showsEnd) {
                let then = errors(body)
                gains[move] = now.upper + now.lower - then.upper - then.lower
            }
            // A hanging arm starts the same way whether it goes out or up, so where it ends decides the word.
            let vague: [PoseFix.Move] = first.line(limb.root, showsEnd ? limb.end : limb.bend).y > 0 ? [.outward, .inward, .forward, .back] : [.raise]
            for move in vague { gains[move]? -= 1 }
            var fix = PoseFix(joint: limb.end, degrees: worst, gains: gains)
            if showsEnd, limb.root == .leftShoulder || limb.root == .rightShoulder {
                fix.spot = spot
                fix.handGap = gap ?? 0
                let base = spot ?? .side, hand = live.handOffset(from: base, isLeft: isLeft)
                let wristIsNear = references.contains { simd_distance($0.handOffset(from: base, isLeft: isLeft), hand) < handRoom }
                fix.isNear = spot == nil ? wristIsNear : gap.map { $0 < 1 } ?? wristIsNear
            }
            fixes.append(fix)
        }
        guard !fixes.isEmpty || shown.count >= 4 else { return [] }
        if shown.isSuperset(of: [.leftShoulder, .rightShoulder, .leftHip, .rightHip]), let facing = live.facing {
            let lean = references.map { degrees($0.back, live.back) }.min() ?? 0
            let off = simd_normalize(first.back) - simd_normalize(live.back)
            let left = Double(simd_dot(off, facing.left)), front = Double(simd_dot(off, facing.front))
            fixes.append(PoseFix(joint: nil, degrees: lean, gains: [.left: left, .right: -left, .forward: front, .back: -front]))
        }
        return fixes
    }

    /// The limb after a small move in each direction someone can be asked for.
    private static func moves(_ root: PoseJoint, _ bend: PoseJoint, _ end: PoseJoint, of live: BodyShape,
                              isLeft: Bool, bends: Bool) -> [(PoseFix.Move, BodyShape)] {
        let start = live.joints[root]!, upper = live.line(root, bend), lower = live.line(bend, end)
        func turned(_ line: SIMD3<Float>, toward goal: SIMD3<Float>) -> simd_quatf? {
            let axis = simd_cross(line, goal)
            guard simd_length(axis) > 0.001 else { return nil }
            // Stops at the goal, so an arm that already hangs can't be lowered further.
            return simd_quatf(angle: Float(min(20, degrees(line, goal)) * .pi / 180), axis: simd_normalize(axis))
        }
        var goals: [(PoseFix.Move, SIMD3<Float>)] = [(.raise, SIMD3(0, 1, 0)), (.lower, SIMD3(0, -1, 0))]
        if let facing = live.facing {
            let out = facing.left * (isLeft ? 1 : -1)
            goals += [(.outward, out), (.inward, -out), (.forward, facing.front), (.back, -facing.front)]
        }
        var result = goals.compactMap { move, goal in
            turned(bends ? upper + lower : upper, toward: goal).map { turn in
                (move, live.moving([bend: start + turn.act(upper), end: start + turn.act(upper + lower)]))
            }
        }
        if bends {
            // A straight limb can only fold one way: hands come forward and feet go back.
            let fold = live.facing.map { $0.front * (bend == .leftKnee || bend == .rightKnee ? -1 : 1) } ?? .zero
            let folded = degrees(upper, lower) > 15 ? -upper : -upper + fold * simd_length(upper) * 1.5
            for (move, goal) in [(PoseFix.Move.straighten, upper), (.bend, folded)] {
                if let turn = turned(lower, toward: goal) { result.append((move, live.moving([end: start + upper + turn.act(lower)]))) }
            }
        }
        return result
    }

    private static func degrees(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Double { BodyShape.degrees(a, b) }

    /// Empty when too little of the body shows in both.
    private static func differences(references: [BodyShape], live: BodyShape, doubt: [PoseJoint: Double], exposed: Set<PoseJoint>) -> [Part] {
        let shown = compared(references, live)
        func least(_ difference: (BodyShape) -> Double) -> Double { references.map(difference).min() ?? 0 }

        var parts: [Part] = []
        for limb in limbs where shown.isSuperset(of: [limb.root, limb.bend]) {
            let judges = judges(references, limb.root, limb.bend, limb.end, exposed: exposed)
            func least(_ difference: (BodyShape) -> Double) -> Double { judges.map(difference).min() ?? 0 }
            let upper = least { degrees($0.line(limb.root, limb.bend), live.line(limb.root, limb.bend)) }
            parts.append(Part(joint: limb.bend, degrees: max(0, upper - (doubt[limb.bend] ?? 0)), weight: limb.weight))
            guard shown.contains(limb.end) else { continue }
            // A slightly bent elbow turns the forearm a lot while the hand barely moves.
            let lower = least {
                let part = degrees($0.line(limb.bend, limb.end), live.line(limb.bend, limb.end))
                let whole = ($0.line(limb.root, limb.end), live.line(limb.root, limb.end))
                guard min(simd_length(whole.0), simd_length(whole.1)) > 0.1 else { return part }
                return (part + degrees(whole.0, whole.1)) / 2
            }
            parts.append(Part(joint: limb.end, degrees: max(0, lower - (doubt[limb.end] ?? 0)), weight: limb.weight))
        }
        let isPortrait = references[0].isPortrait
        guard parts.count >= 2 || isPortrait else { return [] }
        if shown.isSuperset(of: [.leftShoulder, .rightShoulder, .leftHip, .rightHip]) {
            parts.append(Part(joint: .neck, degrees: least { degrees($0.back, live.back) }))
        }
        // A portrait often cuts off one shoulder, and the other one says where it is.
        if shown.isSuperset(of: [.leftShoulder, .rightShoulder]) || isPortrait && !shown.isDisjoint(with: [.leftShoulder, .rightShoulder]) {
            parts.append(Part(joint: .leftShoulder, degrees: least {
                degrees($0.line(.leftShoulder, .rightShoulder), live.line(.leftShoulder, .rightShoulder))
            }))
        }
        return parts
    }

    static let limbs: [(root: PoseJoint, bend: PoseJoint, end: PoseJoint, weight: Double)] = [
        (.leftShoulder, .leftElbow, .leftWrist, 1.5), (.rightShoulder, .rightElbow, .rightWrist, 1.5),
        (.leftHip, .leftKnee, .leftAnkle, 1), (.rightHip, .rightKnee, .rightAnkle, 1)
    ]

    /// The smallest of several readings, or zero when they point different ways.
    private static func agreed(_ values: [Double]) -> Double {
        guard values.allSatisfy({ $0 > 0 }) || values.allSatisfy({ $0 < 0 }) else { return 0 }
        return values.min { abs($0) < abs($1) } ?? 0
    }

    private static func score(_ parts: [Part]) -> Int {
        func credit(_ part: Part) -> Double { 1 - min(1, max(0, (part.degrees - 12) / 48)) }
        let mean = parts.reduce(0) { $0 + credit($1) * $1.weight } / parts.reduce(0) { $0 + $1.weight }
        // One wrong arm should not disappear among everything that is right.
        return Int((100 * (0.7 * mean + 0.3 * (parts.map(credit).min() ?? 0))).rounded())
    }

    private struct Part {
        let joint: PoseJoint
        var degrees: Double
        /// How far the end moved from the reference in a flat photo, in torso lengths.
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        var weight = 1.0
        var cue: String?
    }

    private static func differences(reference: PoseSkeleton, live: PoseSkeleton) -> [Part] {
        func middle(_ pose: PoseSkeleton, _ a: PoseJoint, _ b: PoseJoint) -> CGPoint? {
            guard let first = pose[a], let second = pose[b] else { return nil }
            return CGPoint(x: (first.x + second.x) / 2, y: (first.y + second.y) / 2)
        }
        func torso(_ pose: PoseSkeleton) -> CGVector? {
            guard let top = middle(pose, .leftShoulder, .rightShoulder), let bottom = middle(pose, .leftHip, .rightHip) else { return nil }
            return CGVector(dx: bottom.x - top.x, dy: bottom.y - top.y)
        }
        func line(_ pose: PoseSkeleton, _ from: PoseJoint, _ to: PoseJoint) -> CGVector? {
            guard let start = pose[from], let end = pose[to] else { return nil }
            return CGVector(dx: end.x - start.x, dy: end.y - start.y)
        }
        func length(_ vector: CGVector) -> CGFloat { hypot(vector.dx, vector.dy) }
        /// In torso lengths. A part pointing at the camera looks too short to have a direction.
        func scaled(_ pose: PoseSkeleton, _ vector: CGVector?) -> CGVector? {
            let body = max(0.1, torso(pose).map(length) ?? line(pose, .leftShoulder, .rightShoulder).map(length) ?? 0.3)
            guard let vector, length(vector) > body * 0.15 else { return nil }
            return CGVector(dx: vector.dx / body, dy: vector.dy / body)
        }
        func part(_ joint: PoseJoint, weight: Double = 1, _ direction: (PoseSkeleton) -> CGVector?) -> Part? {
            guard let target = scaled(reference, direction(reference)), let current = scaled(live, direction(live)) else { return nil }
            let cosine = max(-1, min(1, (target.dx * current.dx + target.dy * current.dy) / (length(target) * length(current))))
            return Part(joint: joint, degrees: Double(acos(cosine)) * 180 / .pi,
                        dx: current.dx - target.dx, dy: current.dy - target.dy, weight: weight)
        }
        func limb(_ root: PoseJoint, _ bend: PoseJoint, _ end: PoseJoint, weight: Double) -> [Part] {
            let upper = part(bend, weight: weight) { line($0, root, bend) }
            let lower = part(end, weight: weight) { line($0, bend, end) }
            if let upper, var lower {
                // A slightly bent elbow turns the forearm a lot while the hand barely moves.
                if let whole = part(end, weight: weight, { line($0, root, end) }) {
                    lower.degrees = (lower.degrees + whole.degrees) / 2
                }
                return [upper, lower]
            }
            // With one hand hidden, its upper arm still shows whether the arm is up or down.
            let whole = part(end, weight: weight) { line($0, root, end) }
                ?? upper ?? part(bend, weight: weight) { line($0, root, end) ?? line($0, root, bend) }
            return [whole ?? lower].compactMap { $0 }
        }
        var parts = limb(.leftShoulder, .leftElbow, .leftWrist, weight: 1.5)
            + limb(.rightShoulder, .rightElbow, .rightWrist, weight: 1.5)
            + limb(.leftHip, .leftKnee, .leftAnkle, weight: 1)
            + limb(.rightHip, .rightKnee, .rightAnkle, weight: 1)
        if var lean = part(.neck, torso) {
            lean.cue = "Match how the body leans in the reference"
            parts.append(lean)
        }
        if var shoulders = part(.leftShoulder, { line($0, .leftShoulder, .rightShoulder) }) {
            shoulders.cue = shoulders.degrees > 90 ? "Turn around like the reference" : "Level your shoulders like the reference"
            parts.append(shoulders)
        }
        return parts
    }

    /// Naming one arm or leg is no help when the whole body is in another position.
    private static func differentPoseCue(reference: PoseSkeleton, live: PoseSkeleton, score: Int) -> String? {
        if let target = torsoLean(reference), let current = torsoLean(live), abs(target - current) > 45 {
            return target > current ? "Lie back like the reference" : "Sit or stand up like the reference"
        }
        return score < 35 ? "This is a different pose. Check the reference photo" : nil
    }

    /// Degrees between the torso and vertical: 0 upright, 90 lying down.
    private static func torsoLean(_ skeleton: PoseSkeleton) -> Double? {
        guard let leftShoulder = skeleton[.leftShoulder], let rightShoulder = skeleton[.rightShoulder],
              let leftHip = skeleton[.leftHip], let rightHip = skeleton[.rightHip] else { return nil }
        let dx = (leftHip.x + rightHip.x - leftShoulder.x - rightShoulder.x) / 2
        let dy = (leftHip.y + rightHip.y - leftShoulder.y - rightShoulder.y) / 2
        guard hypot(dx, dy) > 0.05 else { return nil }
        return abs(Double(atan2(dx, dy))) * 180 / .pi
    }

    private static func isFacingCamera(live: PoseSkeleton?, reference: PoseSkeleton?) -> Bool {
        for skeleton in [live, reference] {
            if let left = skeleton?[.leftShoulder], let right = skeleton?[.rightShoulder],
               abs(right.x - left.x) > 0.01 {
                return right.x - left.x < 0
            }
        }
        return false
    }

    private static func cue(for joint: PoseJoint, dx: CGFloat, dy: CGFloat, facingCamera: Bool) -> String {
        let signedDX = facingCamera ? -dx : dx
        switch joint {
        case .leftWrist, .leftElbow:
            if abs(dy) > abs(dx) { return dy > 0 ? "Raise your left arm" : "Lower your left arm" }
            return signedDX > 0 ? "Move your left arm outward" : "Bring your left arm inward"
        case .rightWrist, .rightElbow:
            if abs(dy) > abs(dx) { return dy > 0 ? "Raise your right arm" : "Lower your right arm" }
            return signedDX < 0 ? "Move your right arm outward" : "Bring your right arm inward"
        case .leftKnee, .leftAnkle:
            return "Adjust your left leg to match the guide"
        case .rightKnee, .rightAnkle:
            return "Adjust your right leg to match the guide"
        default:
            return "Match the reference pose"
        }
    }
}

enum SilhouetteMatcher {
    /// Screen-space overlap for outlines already mapped into the same frame.
    static func frameOverlap(reference: [CGPoint], live: [CGPoint]) -> Int? {
        guard let target = raster(reference), let current = raster(live) else { return nil }
        return Int((100 * intersectionOverUnion(target, current)).rounded())
    }

    private static let grid = 48

    private static func raster(_ points: [CGPoint]) -> [Bool]? {
        guard points.count >= 3, points.allSatisfy({ point in
            point.x.isFinite && point.y.isFinite &&
            (-0.05...1.05).contains(point.x) && (-0.05...1.05).contains(point.y)
        }) else { return nil }
        let bounds = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        guard bounds.width > 0.03, bounds.height > 0.03 else { return nil }
        let polygon = CGMutablePath()
        for (index, point) in points.enumerated() {
            if index == 0 { polygon.move(to: point) } else { polygon.addLine(to: point) }
        }
        polygon.closeSubpath()
        var pixels = [Bool]()
        pixels.reserveCapacity(grid * grid)
        for y in 0..<grid {
            for x in 0..<grid {
                pixels.append(polygon.contains(CGPoint(x: (CGFloat(x) + 0.5) / CGFloat(grid),
                                                      y: (CGFloat(y) + 0.5) / CGFloat(grid))))
            }
        }
        guard pixels.filter({ $0 }).count >= 4 else { return nil }
        return pixels
    }

    private static func intersectionOverUnion(_ a: [Bool], _ b: [Bool]) -> Double {
        var intersection = 0
        var union = 0
        for index in a.indices {
            if a[index] && b[index] { intersection += 1 }
            if a[index] || b[index] { union += 1 }
        }
        return union > 0 ? Double(intersection) / Double(union) : 0
    }
}
