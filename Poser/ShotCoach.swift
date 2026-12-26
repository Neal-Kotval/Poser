import FoundationModels
import SwiftUI

/// Tips built only from Vision measurements. Runs offline and never sends a photo anywhere.
enum LocalShotCoach {
    /// Nil when nothing could be measured; empty when everything measured already matches.
    static func tips(reference: PhotoAnalysis, shot: PhotoAnalysis) -> [String]? {
        let match = PoseMatcher.compare(reference: reference.poseSkeleton, live: shot.poseSkeleton,
                                        referenceOutline: reference.shotSpec.silhouette,
                                        liveOutline: shot.shotSpec.silhouette)
        return tips(reference: reference.shotSpec.withSubjectBox(reference.subjectBox),
                    shot: shot.shotSpec.withSubjectBox(shot.subjectBox), match: match)
    }

    static func tips(reference: ShotSpec, shot: ShotSpec, match: PoseMatch?) -> [String]? {
        var tips: [String] = []
        var measured = match != nil
        if let match, match.score < 85 { tips.append("\(match.cue).") }

        let boxes = reference.subjectBox.flatMap { target in
            shot.subjectBox.map {
                (target: FrameMapping.map(target, fromAspect: reference.imageAspect, intoAspect: shot.imageAspect),
                 current: $0)
            }
        }
        if let target = reference.distanceMeters, let current = shot.distanceMeters {
            measured = true
            let change = current - target
            if abs(change) >= max(0.5, target * 0.2) {
                tips.append("Step \(change > 0 ? "closer" : "back") about \(number(abs(change))) m.")
            }
        } else if let boxes, boxes.target.height > 0 {
            measured = true
            let ratio = boxes.current.height / boxes.target.height
            if ratio > 1.2 { tips.append("Step back a little.") }
            if ratio < 0.8 { tips.append("Step a little closer.") }
        }
        if let target = reference.cameraHeightMeters, let current = shot.cameraHeightMeters {
            measured = true
            if abs(target - current) >= 0.2 {
                tips.append("\(target > current ? "Raise" : "Lower") the phone about \(number(abs(target - current))) m.")
            }
        }
        if let target = reference.pitchDegrees, let current = shot.pitchDegrees {
            measured = true
            if abs(target - current) >= 5 {
                tips.append("Tilt the phone \(target > current ? "up" : "down") about \(Int(abs(target - current).rounded()))°.")
            }
        }
        if let target = reference.subjectYawDegrees, let current = shot.subjectYawDegrees {
            measured = true
            let turn = (target - current).remainder(dividingBy: 360)
            if abs(turn) >= 15 {
                tips.append("Turn your body about \(Int((abs(turn) / 5).rounded()) * 5)° to your \(turn > 0 ? "right" : "left").")
            }
        }
        if let boxes {
            measured = true
            let offset = boxes.target.midX - boxes.current.midX
            if abs(offset) > 0.08 {
                tips.append("Reframe so the subject sits further \(offset > 0 ? "right" : "left") in the photo.")
            }
        }
        return measured ? Array(tips.prefix(3)) : nil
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

#if DEBUG
/// Test builds only: the same two photos through every coach, with timing and a running vote count.
struct CoachComparisonView: View {
    let reference: UIImage
    let shot: UIImage

    private enum Coach: String, CaseIterable, Identifiable {
        case gemini = "Gemini", local = "Poser rules", apple = "Apple on-device"
        var id: Self { self }
        var note: String { self == .gemini ? "cloud · sends both photos" : "offline" }
    }
    private struct Outcome { let text: String; let seconds: Double; let failed: Bool }

    @State private var outcomes: [Coach: Outcome] = [:]
    @State private var voted: Set<Coach> = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: PoserSpace.medium) {
                    HStack(spacing: PoserSpace.small) {
                        photo(reference, label: "Reference photo")
                        photo(shot, label: "My shot")
                    }
                    ForEach(Coach.allCases) { card($0) }
                }
                .padding(PoserSpace.regular)
            }
            .background(Palette.background)
            .navigationTitle("Compare coaches")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .task { await run() }
    }

    private func photo(_ image: UIImage, label: String) -> some View {
        Image(uiImage: image).resizable().scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: 220)
            .accessibilityLabel(label)
    }

    private func card(_ coach: Coach) -> some View {
        VStack(alignment: .leading, spacing: PoserSpace.small) {
            HStack {
                Text(coach.rawValue).font(PoserType.action)
                Spacer()
                Text(outcomes[coach].map { "\($0.seconds.formatted(.number.precision(.fractionLength(1)))) s · \(coach.note)" } ?? coach.note)
                    .font(PoserType.caption).foregroundStyle(Palette.secondaryText)
            }
            if let outcome = outcomes[coach] {
                Text(outcome.text).font(PoserType.supporting)
                    .foregroundStyle(outcome.failed ? Palette.secondaryText : Palette.primaryText)
                if !outcome.failed {
                    HStack {
                        voteButton(coach, up: true)
                        voteButton(coach, up: false)
                    }
                    .disabled(voted.contains(coach))
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PoserSpace.regular)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: PoserRadius.surface))
    }

    private func voteButton(_ coach: Coach, up: Bool) -> some View {
        let key = "poser.coachVotes.\(coach.rawValue).\(up ? "up" : "down")"
        let count = UserDefaults.standard.integer(forKey: key)
        return Button {
            UserDefaults.standard.set(count + 1, forKey: key)
            voted.insert(coach)
        } label: {
            Label("\(count)", systemImage: up ? "hand.thumbsup" : "hand.thumbsdown")
                .frame(minWidth: 56, minHeight: 44)
        }
        .accessibilityLabel("\(up ? "Good" : "Bad") tips from \(coach.rawValue), \(count) votes")
    }

    private func run() async {
        guard outcomes.isEmpty else { return }
        let start = Date()
        async let gemini: Void = record(.gemini, since: start) {
            try await GeminiImageCoach.compare(reference: reference, shot: shot, measuredScore: nil, measuredCue: nil)
        }
        var tips: [String]?
        await record(.local, since: start) {
            let target = try await AnalysisService.analyze(reference)
            let current = try await AnalysisService.analyze(shot)
            guard let result = LocalShotCoach.tips(reference: target, shot: current) else {
                throw CoachUnavailable("Couldn't measure enough in these photos to give tips.")
            }
            tips = result
            return result.isEmpty ? "Nothing to fix in what I could measure." : result.joined(separator: "\n")
        }
        await record(.apple, since: start) {
            // With nothing to reword, the model invents advice.
            guard let tips, !tips.isEmpty else { throw CoachUnavailable("No measured tips to reword.") }
            return try await AppleShotCoach.reword(tips)
        }
        await gemini
    }

    private func record(_ coach: Coach, since start: Date, _ work: () async throws -> String) async {
        do {
            let text = try await work()
            outcomes[coach] = Outcome(text: text, seconds: Date().timeIntervalSince(start), failed: false)
        } catch {
            outcomes[coach] = Outcome(text: (error as? LocalizedError)?.errorDescription ?? "\(error)", seconds: Date().timeIntervalSince(start), failed: true)
        }
    }
}
#endif
