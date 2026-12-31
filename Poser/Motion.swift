import Combine
import SwiftUI

extension Animation {
    static let poserSlap = Animation.spring(duration: 0.38, bounce: 0.24)
    static let poserFly = Animation.spring(duration: 0.52, bounce: 0.12)
    static let poserHop = Animation.spring(duration: 0.7, bounce: 0.28)
    static let poserRise = Animation.spring(duration: 0.42, bounce: 0)
    static let poserPress = Animation.spring(duration: 0.22, bounce: 0.2)
    static let poserFade = Animation.easeOut(duration: 0.2)
}

extension View {
    func rises(_ shown: Bool, by distance: CGFloat = 16) -> some View {
        opacity(shown ? 1 : 0).offset(y: shown ? 0 : distance)
    }
}

/// Leaves small from one spot and arcs up into place. Height and sideways travel ease differently, which makes the arc.
struct JumpFrom: Transition {
    let start: CGSize

    func body(content: Content, phase: TransitionPhase) -> some View {
        let there = phase.isIdentity
        content
            .scaleEffect(there ? 1 : 0.24, anchor: .bottom)
            .rotationEffect(.degrees(there ? 0 : start.width > 0 ? 14 : -14), anchor: .bottom)
            .animation(.spring(duration: 0.6, bounce: 0.18), value: there)
            .offset(y: there ? 0 : start.height)
            .animation(.spring(duration: 0.62, bounce: 0.42), value: there)
            .offset(x: there ? 0 : start.width)
            .animation(.easeInOut(duration: 0.55), value: there)
            .opacity(there ? 1 : 0)
            .animation(there ? .easeOut(duration: 0.12) : .easeIn(duration: 0.15).delay(0.35), value: there)
    }
}

/// Comes over from somewhere else on the page at the size it had there. Sideways is steady and the drop springs, which makes the arc.
struct FliesIn: ViewModifier {
    @State private var start: CGSize
    @State private var there = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(from start: CGSize) { _start = State(initialValue: start) }

    func body(content: Content) -> some View {
        let there = there || reduceMotion || start == .zero
        content
            .scaleEffect(there ? 1 : 3)
            .offset(y: there ? 0 : start.height)
            .animation(.spring(duration: 0.5, bounce: 0.2), value: there)
            .offset(x: there ? 0 : start.width)
            .animation(.easeOut(duration: 0.36), value: there)
            .onAppear { self.there = true }
    }
}

/// Pops up a moment after what it sits on.
private struct Arrives: ViewModifier {
    let delay: Double
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown || reduceMotion ? 1 : 0.5, anchor: .bottom)
            .opacity(shown || reduceMotion ? 1 : 0)
            .animation(.poserSlap.delay(delay), value: shown)
            .onAppear { shown = true }
    }
}

/// Tells its content once it is on screen, so what is new on it can come in one after another.
struct Dealt<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    @State private var shown = false

    var body: some View { content(shown).onAppear { shown = true } }
}

private struct Hop<Trigger: Equatable>: ViewModifier {
    let height: CGFloat
    let trigger: Trigger
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat.zero, trigger: trigger) { view, lift in
            view.offset(y: reduceMotion ? 0 : -lift)
        } keyframes: { _ in
            CubicKeyframe(height, duration: 0.2)
            CubicKeyframe(0, duration: 0.2)
            CubicKeyframe(height * 0.25, duration: 0.12)
            CubicKeyframe(0, duration: 0.12)
        }
    }
}

extension View {
    func arrives(after delay: Double) -> some View { modifier(Arrives(delay: delay)) }
    func hops(_ height: CGFloat, when trigger: some Equatable) -> some View { modifier(Hop(height: height, trigger: trigger)) }
}

/// Every button gives a little under the finger.
struct PoserPressStyle: ButtonStyle {
    var depth: CGFloat = 0.96
    var onPress: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? depth : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.poserPress, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in if pressed { onPress() } }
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
        /// Only the two in a duo pose have these. `raise` leads from standing into `cheer`.
        case raise, cheer
        /// For the pages where sharing says no: looking closely, a print with nothing on it, camera put down, too young.
        case check, blank, down, chick
        /// Landing without its own path, for when the view itself is moving.
        case fly

        fileprivate var reel: String { self == .fly ? "land" : rawValue }

        fileprivate var still: String {
            switch self {
            case .land, .idle, .snap, .fly: "tourist"
            case .look: "back"
            case .peck: "peck"
            case .wave, .raise, .cheer: "pose"
            case .nap, .wake: "nap"
            case .check, .blank, .down, .chick: "pigeon-\(rawValue)"
            }
        }

        /// How tall the bird is at the start, against its standing height. Clips are measured by their first frame.
        fileprivate var crouch: CGFloat {
            switch self {
            case .nap, .wake: 0.876
            case .peck: 0.772
            default: 1
            }
        }
    }

    /// The two people in a duo pose, by where they stand. They pose for the photo, so neither has a camera, and they only `land`, `fly`, `peck`, `raise` and `cheer`.
    enum Partner: String { case blue, pink }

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
    /// Changing it starts the clips over.
    var turn = 0
    var partner: Partner?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var shown: Shown?
    @State private var played = 0
    @State private var lastTurn = 0

    private static let rate = 60.0
    private static let reels: [String: Reel] = {
        guard let url = Bundle.main.url(forResource: "pigeon", withExtension: "json", subdirectory: "Pigeon"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: Reel].self, from: data)) ?? [:]
    }()

    init(_ clips: Clip..., height: CGFloat, repeats: Bool = true) {
        self.init(clips, height: height, repeats: repeats)
    }

    init(_ clips: [Clip], height: CGFloat, repeats: Bool = true, turn: Int = 0, partner: Partner? = nil) {
        self.partner = partner
        self.clips = clips
        self.height = height
        self.repeats = repeats
        self.turn = turn
    }

    private func name(_ clip: Clip) -> String { (partner.map { "\($0.rawValue)-" } ?? "") + clip.reel }

    var body: some View {
        let aspect = Self.reels[name(clips[0])]?.box[4] ?? 0.75
        Color.clear
            .frame(width: height * aspect, height: height)
            .overlay(alignment: .topLeading) {
                if let shown, !reduceMotion {
                    Image(uiImage: shown.image).resizable()
                        .frame(width: shown.box[2] * shown.size * height, height: shown.box[3] * shown.size * height)
                        .offset(x: ((shown.box[0] + shown.move[0]) * shown.size + (aspect - shown.width * shown.size) / 2) * height,
                                y: ((shown.box[1] + shown.move[1] - 1) * shown.size + 1) * height)
                } else if reduceMotion || clips[0] != .land && partner == nil {
                    Image(partner.map { "pigeon-\($0.rawValue)-wing" } ?? clips[0].still).resizable().frame(width: height * aspect, height: height)
                }
            }
            .stickerShadow()
            .accessibilityHidden(true)
            .task(id: scenePhase == .active && !reduceMotion ? turn : nil) {
                guard scenePhase == .active, !reduceMotion else { return }
                if lastTurn != turn {
                    lastTurn = turn
                    played = 0
                }
                await play()
            }
    }

    private func play() async {
        while !Task.isCancelled {
            guard played < clips.count || repeats else { return }
            guard let clip = clips.indices.contains(played) ? clips[played] : clips.last,
                  let reel = Self.reels[name(clip)], !reel.frames.isEmpty else { return }
            await play(clip, reel)
            guard !Task.isCancelled else { return }
            played += 1
        }
    }

    private func play(_ clip: Clip, _ reel: Reel) async {
        let moves = clip == .fly ? nil : reel.moves
        let clock = ContinuousClock(), name = name(clip)
        // Decoding can take longer than a tick, so it stays a few frames ahead.
        var ahead: [Int: Task<UIImage?, Never>] = [:]
        defer { ahead.values.forEach { $0.cancel() } }
        func prepare(from tick: Int) {
            let next = Set(reel.frames[tick..<min(tick + 10, reel.frames.count)])
            for frame in ahead.keys where !next.contains(frame) { ahead.removeValue(forKey: frame)?.cancel() }
            for frame in next where ahead[frame] == nil { ahead[frame] = Task { await Self.load(name, frame) } }
        }
        prepare(from: 0)
        _ = await ahead[reel.frames[0]]?.value
        let start = clock.now
        var last = -1
        while !Task.isCancelled {
            let index = Int(start.duration(to: clock.now) / .seconds(1) * Self.rate)
            guard index < reel.frames.count else { return }
            prepare(from: index)
            if reel.frames[index] != last || moves != nil,
               let image = await ahead[reel.frames[index]]?.value, !Task.isCancelled {
                last = reel.frames[index]
                shown = Shown(image: image, box: reel.box, move: moves?[index] ?? [0, 0],
                              size: clip.crouch / clips[0].crouch, width: reel.box[4])
            }
            try? await clock.sleep(until: start + .seconds(Double(index + 1) / Self.rate))
        }
    }

    @concurrent private static func load(_ reel: String, _ frame: Int) async -> UIImage? {
        guard let url = Bundle.main.url(forResource: "\(frame)", withExtension: "heic", subdirectory: "Pigeon/\(reel)") else { return nil }
        return await UIImage(contentsOfFile: url.path)?.byPreparingForDisplay()
    }
}

/// Two pigeons standing in for the two people, blue on the left and pink on the right.
struct PigeonPair: View {
    enum Look: String { case stand = "", peck = "-peck", wave = "-wave" }

    let look: Look
    let height: CGFloat
    /// The pink one flies in once.
    var lands = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .bottom, spacing: height * (look == .peck ? 0.04 : 0.01)) {
            bird(.blue)
            bird(.pink).scaleEffect(x: -1)
        }
        .fixedSize()
        .accessibilityHidden(true)
    }

    /// The films are wider than the bird, so they borrow the still's place.
    @ViewBuilder private func bird(_ partner: PigeonView.Partner) -> some View {
        if look == .peck, !reduceMotion {
            // The still is only as tall as a bird bending down, and films are sized by a standing one.
            still(partner).hidden().overlay(alignment: .bottomLeading) { PigeonView([.peck], height: height * 605 / 463, partner: partner).fixedSize() }
        } else if lands, partner == .pink, !reduceMotion {
            still(partner).hidden().overlay { PigeonView([.land], height: height, repeats: false, partner: partner).fixedSize() }
        } else {
            still(partner)
        }
    }

    private func still(_ partner: PigeonView.Partner) -> some View {
        Image("pigeon-\(partner.rawValue)\(look.rawValue)").resizable().interpolation(.high).scaledToFit().frame(height: height).stickerShadow()
    }
}

/// One pigeon for the whole first run. Pages mark where it should stand and it flies there.
@MainActor @Observable final class Perch {
    private(set) var x: CGFloat = 0
    private(set) var y: CGFloat = 0
    private(set) var height: CGFloat = 0
    private(set) var clips: [PigeonView.Clip] = [.idle]
    private(set) var turn = 0
    private(set) var hops = 0
    var shown = false
    @ObservationIgnored private(set) var page = ""
    @ObservationIgnored private var traveling = false
    @ObservationIgnored private var arrival = Date.distantPast
    @ObservationIgnored private var spots: [String: CGRect] = [:]

    func land(_ clips: PigeonView.Clip...) {
        play(clips)
        shown = true
    }

    /// A page that has not been laid out yet starts the trip once it says where to stand.
    func fly(to page: String, animated: Bool) {
        guard self.page != page || !shown else { return }
        self.page = page
        traveling = animated && shown
        play(traveling ? [.fly, .look, .idle] : [.land, .look, .idle])
        shown = true
        if let spot = spots[page] { move(to: spot, hopping: false) }
    }

    func snap() { play([.snap, .idle]) }

    func leave(animated: Bool) {
        page = ""
        guard animated else { return shown = false }
        play([.fly])
        withAnimation(.easeIn(duration: 0.7)) {
            x += 130
            y = -60
        }
        Task {
            try? await Task.sleep(for: .milliseconds(750))
            shown = false
        }
    }

    fileprivate func stand(_ rect: CGRect, on page: String, hopping: Bool) {
        if self.page.isEmpty, !shown { self.page = page }
        guard rect != spots[page], !rect.isEmpty else { return }
        spots[page] = rect
        if page == self.page { move(to: rect, hopping: hopping) }
    }

    private func move(to rect: CGRect, hopping: Bool) {
        if traveling {
            traveling = false
            arrival = .now + 0.72
            withAnimation(.easeInOut(duration: 0.72)) {
                x = rect.midX
                height = rect.height
            }
            withAnimation(.spring(duration: 0.74, bounce: 0.22)) { y = rect.maxY }
        } else {
            // The spot can scroll while it is still on the way there.
            let inFlight = arrival > .now
            withAnimation(hopping && shown ? .poserHop : inFlight ? .easeOut(duration: 0.3) : nil) {
                x = rect.midX
                y = rect.maxY
                height = rect.height
            }
            if hopping, shown { hops += 1 }
        }
    }

    private func play(_ clips: [PigeonView.Clip]) {
        self.clips = clips
        turn += 1
    }
}

struct RoamingPigeon: View {
    let perch: Perch
    private let size: CGFloat = 152

    var body: some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin
            if perch.shown {
                PigeonView(perch.clips, height: size, turn: perch.turn)
                    .scaleEffect(perch.height / size, anchor: .bottom)
                    .hops(22, when: perch.hops)
                    .position(x: perch.x - origin.x, y: perch.y - origin.y - size / 2)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Holds the pigeon's place on a page.
struct PerchSpot: View {
    let page: String
    let height: CGFloat
    let perch: Perch
    var hopping = false

    var body: some View {
        Color.clear.frame(width: height * 0.75, height: height)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { perch.stand($0, on: page, hopping: hopping) }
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
                StickerArt(image: flight.image, width: flight.to.width).stickerShadow()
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

/// The chosen sticker grows into its photo while the pigeon plays the friend and takes a picture of it. Then it
/// shrinks into the camera's corner and leaves the pose figure standing in its place.
struct HandoverView: View {
    let pose: PoseChoice
    let camera: CameraModel
    let onOpen: () -> Void
    let onLeave: () -> Void
    let onReady: () -> Void
    let onClose: () -> Void

    private enum Phase { case start, open, corner, closed }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var phase: Phase = .start
    @State private var area: CGSize = .zero
    @State private var ready = 0
    @State private var perched = false
    @State private var joined = false
    @State private var flashes = 0
    @State private var flown = false
    @State private var flight: CGFloat = 0

    private var sticker: Sticker? { ReferenceCatalog.asset(id: pose.id)?.sticker }
    private var moves: Bool { !reduceMotion && sticker != nil }
    /// The pigeon stands on the side with more room and looks at the person.
    private var perchesRight: Bool { sticker.map { $0.frame.midX < $0.source.width / 2 } ?? false }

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
                    // The figure gets a beat on the photo before the photo drops away.
                    .animation(reduceMotion ? .poserFade : .poserRise.delay(phase == .corner ? 0.28 : 0), value: phase)
                    .allowsHitTesting(!away)
                if !reduceMotion, area != .zero {
                    LeftBehind(pose: pose, camera: camera, area: area, shown: phase == .corner)
                }
                if moves, area != .zero {
                    person(corner: CGRect(x: screen.size.width - 16 - 84, y: insets.top + 9, width: 84, height: 126), travel: height)
                }
                if perched {
                    if pose.isDuo {
                        pigeon(.blue, onRight: false, travel: height)
                        if joined || reduceMotion { pigeon(.pink, onRight: true, travel: height) }
                    } else {
                        pigeon(onRight: perchesRight, travel: height)
                    }
                }
            }
            .frame(width: screen.size.width, height: height, alignment: .topLeading)
            .ignoresSafeArea()
        }
        .sensoryFeedback(.impact(weight: .light), trigger: ready)
        .sensoryFeedback(.impact(weight: .light), trigger: flashes)
        .task(id: area == .zero) {
            guard area != .zero, phase == .start else { return }
            // The person is only placed once the photo has been measured. Let that draw offscreen so both rise together.
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            phase = .open
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled, phase == .open else { return }
            // Tall text leaves the photo too short to share.
            perched = area.height > 300
            // A beat behind the other one, or they look like a mirror.
            try? await Task.sleep(for: .milliseconds(130))
            joined = true
            // Starting the camera holds everything up for a moment, so it waits until the pigeons stand still.
            try? await Task.sleep(for: .milliseconds(perched && !reduceMotion ? 1170 : 190))
            guard !Task.isCancelled, phase == .open else { return }
            onOpen()
            guard perched, !reduceMotion, !pose.isDuo else { return }
            // The moment its camera goes off: 1.6 seconds of landing, then 0.86 into the snap.
            try? await Task.sleep(for: .milliseconds(1160))
            if !Task.isCancelled, phase == .open { flashes += 1 }
        }
    }

    private func sheet(_ insets: EdgeInsets) -> some View {
        VStack(spacing: 24) {
            Color.clear
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    // The first size can be from before the screen has its real one.
                    if area == .zero || phase == .start || phase == .open { area = size }
                }
                .overlay {
                    Image(uiImage: pose.image).resizable().interpolation(.high).scaledToFill()
                        .accessibilityHidden(true)
                }
                .overlay {
                    Color.white
                        .keyframeAnimator(initialValue: 0.0, trigger: flashes) { $0.opacity($1) } keyframes: { _ in
                            LinearKeyframe(0.42, duration: 0.05)
                            // A cubic one would overshoot to full white.
                            LinearKeyframe(0, duration: 0.6, timingCurve: .easeOut)
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .clipShape(.rect(bottomLeadingRadius: 30, bottomTrailingRadius: 30))
            VStack(spacing: 6) {
                Text(pose.isDuo ? "Take a good look at your poses" : "Take a good look at your pose")
                    .font(.poser(22, .semibold))
                    .tracking(-0.4)
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                Text(textSize.isAccessibilitySize ? "Then hand your phone to whoever is shooting" : "Then hand your phone\nto whoever is shooting")
                    .font(.poser(17))
                    .foregroundStyle(Color.poserSecondary)
                    // Looking comes first.
                    .rises(joined || reduceMotion, by: 10)
                    .animation(.poserRise, value: joined)
            }
            .multilineTextAlignment(.center)
            // Any bigger and there is no photo left to look at.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            FilledAction("Ready", action: leave)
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
            StickerMorph(image: sticker.image, from: spot.width, to: sticker.image.size.fitted(in: corner).width, arrived: phase == .corner)
                .stickerShadow()
                .frame(width: spot.width, height: spot.height)
                .scaleEffect(at.width / max(spot.width, 1))
                .rotationEffect(.degrees(phase == .corner ? 4 : 0))
                .position(x: at.midX, y: at.midY)
                .animation(phase == .corner ? .poserFly : .poserRise, value: phase)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Whoever shoots, or one of the two who pose.
    private func pigeon(_ partner: PigeonView.Partner? = nil, onRight: Bool, travel: CGFloat) -> some View {
        let height = min(area.height * 0.18, 150), side: CGFloat = onRight ? 1 : -1
        let stay: [PigeonView.Clip] = partner == nil ? [.land, .snap, .idle, .idle, .snap, .idle, .idle, .snap, .idle] : [.land, .raise, .cheer]
        // It turns around to fly off the way it came.
        return PigeonView(flown ? [.fly] : stay, height: height, turn: flown ? 1 : 0, partner: partner)
            .scaleEffect(x: onRight != flown ? -1 : 1)
            .offset(x: flight * side * height * 2.2, y: flight * -height * 2.4)
            .opacity(reduceMotion && phase != .open ? 0 : 1)
            .animation(.poserFade, value: phase)
            .padding(.horizontal, 24)
            .frame(width: area.width, height: area.height, alignment: onRight ? .bottomTrailing : .bottomLeading)
            .offset(y: phase == .closed && !reduceMotion ? travel : 0)
            .animation(.poserRise, value: phase == .closed)
            .allowsHitTesting(false)
    }

    private func leave() {
        guard phase == .open else { return }
        ready += 1
        if !reduceMotion {
            flown = true
            withAnimation(.easeIn(duration: 0.5)) { flight = 1 }
        }
        onLeave()
        Task {
            // One beat for the camera to be in place behind the photo.
            try? await Task.sleep(for: .milliseconds(30))
            phase = .corner
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 200 : 820))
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

/// The camera's own pose figure, starting over the person in the photo and settling where the camera draws it.
private struct LeftBehind: View {
    let pose: PoseChoice
    @ObservedObject var camera: CameraModel
    let area: CGSize
    let shown: Bool
    @State private var body3D: Body3D?

    /// Everyone moves together, so the first one says how far.
    private var start: (scale: CGFloat, offset: CGSize) {
        guard let guide = camera.guides.first, let body3D, camera.finderSize.height > 0, pose.image.size.height > 0 else { return (1, .zero) }
        let photo = pose.image.size.width / pose.image.size.height
        let there = guide.moved { FrameMapping.viewPoint($0, frameAspect: camera.aspect, viewSize: camera.finderSize) }
        return there.fit(onto: body3D.moved { FrameMapping.viewPoint($0, frameAspect: photo, viewSize: area) })
    }

    var body: some View {
        let start = start
        ZStack {
            if camera.finderSize != .zero, !camera.guides.isEmpty {
                PoseFigure(targets: camera.guides, live: [:], aspect: camera.aspect, corrections: [], framing: .hold)
                    .frame(width: camera.finderSize.width, height: camera.finderSize.height)
                    .scaleEffect(shown ? 1 : start.scale, anchor: .topLeading)
                    .offset(shown ? .zero : start.offset)
                    .animation(.poserFly.delay(0.28), value: shown)
                    .opacity(shown ? 1 : 0)
                    .animation(.easeOut(duration: 0.16), value: shown)
            }
        }
        .task { body3D = await PoseReadings.read(pose).value?.shotSpec.body }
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
                .clipShape(.rect(cornerRadius: landed ? 7 : 30))
                .overlay { RoundedRectangle(cornerRadius: landed ? 7 : 30).strokeBorder(.white, lineWidth: landed ? 4 : 0) }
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

extension AnyTransition {
    /// The new page rises in while the old one gets out of the way.
    static func page(_ reduceMotion: Bool) -> AnyTransition {
        .asymmetric(insertion: reduceMotion ? .opacity : .offset(y: 28).combined(with: .opacity),
                    removal: .opacity.animation(.easeOut(duration: 0.1)))
    }

    /// A sticker popping up next to a title.
    static func pop(_ reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .scale(scale: 0.5, anchor: .bottom).combined(with: .opacity).animation(.poserSlap),
                                              removal: .opacity.animation(.easeOut(duration: 0.08)))
    }

    /// A mark that says something is picked.
    static func mark(_ reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity)
    }

    /// How the black bars at the bottom come and go.
    static func bar(_ reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }
}

/// Swipe a bar at the bottom down to put it away. It follows the finger, and leaves the way it came from wherever it was let go.
private struct SwipeAway: ViewModifier {
    let dismiss: () -> Void
    @State private var pull: CGFloat = 0
    @GestureState private var touching = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var settle: Animation { reduceMotion ? .poserFade : .poserRise }

    func body(content: Content) -> some View {
        content
            .offset(y: pull)
            .highPriorityGesture(DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .updating($touching) { _, touching, _ in touching = true }
                .onChanged { pull = max(0, $0.translation.height) }
                .onEnded { value in
                    let away = value.translation.height > 24 || value.predictedEndTranslation.height > 70
                    withAnimation(settle) { if away { dismiss() } else { pull = 0 } }
                })
            .onChange(of: touching) { _, touching in
                // A cancelled drag never ends on its own.
                if !touching, pull > 0 { withAnimation(settle) { pull = 0 } }
            }
            .accessibilityAction(named: "Dismiss") { withAnimation(settle, dismiss) }
    }
}

extension View {
    func swipeAway(_ dismiss: @escaping () -> Void) -> some View { modifier(SwipeAway(dismiss: dismiss)) }
}

/// Hides the still copy behind a card while the card is held, because iOS fades a held card and the copy's edges show through.
/// SwiftUI never says when a long press menu closes, so the next touch does. The copy is back in time for the landing,
/// where iOS shrinks the card a little too far.
struct CardHold: Equatable {
    private(set) var id: UUID?
    private var since: TimeInterval = 0

    mutating func press(_ id: UUID, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.id = id
        since = time
    }

    mutating func release() { id = nil }

    /// Whether a touch that started at this time came after the hold, which closes its menu.
    func closes(_ began: TimeInterval) -> Bool { id != nil && began > since }
}

extension View {
    func closesHold(_ hold: Binding<CardHold>) -> some View {
        onReceive(WindowTouches.ended) { began in
            guard hold.wrappedValue.closes(began) else { return }
            let held = hold.wrappedValue
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                if hold.wrappedValue == held { hold.wrappedValue.release() }
            }
        }
    }
}

/// Watches touches anywhere in the window without taking them, and says when each one ends and when it began.
final class WindowTouches: UIGestureRecognizer, UIGestureRecognizerDelegate {
    static let ended = PassthroughSubject<TimeInterval, Never>()
    private var began: TimeInterval = 0

    @MainActor static func watch() {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows }.joined()
        for window in windows where window.gestureRecognizers?.contains(where: { $0 is WindowTouches }) != true {
            let touches = WindowTouches(target: nil, action: nil)
            touches.cancelsTouchesInView = false
            touches.delaysTouchesEnded = false
            touches.delegate = touches
            window.addGestureRecognizer(touches)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { began = touches.first?.timestamp ?? 0 }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        Self.ended.send(began)
        state = .failed
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
