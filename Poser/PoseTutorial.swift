import SwiftUI

struct ReferenceStartingSetup {
    var distanceMeters: Double
    var heightMeters: Double
    var tiltDegrees: Double

    init(spec: ShotSpec? = nil, faceDistanceMeters: Double? = nil) {
        let faceEstimate = spec?.distanceMeters == nil ? faceDistanceMeters : nil
        distanceMeters = min(8, max(0.3, spec?.distanceMeters ?? faceEstimate ?? 2.5))
        heightMeters = min(2.2, max(0.3, spec?.cameraHeightMeters ?? 1.5))
        tiltDegrees = min(35, max(-35, spec?.pitchDegrees ?? 0))
    }

}

extension LiveCoach {
    func guideJoints(for pose: PoseSkeleton) -> [PoseJoint: CGPoint] {
        guard let targetBox, let box = FrameMapping.boundingBox(of: spec.silhouette) ?? spec.subjectBox,
              box.width > 0, box.height > 0 else { return [:] }

        // Undo the matcher's uniform normalization using the measured torso in photo coordinates.
        var anchor: (CGPoint, CGPoint)?
        var longest: CGFloat = 0
        var scale: CGFloat = 0
        for (key, origin) in spec.torsoJoints {
            guard let a = pose[key] else { continue }
            for (other, point) in spec.torsoJoints {
                guard let b = pose[other] else { continue }
                let span = hypot(b.x - a.x, b.y - a.y)
                if span > longest {
                    longest = span
                    scale = hypot((point.x - origin.x) * spec.imageAspect, point.y - origin.y) / span
                    anchor = (a, origin)
                }
            }
        }
        guard let (a, origin) = anchor, scale > 0 else { return [:] }
        return pose.points.mapValues {
            let x = origin.x + ($0.x - a.x) * scale / spec.imageAspect
            let y = origin.y + ($0.y - a.y) * scale
            return CGPoint(x: targetBox.minX + (x - box.minX) / box.width * targetBox.width,
                           y: targetBox.minY + (y - box.minY) / box.height * targetBox.height)
        }
    }
}

struct PoseFigure: View {
    let target: [PoseJoint: CGPoint]
    let live: [PoseJoint: CGPoint]
    let aspect: CGFloat
    let correction: PoseJoint?
    let framing: CoachInstruction.Kind

    private static let limbs: [[PoseJoint]] = [
        [.leftShoulder, .leftElbow, .leftWrist], [.rightShoulder, .rightElbow, .rightWrist],
        [.leftHip, .leftKnee, .leftAnkle], [.rightHip, .rightKnee, .rightAnkle]
    ]

    var body: some View {
        Canvas { context, size in
            func project(_ point: CGPoint) -> CGPoint {
                FrameMapping.viewPoint(point, frameAspect: aspect, viewSize: size)
            }
            let points = target.mapValues(project)
            guard let left = points[.leftShoulder], let right = points[.rightShoulder] else { return }
            let top = CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)
            let hips = [points[.leftHip], points[.rightHip]].compactMap { $0 }
            let base = hips.isEmpty ? nil : CGPoint(x: hips.map(\.x).reduce(0,+) / CGFloat(hips.count),
                                                    y: hips.map(\.y).reduce(0,+) / CGFloat(hips.count))
            let span = hypot(left.x - right.x, left.y - right.y)
            let length = base.map { hypot(top.x - $0.x, top.y - $0.y) } ?? span * 1.5
            let width = min(size.width * 0.48, max(span, length * 0.56, 26))
            let focus = Self.limbs.first { limb in correction.map(limb.contains) ?? false }
            let color: Color = focus == nil ? .poserBlue : .white

            func tube(_ path: [CGPoint], _ radius: CGFloat, _ tint: Color, in layer: inout GraphicsContext) {
                guard let first = path.first, path.count > 1 else { return }
                var line = Path()
                line.move(to: first)
                for p in path.dropFirst() { line.addLine(to: p) }
                layer.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: radius * 2, lineCap: .round, lineJoin: .round))
            }
            var body = context
            body.opacity = focus == nil ? 0.48 : 0.24
            body.drawLayer { layer in
                tube([left, right], width * 0.18, color, in: &layer)
                if let base {
                    let angle = atan2(base.y - top.y, base.x - top.x)
                    func edge(_ p: CGPoint, _ offset: CGFloat) -> CGPoint {
                        CGPoint(x: p.x - sin(angle) * width * offset, y: p.y + cos(angle) * width * offset)
                    }
                    let corners = [edge(top, -0.43), edge(top, 0.43), edge(base, 0.31), edge(base, -0.31)]
                    var trunk = Path()
                    trunk.addLines(corners)
                    trunk.closeSubpath()
                    layer.fill(trunk, with: .color(color))
                    layer.stroke(trunk, with: .color(color), style: StrokeStyle(lineWidth: width * 0.27, lineJoin: .round))
                }
                for (index, limb) in Self.limbs.enumerated() {
                    tube(limb.compactMap { points[$0] }, width * (index < 2 ? 0.17 : 0.21), color, in: &layer)
                }
                if let head = points[.nose] {
                    tube([top, head], width * 0.16, color, in: &layer)
                    let radius = width * 0.37
                    layer.fill(Path(ellipseIn: CGRect(x: head.x - radius, y: head.y - radius,
                                                      width: radius * 2, height: radius * 2)), with: .color(color))
                }
            }
            if framing == .panLeft || framing == .panRight {
                let direction: CGFloat = framing == .panLeft ? -1 : 1
                let tracked = [live[.leftHip], live[.rightHip], live[.leftShoulder], live[.rightShoulder]]
                    .compactMap { $0 }.map(project)
                let center = tracked.isEmpty ? top.x : tracked.map(\.x).reduce(0, +) / CGFloat(tracked.count)
                let x = min(max(center, 50), size.width - 50)
                let y = base?.y ?? top.y + length
                let start = CGPoint(x: x - direction * 22, y: y)
                let end = CGPoint(x: x + direction * 22, y: y)
                context.addFilter(.shadow(color: .black.opacity(0.5), radius: 3, y: 2))
                tube([start, end], 3, .white, in: &context)
                tube([CGPoint(x: end.x - direction * 13, y: y - 12), end,
                      CGPoint(x: end.x - direction * 13, y: y + 12)], 3, .white, in: &context)
            }
            guard let focus else { return }
            let arm = focus[0] == .leftShoulder || focus[0] == .rightShoulder
            tube(focus.compactMap { points[$0] }, width * (arm ? 0.17 : 0.21),
                 Color(red: 31/255, green: 182/255, blue: 1), in: &context)
            for joint in focus.reversed().prefix(2) {
                guard let raw = live[joint], let end = points[joint] else { continue }
                let start = project(raw)
                let distance = hypot(end.x - start.x, end.y - start.y)
                guard distance > 14 else { continue }
                let angle = atan2(end.y - start.y, end.x - start.x)
                func wing(_ offset: CGFloat) -> CGPoint {
                    let reach = min(16, distance * 0.45)
                    return CGPoint(x: end.x - reach * cos(angle + offset), y: end.y - reach * sin(angle + offset))
                }
                context.addFilter(.shadow(color: .black.opacity(0.5), radius: 3, y: 2))
                tube([start, end], 3, .white, in: &context)
                tube([wing(-0.7), end, wing(0.7)], 3, .white, in: &context)
                break
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
