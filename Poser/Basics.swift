import SwiftUI

// What the share menu draws with too, so it stays small and needs nothing else from the app.

extension Bundle {
    /// The app's own files. The share menu is a separate little app inside Poser's folder and borrows its art from there.
    static let poser: Bundle = {
        guard main.bundleURL.pathExtension == "appex" else { return main }
        return Bundle(url: main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()) ?? main
    }()
}

extension Color {
    static let poserBlue = tone(0x2F4DFF, 0x2F4DFF)
    /// Whoever stands on the right in a duo pose. Too light for text or buttons.
    static let poserPink = tone(0xFF4F93, 0xFF4F93)
    static let poserInk = tone(0x121213, 0xFFFFFF)
    static let poserSecondary = tone(0x66666B, 0xA3A3A8)
    static let poserPage = tone(0xFFFFFF, 0x121213)
    /// Behind a pose that was just found.
    static let poserField = tone(0xD6E4FF, 0x121213)
    static let poserTile = tone(0xF2F2F3, 0x222224)
    static let poserLine = tone(0xE7E7E9, 0x2E2E30)
    static let poserToast = tone(0x1C1C1E, 0x2A2A2D)
    static let poserSheet = tone(0xFFFFFF, 0x222224)
    /// Boxes on a sheet, where a tile would not show in the dark.
    static let poserSheetTile = tone(0xF2F2F3, 0x323235)
    static let poserAvatar = tone(0xD6E4FF, 0x3A3A3E)
    static let poserPaperTile = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.14) : UIColor(white: 1, alpha: 0.72) })
    static let poserBlank = tone(0xE8E8EA, 0x2A2A2D)
    static let poserLink = tone(0x2F4DFF, 0xFFFFFF)
    static let poserDeleteFill = tone(0xD92D3A, 0xD92D3A)
    static let poserDelete = tone(0xD92D3A, 0xFF7F86)

    static func tone(_ light: Int, _ dark: Int) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

extension Font {
    static func poser(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let face = switch weight {
        case .bold, .heavy, .black: "Bold"
        case .semibold: "SemiBold"
        case .medium: "Medium"
        default: "Regular"
        }
        let style: TextStyle = switch size {
        case 34...: .largeTitle
        case 28...: .title
        case 22...: .title2
        case 20...: .title3
        case 17...: .body
        case 15...: .subheadline
        case 13...: .footnote
        default: .caption2
        }
        return .custom("InstrumentSans-\(face)", size: size, relativeTo: style)
    }
}

extension Animation {
    static let poserSlap = Animation.spring(duration: 0.38, bounce: 0.24)
    static let poserFly = Animation.spring(duration: 0.52, bounce: 0.12)
    static let poserHop = Animation.spring(duration: 0.7, bounce: 0.28)
    static let poserRise = Animation.spring(duration: 0.42, bounce: 0)
    static let poserPress = Animation.spring(duration: 0.22, bounce: 0.2)
    static let poserFade = Animation.easeOut(duration: 0.2)
}

extension View {
    func stickerShadow() -> some View { shadow(color: .black.opacity(0.32), radius: 2.5, y: 3) }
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

struct FilledAction: View {
    let title: String
    var quiet: Bool
    var fill: Color
    let action: () -> Void

    init(_ title: String, quiet: Bool = false, fill: Color = .poserBlue, action: @escaping () -> Void) {
        self.title = title
        self.quiet = quiet
        self.fill = fill
        self.action = action
    }

    var body: some View {
        Button(action: action) { FilledActionLabel(title: title, quiet: quiet, fill: fill) }
            .buttonStyle(.poser)
    }
}

struct FilledActionLabel: View {
    let title: String
    var quiet = false
    var fill = Color.poserBlue
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Text(title).font(.poser(17, .semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(quiet ? Color.poserInk : .white)
            .background(quiet ? Color.poserTile : fill, in: Capsule())
            .opacity(isEnabled ? 1 : 0.55)
    }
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
        guard let url = Bundle.poser.url(forResource: "pigeon", withExtension: "json", subdirectory: "Pigeon"),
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
                    Image(partner.map { "pigeon-\($0.rawValue)-wing" } ?? clips[0].still, bundle: .poser).resizable().frame(width: height * aspect, height: height)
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
        guard let url = Bundle.poser.url(forResource: "\(frame)", withExtension: "heic", subdirectory: "Pigeon/\(reel)") else { return nil }
        return await UIImage(contentsOfFile: url.path)?.byPreparingForDisplay()
    }
}
