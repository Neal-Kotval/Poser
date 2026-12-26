import SwiftUI

struct ReferenceStartingSetup {
    var distanceMeters: Double
    var heightMeters: Double
    var tiltDegrees: Double
    let distanceFromFace: Bool

    init(spec: ShotSpec? = nil, faceDistanceMeters: Double? = nil) {
        let faceEstimate = spec?.distanceMeters == nil ? faceDistanceMeters : nil
        distanceMeters = min(8, max(0.3, spec?.distanceMeters ?? faceEstimate ?? 2.5))
        heightMeters = min(2.2, max(0.3, spec?.cameraHeightMeters ?? 1.5))
        tiltDegrees = min(35, max(-35, spec?.pitchDegrees ?? 0))
        distanceFromFace = faceEstimate != nil
    }

    mutating func apply(_ plan: GeminiReferencePlan, preserving spec: ShotSpec) {
        guard plan.hasPerson else { return }
        if spec.distanceMeters == nil && !distanceFromFace {
            switch plan.distance {
            case .close: distanceMeters = 1.2
            case .medium: distanceMeters = 2.5
            case .far: distanceMeters = 4
            case .unknown: break
            }
        }
        if spec.cameraHeightMeters == nil {
            switch plan.cameraLevel {
            case .ground: heightMeters = 0.35
            case .knee: heightMeters = 0.6
            case .hip: heightMeters = 1
            case .chest: heightMeters = 1.3
            case .eye: heightMeters = plan.poseStyle == .seated ? 1.2 : 1.6
            case .overhead: heightMeters = 2
            case .unknown: break
            }
        }
        if spec.pitchDegrees == nil {
            switch plan.tilt {
            case .up: tiltDegrees = 10
            case .level: tiltDegrees = 0
            case .down: tiltDegrees = -10
            case .unknown: break
            }
        }
    }
}

struct BubblePoseFigure: View, Animatable {
    let target: PoseSkeleton
    var illustrativeFallback: PoseSkeleton? = nil
    var completesMissingJoints = true
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let neutral = PoseSkeleton.example(for: ShotRecipe.presets[1])
            let completeTarget = completesMissingJoints
                ? target.displayingMissingJoints(fallback: illustrativeFallback) : target
            func point(_ joint: PoseJoint) -> CGPoint? {
                guard let end = completeTarget[joint] else { return nil }
                let rest = neutral[joint] ?? end
                let start = CGPoint(x: end.x + (rest.x - end.x) * 0.22,
                                    y: end.y + (rest.y - end.y) * 0.22)
                let x = start.x + (end.x - start.x) * progress
                let y = start.y + (end.y - start.y) * progress
                let drawingY = (0.95 + (y - 0.95) * 0.9) * size.height
                // Keep the entire round foot inside the canvas at every figure size.
                let footInset = max(4, size.width * 0.115) * 0.5 + 1
                let isAnkle = joint == .leftAnkle || joint == .rightAnkle
                return CGPoint(x: (0.5 + (x - 0.5) * 1.3) * size.width,
                               y: isAnkle ? min(drawingY, size.height - footInset) : drawingY)
            }
            let white = GraphicsContext.Shading.color(.white)
            func limb(_ start: PoseJoint, _ bend: PoseJoint, _ end: PoseJoint, width: CGFloat) {
                guard let a = point(start), let b = point(bend), let c = point(end) else { return }
                var path = Path()
                path.move(to: a)
                path.addLine(to: b)
                path.addLine(to: c)
                let observed = target[start] != nil && target[bend] != nil && target[end] != nil
                context.stroke(path, with: .color(.white.opacity(observed ? 1 : 0.35)),
                               style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }

            // Keep limbs distinct when a detected pose turns or folds across the body.
            let armThickness = max(4, size.width * 0.085)
            let legThickness = max(4, size.width * 0.10)
            limb(.leftHip, .leftKnee, .leftAnkle, width: legThickness)
            limb(.rightHip, .rightKnee, .rightAnkle, width: legThickness)
            limb(.leftShoulder, .leftElbow, .leftWrist, width: armThickness)
            limb(.rightShoulder, .rightElbow, .rightWrist, width: armThickness)
            if let ls = point(.leftShoulder), let rs = point(.rightShoulder),
               let lh = point(.leftHip), let rh = point(.rightHip) {
                // Follow the body's lean, but bound the chest and waist widths so
                // skewed or crossed joints cannot stretch the silhouette.
                let shoulders = CGPoint(x: (ls.x + rs.x) / 2, y: (ls.y + rs.y) / 2)
                let hips = CGPoint(x: (lh.x + rh.x) / 2, y: (lh.y + rh.y) / 2)
                let axis = CGVector(dx: hips.x - shoulders.x, dy: hips.y - shoulders.y)
                let axisLength = max(1, hypot(axis.dx, axis.dy))
                let side = CGVector(dx: -axis.dy / axisLength, dy: axis.dx / axisLength)
                func offset(_ point: CGPoint, by width: CGFloat) -> CGPoint {
                    CGPoint(x: point.x + side.dx * width, y: point.y + side.dy * width)
                }
                let chestHalfWidth = size.width * 0.17
                let waistHalfWidth = size.width * 0.12
                var torso = Path()
                torso.move(to: offset(shoulders, by: chestHalfWidth))
                torso.addLine(to: offset(shoulders, by: -chestHalfWidth))
                torso.addLine(to: offset(hips, by: -waistHalfWidth))
                torso.addLine(to: offset(hips, by: waistHalfWidth))
                torso.closeSubpath()
                let observedTorso = [.leftShoulder, .rightShoulder, .leftHip, .rightHip]
                    .allSatisfy { target[$0] != nil }
                context.drawLayer { body in
                    body.opacity = observedTorso ? 1 : 0.35
                    body.fill(torso, with: white)
                    body.stroke(torso, with: white,
                                style: StrokeStyle(lineWidth: max(3, size.width * 0.035),
                                                   lineCap: .round, lineJoin: .round))
                }
            }

            if let head = point(.nose) {
                let radius = max(6, size.width * 0.135)
                let center = head
                context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                    width: radius * 2, height: radius * 2)),
                             with: target[.nose] == nil ? .color(.white.opacity(0.35)) : white)
            }
        }
    }
}
