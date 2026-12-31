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

/// The people to copy, drawn together so one of them can stand in front of the other.
struct PoseFigure: View {
    /// From left to right. Nil for someone who already matches.
    let targets: [Body3D?]
    let live: [PoseJoint: CGPoint]
    let aspect: CGFloat
    let corrections: [PoseJoint]
    let framing: CoachInstruction.Kind
    /// Who the corrections and framing are for.
    var side = 0
    @Environment(\.displayScale) private var displayScale
    @State private var size = CGSize.zero
    @State private var figure: (image: CGImage, frame: CGRect)?

    private struct Drawing: Equatable {
        let targets: [Body3D?], aspect: CGFloat, size: CGSize, focus: Set<PoseBody.Part>, side: Int
    }

    private var target: Body3D? { targets.indices.contains(side) ? targets[side] : nil }
    private var focus: Set<PoseBody.Part> { target == nil ? [] : Set(corrections.compactMap(PoseBody.part)) }

    var body: some View {
        ZStack {
            if let figure {
                Image(decorative: figure.image, scale: displayScale)
                    .resizable()
                    .frame(width: figure.frame.width, height: figure.frame.height)
                    .position(x: figure.frame.midX, y: figure.frame.midY)
                    .id(ObjectIdentifier(figure.image))
                    .transition(.opacity)
            }
            arrows
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { size = $0 }
        .task(id: Drawing(targets: targets, aspect: aspect, size: size, focus: focus, side: side)) { await draw() }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw() async {
        guard size.width > 0, size.height > 0 else { return }
        let shown = targets.indices.filter { targets[$0] != nil }, people = shown.compactMap { targets[$0]?.moved(by: project) }
        let focus = focus, fixing = shown.firstIndex(of: side) ?? 0, pink = Set(shown.indices.filter { shown[$0] == 1 }), size = size, scale = displayScale
        let drawn = await Task.detached(priority: .userInitiated) {
            PoseBodyRenderer.shared?.render(people, focus: focus, of: fixing, pink: pink, in: size, scale: scale)
        }.value
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.16)) { figure = drawn }
    }

    private func project(_ point: CGPoint) -> CGPoint {
        FrameMapping.viewPoint(point, frameAspect: aspect, viewSize: size)
    }

    private var arrows: some View {
        Canvas { context, size in
            func middle(_ joints: [PoseJoint], of points: [PoseJoint: CGPoint]) -> CGPoint? {
                let found = joints.compactMap { points[$0] }.map(project)
                guard !found.isEmpty else { return nil }
                return CGPoint(x: found.map(\.x).reduce(0, +) / CGFloat(found.count),
                               y: found.map(\.y).reduce(0, +) / CGFloat(found.count))
            }
            func line(_ path: [CGPoint]) {
                var line = Path()
                line.addLines(path)
                context.stroke(line, with: .color(.white), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
            guard let target else { return }
            context.addFilter(.shadow(color: .black.opacity(0.5), radius: 3, y: 2))
            let shoulders: [PoseJoint] = [.leftShoulder, .rightShoulder], hips: [PoseJoint] = [.leftHip, .rightHip]

            if framing == .panLeft || framing == .panRight, let top = middle(shoulders, of: target.points) {
                let direction: CGFloat = framing == .panLeft ? -1 : 1
                let x = min(max((middle(shoulders + hips, of: live) ?? top).x, 50), size.width - 50)
                let y = middle(hips, of: target.points)?.y ?? top.y + 60
                let end = CGPoint(x: x + direction * 22, y: y)
                line([CGPoint(x: x - direction * 22, y: y), end])
                line([CGPoint(x: end.x - direction * 13, y: y - 12), end, CGPoint(x: end.x - direction * 13, y: y + 12)])
            }
            for part in focus {
                let moves = part.joints.reversed().prefix(2).lazy.compactMap { joint in live[joint].flatMap { from in target.points[joint].map { (project(from), project($0)) } } }
                guard let (start, end) = moves.first(where: { hypot($1.x - $0.x, $1.y - $0.y) > 14 }) else { continue }
                let distance = hypot(end.x - start.x, end.y - start.y)
                let angle = atan2(end.y - start.y, end.x - start.x)
                func wing(_ offset: CGFloat) -> CGPoint {
                    let reach = min(16, distance * 0.45)
                    return CGPoint(x: end.x - reach * cos(angle + offset), y: end.y - reach * sin(angle + offset))
                }
                line([start, end])
                line([wing(-0.7), end, wing(0.7)])
            }
        }
    }
}
