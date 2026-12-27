import SwiftUI

// MARK: - Foundations

/// The app-wide colors, light and dark.
enum Palette {
    static let background = tone(0xF2F2F0, 0x1B1A19)
    static let surface = tone(0xFFFFFF, 0x292725)
    static let elevated = tone(0xF0EDE8, 0x33302D)
    static let border = primaryText.opacity(0.12)
    static let primaryText = tone(0x1A1A1A, 0xF3EFE9)
    static let secondaryText = tone(0x696967, 0xC4BEB6)
    static let tertiaryText = tone(0x8A8A8A, 0x9C968F)

    private static func tone(_ light: Int, _ dark: Int) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

enum PoserSpace {
    static let xSmall: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let regular: CGFloat = 16
    static let large: CGFloat = 24
    static let xLarge: CGFloat = 32
}

enum PoserRadius {
    static let control: CGFloat = 22
    static let image: CGFloat = 24
    static let surface: CGFloat = 28
}

private struct PoserGlassModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let cornerRadius: CGFloat
    let interactive: Bool
    let tint: Color

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            content
                .background(tint == .clear ? Palette.elevated : tint, in: shape)
                .overlay(shape.stroke(Palette.border, lineWidth: 1))
        } else {
            content.glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        }
    }
}

extension View {
    func poserGlass(cornerRadius: CGFloat = PoserRadius.control,
                    interactive: Bool = false, tint: Color = .clear) -> some View {
        modifier(PoserGlassModifier(cornerRadius: cornerRadius, interactive: interactive, tint: tint))
    }
}

enum PoserType {
    static let wordmark = Font.system(size: 25, weight: .bold, design: .rounded)
    static let title = Font.system(.title2, design: .rounded, weight: .semibold)
    static let body = Font.system(.body)
    static let action = Font.system(.body, weight: .semibold)
    static let supporting = Font.system(.subheadline)
    static let caption = Font.system(.caption, weight: .medium)
}

// MARK: - Components

/// A shared photo overlay. Narrow grid tiles stack pills rather than truncate.
struct PhotoTagPills: View {
    let tags: [ReferenceTag]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) { pills }
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) { pills }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .environment(\.colorScheme, .dark) // White text over photos needs the dark material.
    }

    private var pills: some View {
        ForEach(tags) { tag in
            Text(tag.title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.regularMaterial, in: Capsule())
                .fixedSize()
        }
    }
}
