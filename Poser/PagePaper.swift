import SwiftUI

/// What the stickers on the profile are stuck to.
enum PagePaper: String, Codable, CaseIterable {
    case plain, blue, pink, green, yellow, kraft, dotted

    var name: String {
        switch self {
        case .plain: "Plain page"
        case .kraft: "Kraft paper"
        case .dotted: "Dotted paper"
        default: "\(rawValue.capitalized) paper"
        }
    }

    var color: Color {
        switch self {
        case .plain: .poserPage
        case .blue: .tone(0xBED7FF, 0x1D2A47)
        case .pink: .tone(0xFFD3DE, 0x43262F)
        case .green: .tone(0xC6E6CB, 0x1E3627)
        case .yellow: .tone(0xFFE795, 0x3F361B)
        case .kraft: .tone(0xD3B189, 0x4A3826)
        case .dotted: .tone(0xF8F8F5, 0x1B1B1D)
        }
    }

    fileprivate var grain: Double {
        switch self {
        case .plain: 0
        case .kraft: 0.42
        case .dotted: 0.1
        default: 0.2
        }
    }

    /// Buttons and quiet text let a colored paper through, so they match every one of them.
    var tile: Color { self == .plain ? .poserTile : .poserPaperTile }
    var secondary: Color { self == .plain ? .poserSecondary : .poserInk.opacity(0.72) }
    var blank: Color { self == .plain ? .poserBlank : .poserInk.opacity(0.1) }
}

extension EnvironmentValues {
    @Entry var pagePaper = PagePaper.plain
}

/// How far the page has scrolled. Only the paper reads it, so scrolling redraws nothing else.
@MainActor @Observable final class PaperScroll {
    var top: CGFloat = 0
}

/// Lines up with every other piece of the same paper on the screen, and moves with the stickers.
struct PaperSheet: View {
    let paper: PagePaper
    var scroll: PaperScroll?
    @Environment(\.colorScheme) private var scheme

    private static let side: CGFloat = 240
    private static let dot = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { _ in
        UIBezierPath(ovalIn: CGRect(x: 10.7, y: 10.7, width: 2.6, height: 2.6)).fill()
    }.withRenderingMode(.alwaysTemplate)

    var body: some View {
        paper.color
            .overlay {
                if paper != .plain {
                    GeometryReader { space in
                        let frame = space.frame(in: .global)
                        ZStack {
                            Image("paper-grain").resizable(resizingMode: .tile).opacity(scheme == .dark ? paper.grain * 0.5 : paper.grain)
                            if paper == .dotted {
                                Image(uiImage: Self.dot).resizable(resizingMode: .tile).foregroundStyle(Color.poserInk.opacity(0.2))
                            }
                        }
                        .frame(width: frame.width + Self.side, height: frame.height + Self.side)
                        .offset(x: -Self.wrap(frame.minX), y: -Self.wrap(frame.minY - (scroll?.top ?? 0)))
                    }
                    .transition(.opacity)
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private static func wrap(_ value: CGFloat) -> CGFloat {
        let rest = value.truncatingRemainder(dividingBy: side)
        return rest < 0 ? rest + side : rest
    }
}

struct PaperPicker: View {
    let picked: PagePaper
    let onPick: (PagePaper) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(PagePaper.allCases, id: \.self) { paper in
                Button { onPick(paper) } label: {
                    paper.color
                        .overlay { if paper == .dotted { dots } }
                        .frame(width: 34, height: 34)
                        .clipShape(Circle())
                        .overlay { Circle().strokeBorder(Color.poserInk.opacity(scheme == .dark ? 0.3 : 0.14), lineWidth: 1) }
                        .overlay { if picked == paper { Circle().stroke(Color.poserLink, lineWidth: 3).padding(-4.5) } }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.poser)
                .accessibilityLabel(paper.name)
                .accessibilityAddTraits(picked == paper ? .isSelected : [])
            }
        }
    }

    /// Closer together than on the page, so they still read as dots this small.
    private var dots: some View {
        VStack(spacing: 5) {
            ForEach(0..<3) { _ in
                HStack(spacing: 5) {
                    ForEach(0..<3) { _ in Circle().fill(Color.poserInk.opacity(0.45)).frame(width: 2.5, height: 2.5) }
                }
            }
        }
    }
}
