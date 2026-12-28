import CoreGraphics
import Foundation
import simd

struct PoseMatch {
    let score: Int
    var cue: String
    let comparedJoints: Int
    var correction: PoseJoint?
    /// Degrees they should turn to their right, and that the camera should be higher. Only known from a 3D body.
    var turnDegrees = 0.0
    var riseDegrees = 0.0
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
    /// only counts when all of them show it. `seen` holds the joints Vision found as well: the rest are partly
    /// guessed, so they get more room. Pass nil when `live` is as exact as the reference.
    static func compare(references: [BodyShape], live: BodyShape, seen: Set<PoseJoint>? = nil) -> PoseMatch? {
        guard let reference = references.first else { return nil }
        let parts = differences(references: references, live: live, seen: seen)
        guard !parts.isEmpty else { return nil }
        let score = score(parts)
        var match = PoseMatch(score: score, cue: "Pose is close to the reference", comparedJoints: reference.shown.intersection(live.shown).count)
        let turns = references.map { target in
            target.yawDegrees.flatMap { yaw in live.yawDegrees.map { LiveCoach.angleDifference(yaw, $0) } } ?? 0
        }
        match.turnDegrees = agreed(turns)
        // A camera at another height tips the whole body. If tipping it back doesn't help, they are only leaning.
        let rise = agreed(references.map { $0.tipDegrees - live.tipDegrees })
        if self.score(differences(references: references, live: live.tipped(by: rise), seen: seen)) > score { match.riseDegrees = rise }
        if score >= 85 { return match }
        let upright = SIMD3<Float>(0, 1, 0)
        let lean = (target: degrees(reference.back, upright), live: degrees(live.back, upright))
        if abs(lean.target - lean.live) > 45 {
            match.cue = lean.target > lean.live ? "Lie back like the reference" : "Sit or stand up like the reference"
        } else if score < 35 {
            match.cue = "This is a different pose. Check the reference photo"
        } else if let worst = parts.max(by: { $0.degrees * $0.weight < $1.degrees * $1.weight }), worst.degrees >= 25 {
            match.cue = worst.cue ?? cue(for: worst.joint, reference: reference, live: live)
            if worst.cue == nil { match.correction = worst.joint }
        } else {
            return PoseMatch(score: 85, cue: match.cue, comparedJoints: match.comparedJoints,
                             turnDegrees: match.turnDegrees, riseDegrees: match.riseDegrees)
        }
        return match
    }

    private static func degrees(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Double {
        Double(acos(max(-1, min(1, simd_dot(a, b) / max(simd_length(a) * simd_length(b), 1e-6))))) * 180 / .pi
    }

    /// Empty when too little of the body shows in both.
    private static func differences(references: [BodyShape], live: BodyShape, seen: Set<PoseJoint>?) -> [Part] {
        let shown = references[0].shown.intersection(live.shown)
        func least(_ difference: (BodyShape) -> Double) -> Double { references.map(difference).min() ?? 0 }
        func room(_ joints: PoseJoint...) -> Double { seen.map { $0.isSuperset(of: joints) ? 0 : 25 } ?? 0 }

        var parts: [Part] = []
        for limb in limbs where shown.isSuperset(of: [limb.root, limb.bend]) {
            let upper = least { degrees($0.line(limb.root, limb.bend), live.line(limb.root, limb.bend)) }
            parts.append(Part(joint: limb.bend, degrees: max(0, upper - room(limb.root, limb.bend)), weight: limb.weight))
            guard shown.contains(limb.end) else { continue }
            // A slightly bent elbow turns the forearm a lot while the hand barely moves.
            let lower = least {
                let part = degrees($0.line(limb.bend, limb.end), live.line(limb.bend, limb.end))
                let whole = ($0.line(limb.root, limb.end), live.line(limb.root, limb.end))
                guard min(simd_length(whole.0), simd_length(whole.1)) > 0.1 else { return part }
                return (part + degrees(whole.0, whole.1)) / 2
            }
            parts.append(Part(joint: limb.end, degrees: max(0, lower - room(limb.bend, limb.end)), weight: limb.weight))
        }
        guard parts.count >= 2 else { return [] }
        if shown.isSuperset(of: [.leftShoulder, .rightShoulder, .leftHip, .rightHip]) {
            parts.append(Part(joint: .neck, degrees: least { degrees($0.back, live.back) }, cue: "Match how the body leans in the reference"))
        }
        if shown.isSuperset(of: [.leftShoulder, .rightShoulder]) {
            parts.append(Part(joint: .leftShoulder, degrees: least {
                degrees($0.line(.leftShoulder, .rightShoulder), live.line(.leftShoulder, .rightShoulder))
            }, cue: "Level your shoulders like the reference"))
        }
        return parts
    }

    private static let limbs: [(root: PoseJoint, bend: PoseJoint, end: PoseJoint, weight: Double)] = [
        (.leftShoulder, .leftElbow, .leftWrist, 1.5), (.rightShoulder, .rightElbow, .rightWrist, 1.5),
        (.leftHip, .leftKnee, .leftAnkle, 1), (.rightHip, .rightKnee, .rightAnkle, 1)
    ]

    /// The smallest of several readings, or zero when they point different ways.
    private static func agreed(_ values: [Double]) -> Double {
        guard values.allSatisfy({ $0 > 0 }) || values.allSatisfy({ $0 < 0 }) else { return 0 }
        return values.min { abs($0) < abs($1) } ?? 0
    }

    private static func cue(for joint: PoseJoint, reference: BodyShape, live: BodyShape) -> String {
        guard let limb = limbs.first(where: { $0.bend == joint || $0.end == joint }) else { return "Match the reference pose" }
        let isLeft = limb.root == .leftShoulder || limb.root == .leftHip
        let part = "your \(isLeft ? "left" : "right") \(limb.root == .leftShoulder || limb.root == .rightShoulder ? "arm" : "leg")"
        let move = reference.line(limb.root, joint) / max(simd_length(reference.back), 0.1)
            - live.line(limb.root, joint) / max(simd_length(live.back), 0.1)
        let out = live.facing.map { simd_dot(move, $0.left) * (isLeft ? 1 : -1) } ?? 0
        let forward = live.facing.map { simd_dot(move, $0.front) } ?? 0
        if abs(move.y) >= max(abs(out), abs(forward)) { return "\(move.y > 0 ? "Raise" : "Lower") \(part)" }
        if abs(out) >= abs(forward) { return out > 0 ? "Move \(part) outward" : "Bring \(part) inward" }
        return "Move \(part) \(forward > 0 ? "forward" : "back")"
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
