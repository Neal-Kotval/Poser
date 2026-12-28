import SwiftUI

extension Animation {
    static let poserSlap = Animation.spring(duration: 0.38, bounce: 0.24)
    static let poserFly = Animation.spring(duration: 0.52, bounce: 0.12)
    static let poserRise = Animation.spring(duration: 0.42, bounce: 0)
    static let poserPress = Animation.spring(duration: 0.22, bounce: 0.2)
    static let poserFade = Animation.easeOut(duration: 0.2)
}

extension View {
    func rises(_ shown: Bool, by distance: CGFloat = 16) -> some View {
        opacity(shown ? 1 : 0).offset(y: shown ? 0 : distance)
    }
}

/// Every button gives a little under the finger.
struct PoserPressStyle: ButtonStyle {
    var depth: CGFloat = 0.96
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? depth : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.poserPress, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PoserPressStyle {
    static var poser: PoserPressStyle { PoserPressStyle() }
    static func poser(depth: CGFloat) -> PoserPressStyle { PoserPressStyle(depth: depth) }
}

/// Plays the frames made by docs/graphics/pigeon.swift. Its layout size matches the still sticker it replaces.
struct PigeonView: View {
    enum Clip: String {
        case land, idle, snap, look, peck, wave, nap, wake

        fileprivate var still: String {
            switch self {
            case .land, .idle, .snap: "tourist"
            case .look: "back"
            case .peck: "peck"
            case .wave: "pose"
            case .nap, .wake: "nap"
            }
        }

        /// How tall the bird is at the start, against its standing height. Clips are measured by their first frame.
        fileprivate var crouch: CGFloat {
            switch self {
            case .nap, .wake: 0.805
            case .peck: 0.758
            default: 1
            }
        }
    }

    fileprivate struct Reel: Decodable {
        let box: [CGFloat]
        let frames: [Int]
        let moves: [[CGFloat]]?
    }

    private struct Shown {
        var image: UIImage
        var box: [CGFloat]
        var move: [CGFloat]
        var size: CGFloat
        var width: CGFloat
    }

    let clips: [Clip]
    let height: CGFloat
    var repeats = true
    var leaves = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var shown: Shown?
    @State private var played = 0

    private static let rate = 60.0
    private static let reels: [String: Reel] = {
        guard let url = Bundle.main.url(forResource: "pigeon", withExtension: "json", subdirectory: "Pigeon"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: Reel].self, from: data)) ?? [:]
    }()

    init(_ clips: Clip..., height: CGFloat, repeats: Bool = true, leaves: Bool = false) {
        self.clips = clips
        self.height = height
        self.repeats = repeats
        self.leaves = leaves
    }

    var body: some View {
        let aspect = Self.reels[clips[0].rawValue]?.box[4] ?? 0.75
        Color.clear
            .frame(width: height * aspect, height: height)
            .overlay(alignment: .topLeading) {
                if let shown, !reduceMotion {
                    Image(uiImage: shown.image).resizable()
                        .frame(width: shown.box[2] * shown.size * height, height: shown.box[3] * shown.size * height)
                        .offset(x: ((shown.box[0] + shown.move[0]) * shown.size + (aspect - shown.width * shown.size) / 2) * height,
                                y: ((shown.box[1] + shown.move[1] - 1) * shown.size + 1) * height)
                } else if reduceMotion || leaves || clips[0] != .land {
                    Image(clips[0].still).resizable().frame(width: height * aspect, height: height)
                }
            }
            .stickerShadow()
            .accessibilityHidden(true)
            .task(id: scenePhase == .active && !reduceMotion) {
                guard scenePhase == .active, !reduceMotion else { return }
                await play()
            }
    }

    private func play() async {
        while !Task.isCancelled {
            guard played < clips.count || repeats else { return }
            guard let clip = clips.indices.contains(played) ? clips[played] : clips.last,
                  let reel = Self.reels[clip.rawValue], !reel.frames.isEmpty else { return }
            await play(clip, reel)
            guard !Task.isCancelled else { return }
            played += 1
        }
    }

    private func play(_ clip: Clip, _ reel: Reel) async {
        // The bird has touched down by frame 44, so leaving plays only the flight, backwards.
        let order = leaves ? Array((0..<min(44, reel.frames.count)).reversed()) : Array(reel.frames.indices)
        let clock = ContinuousClock()
        let start = clock.now
        var last = -1
        while !Task.isCancelled {
            let tick = Int(start.duration(to: clock.now) / .seconds(1) * Self.rate)
            guard tick < order.count else { return }
            let index = order[tick]
            if reel.frames[index] != last || reel.moves != nil,
               let image = await Self.load(clip, reel.frames[index]), !Task.isCancelled {
                last = reel.frames[index]
                shown = Shown(image: image, box: reel.box, move: reel.moves?[index] ?? [0, 0],
                              size: clip.crouch / clips[0].crouch, width: reel.box[4])
            }
            try? await clock.sleep(until: start + .seconds(Double(tick + 1) / Self.rate))
        }
    }

    @concurrent private static func load(_ clip: Clip, _ frame: Int) async -> UIImage? {
        guard let url = Bundle.main.url(forResource: "\(frame)", withExtension: "heic", subdirectory: "Pigeon/\(clip.rawValue)") else { return nil }
        return await UIImage(contentsOfFile: url.path)?.byPreparingForDisplay()
    }
}

/// A sticker on its way from one screen to the next.
struct Flight: Identifiable {
    let id: String
    let image: UIImage
    let from: CGRect
    var to: CGRect
    var fades = false
}

struct FlightLayer: View {
    let flights: [Flight]
    let landed: Bool

    var body: some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin
            ForEach(Array(flights.enumerated()), id: \.element.id) { index, flight in
                let rect = landed ? flight.to : flight.from
                Image(uiImage: flight.image).resizable().interpolation(.high).stickerShadow()
                    .frame(width: rect.width, height: rect.height)
                    .opacity(landed && flight.fades ? 0 : 1)
                    .position(x: rect.midX - origin.x, y: rect.midY - origin.y)
                    .animation(.poserFly.delay(Double(index) * 0.02), value: landed)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Where views are on screen. Reading it never redraws anything.
@MainActor final class ScreenFrames {
    private var frames: [String: CGRect] = [:]

    subscript(_ id: String) -> CGRect? {
        get { frames[id].flatMap { $0.isEmpty ? nil : $0 } }
        set { frames[id] = newValue }
    }
}

extension View {
    func tracked(_ id: String, in frames: ScreenFrames) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames[id] = $0 }
    }
}

extension CGSize {
    func fitted(in rect: CGRect) -> CGRect {
        guard width > 0, height > 0 else { return rect }
        let scale = min(rect.width / width, rect.height / height)
        return CGRect(x: rect.midX - width * scale / 2, y: rect.midY - height * scale / 2, width: width * scale, height: height * scale)
    }
}

/// The chosen sticker grows into its photo, then shrinks into the camera's corner.
struct HandoverView: View {
    let pose: PoseChoice
    let onOpen: () -> Void
    let onLeave: () -> Void
    let onReady: () -> Void
    let onClose: () -> Void

    private enum Phase { case start, open, corner, closed }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .start
    @State private var area: CGSize = .zero
    @State private var ready = 0

    private var sticker: Sticker? { ReferenceCatalog.asset(id: pose.id)?.sticker }
    private var moves: Bool { !reduceMotion && sticker != nil }

    var body: some View {
        GeometryReader { screen in
            let insets = screen.safeAreaInsets
            let height = screen.size.height + insets.top + insets.bottom
            let away = phase != .open
            ZStack(alignment: .topLeading) {
                sheet(insets)
                    .frame(width: screen.size.width, height: height)
                    .background(Color.poserPage)
                    .clipShape(.rect(cornerRadius: away ? 48 : 0))
                    .offset(y: away && !reduceMotion ? height : 0)
                    .opacity(away && reduceMotion ? 0 : 1)
                    .animation(reduceMotion ? .poserFade : .poserRise, value: phase)
                    .allowsHitTesting(!away)
                if moves, area != .zero {
                    person(corner: CGRect(x: screen.size.width - 16 - 84, y: insets.top + 9, width: 84, height: 126), travel: height)
                }
            }
            .frame(width: screen.size.width, height: height, alignment: .topLeading)
            .ignoresSafeArea()
        }
        .sensoryFeedback(.impact(weight: .light), trigger: ready)
        .task(id: area == .zero) {
            guard area != .zero, phase == .start else { return }
            // The person is only placed once the photo has been measured. Let that draw offscreen so both rise together.
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            phase = .open
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled, phase == .open { onOpen() }
        }
    }

    private func sheet(_ insets: EdgeInsets) -> some View {
        VStack(spacing: 24) {
            Color.clear
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    if area == .zero { area = size }
                }
                .overlay {
                    Image(uiImage: pose.image).resizable().interpolation(.high).scaledToFill()
                        .accessibilityHidden(true)
                }
                .clipShape(.rect(bottomLeadingRadius: 32, bottomTrailingRadius: 32))
            Text("Hand your phone to\nwhoever is shooting")
                .font(.poser(22, .semibold))
                .tracking(-0.4)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .accessibilityAddTraits(.isHeader)
            Button(action: leave) {
                Text("Ready")
                    .font(.poser(17, .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(Color.poserBlue, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.poser)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 4 + insets.bottom)
        }
        .overlay(alignment: .topLeading) {
            Button(action: close) {
                Icon(name: "close")
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(.black.opacity(0.5), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.poser)
            .accessibilityLabel("Close")
            .padding(.leading, 16)
            .padding(.top, insets.top + 9)
        }
    }

    /// Arrives stuck to the photo, then peels off to the camera's corner.
    @ViewBuilder private func person(corner: CGRect, travel: CGFloat) -> some View {
        if let sticker {
            let fill = max(area.width / sticker.source.width, area.height / sticker.source.height)
            let spot = CGRect(x: area.width / 2 + (sticker.frame.minX - sticker.source.width / 2) * fill,
                              y: area.height / 2 + (sticker.frame.minY - sticker.source.height / 2) * fill,
                              width: sticker.frame.width * fill, height: sticker.frame.height * fill)
            let at = switch phase {
            case .open: spot
            case .corner: sticker.image.size.fitted(in: corner)
            case .start, .closed: spot.offsetBy(dx: 0, dy: travel)
            }
            Image(uiImage: sticker.image).resizable().interpolation(.high).stickerShadow()
                .frame(width: spot.width, height: spot.height)
                .scaleEffect(at.width / max(spot.width, 1))
                .rotationEffect(.degrees(phase == .corner ? 4 : 0))
                .position(x: at.midX, y: at.midY)
                .animation(phase == .corner ? .poserFly : .poserRise, value: phase)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func leave() {
        guard phase == .open else { return }
        ready += 1
        onLeave()
        Task {
            // One beat for the camera to be in place behind the photo.
            try? await Task.sleep(for: .milliseconds(30))
            phase = .corner
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 200 : 540))
            if moves { onReady() } else { withAnimation(.poserFade) { onReady() } }
        }
    }

    private func close() {
        guard phase == .open else { return }
        phase = .closed
        Task {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 200 : 420))
            onClose()
        }
    }
}

/// The shot just taken, dropping from the viewfinder onto the pile.
struct ShotDrop: View {
    let photo: UIImage
    let from: CGRect
    let to: CGRect
    let onLand: () -> Void
    @State private var landed = false

    var body: some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin
            let rect = landed ? to : from
            Image(uiImage: photo).resizable().scaledToFill()
                .frame(width: rect.width, height: rect.height)
                .clipShape(.rect(cornerRadius: landed ? 7 : 32))
                .overlay { RoundedRectangle(cornerRadius: landed ? 7 : 32).strokeBorder(.white, lineWidth: landed ? 4 : 0) }
                .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                .rotationEffect(.degrees(landed ? -1 : 0))
                .position(x: rect.midX - origin.x, y: rect.midY - origin.y)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { withAnimation(.poserFly) { landed = true } }
        .task {
            try? await Task.sleep(for: .milliseconds(480))
            onLand()
        }
    }
}

/// Naps until tapped, then hops awake and looks around.
struct SleepyPigeon: View {
    let height: CGFloat
    @State private var awake = false

    var body: some View {
        Group {
            if awake { PigeonView(.wake, .look, height: height) } else { PigeonView(.nap, height: height) }
        }
        .contentShape(Rectangle())
        .onTapGesture { awake = true }
        .sensoryFeedback(.impact(weight: .light), trigger: awake)
    }
}
