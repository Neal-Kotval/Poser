import CoreGraphics
import Foundation
import FoundationModels

/// Tips built only from Vision measurements. Runs offline and never sends a photo anywhere.
enum LocalShotCoach {
    /// Nil when nothing could be measured; empty when everything measured already matches.
    /// Pass `guide` for a shot taken with the live outline, so tips aim at where it was drawn.
    static func tips(reference: PhotoAnalysis, shot: PhotoAnalysis, guide: PoseGuidePlacement? = nil) -> [String]? {
        let match = PoseMatcher.compare(reference: reference.poseSkeleton, live: shot.poseSkeleton,
                                        referenceOutline: reference.shotSpec.silhouette,
                                        liveOutline: shot.shotSpec.silhouette)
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

/// Apple's on-device language model. It only rewords measured tips; it never sees the photos.
enum AppleShotCoach {
    static func reword(_ tips: [String]) async throws -> String {
        if case .unavailable(let reason) = SystemLanguageModel.default.availability {
            throw CoachUnavailable(message(for: reason))
        }
        let session = LanguageModelSession(instructions: """
            You are a friendly photography coach. Reword the measured tips as one or two short sentences.
            Keep every number and direction exactly as given. Never add advice that is not in the tips.
            """)
        return try await session.respond(to: tips.joined(separator: "\n")).content
    }

    private static func message(for reason: SystemLanguageModel.Availability.UnavailableReason) -> String {
        switch reason {
        case .deviceNotEligible: "This device can't run Apple's on-device model."
        case .appleIntelligenceNotEnabled: "Turn on Apple Intelligence in Settings to use this coach."
        case .modelNotReady: "Apple's model is still downloading. Try again later."
        @unknown default: "Apple's on-device model is unavailable."
        }
    }
}

struct CoachUnavailable: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
