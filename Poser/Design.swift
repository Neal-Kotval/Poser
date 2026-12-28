import CoreImage
import SwiftUI

struct PoseChoice: Identifiable {
    let id: UUID
    let image: UIImage
}

extension Color {
    static let poserBlue = tone(0x2F4DFF, 0x2F4DFF)
    static let poserInk = tone(0x121213, 0xFFFFFF)
    static let poserSecondary = tone(0x66666B, 0xA3A3A8)
    static let poserPage = tone(0xFFFFFF, 0x121213)
    static let poserTile = tone(0xF2F2F3, 0x222224)
    static let poserLine = tone(0xE7E7E9, 0x2E2E30)
    static let poserToast = tone(0x1C1C1E, 0x2A2A2D)
    static let poserSheet = tone(0xFFFFFF, 0x222224)
    static let poserAvatar = tone(0xD6E4FF, 0x3A3A3E)
    static let poserBlank = tone(0xE8E8EA, 0x2A2A2D)
    static let poserLink = tone(0x2F4DFF, 0xFFFFFF)
    static let poserDelete = tone(0xD92D3A, 0xFF7F86)

    private static func tone(_ light: Int, _ dark: Int) -> Color {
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

struct Sticker {
    let image: UIImage
    let frame: CGRect
    let source: CGSize
    let photo: UIImage?
}

struct Icon: View {
    let name: String
    var size: CGFloat = 22

    var body: some View {
        Image("icon-\(name)").resizable().frame(width: size, height: size)
    }
}

@MainActor func withoutSlide(_ change: () -> Void) {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction, change)
}

extension View {
    func stickerShadow() -> some View { shadow(color: .black.opacity(0.32), radius: 2.5, y: 3) }
}

private enum BundledStickers {
    static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()
    static let frames: [String: [Double]] = {
        guard let url = Bundle.main.url(forResource: "stickers", withExtension: "json", subdirectory: "PinterestLibrary"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: [Double]].self, from: data)) ?? [:]
    }()
}

extension ReferenceAsset {
    /// Cut out ahead of time by Tools/ReferenceLibrary/stickers.swift, so it shows without any work on the phone.
    var sticker: Sticker? {
        guard let box = BundledStickers.frames[assetName], box.count == 4 else { return nil }
        let key = assetName as NSString
        let image: UIImage
        if let cached = BundledStickers.cache.object(forKey: key) {
            image = cached
        } else {
            guard let url = Bundle.main.url(forResource: assetName, withExtension: "heic", subdirectory: "PinterestLibrary/stickers"),
                  let file = UIImage(contentsOfFile: url.path) else { return nil }
            image = file.preparingForDisplay() ?? file
            BundledStickers.cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height) * 4)
        }
        let source = CGSize(width: image.size.width / box[2], height: image.size.height / box[3])
        return Sticker(image: image, frame: CGRect(x: box[0] * source.width, y: box[1] * source.height,
                                                   width: image.size.width, height: image.size.height),
                       source: source, photo: nil)
    }
}

actor StickerRenderer {
    fileprivate static let shared = StickerRenderer()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let cache = NSCache<UIImage, Entry>()

    private final class Entry {
        let sticker: Sticker?
        init(_ sticker: Sticker?) { self.sticker = sticker }
    }

    private init() {
        cache.totalCostLimit = 96 * 1024 * 1024
        cache.countLimit = 64
    }

    static func sticker(from image: UIImage, full: (() -> UIImage?)? = nil) async -> UIImage? {
        await shared.render(image, full: full)?.image
    }

    fileprivate func render(_ image: UIImage, full: (() -> UIImage?)? = nil) -> Sticker? {
        guard !Task.isCancelled else { return nil }
        if let entry = cache.object(forKey: image) { return entry.sticker }
        let sticker = autoreleasepool { cutout(image, full: full) }
        let cost = [image.cgImage, sticker?.image.cgImage, sticker?.photo?.cgImage].compactMap { $0 }.reduce(0) {
            $0 + $1.bytesPerRow * $1.height
        }
        cache.setObject(Entry(sticker), forKey: image, cost: cost)
        return sticker
    }

    private func cutout(_ preview: UIImage, full: (() -> UIImage?)?) -> Sticker? {
        let sharp = full?()
        guard let input = CIImage(image: sharp ?? preview, options: [.applyOrientationProperty: true]),
              let result = StickerCutout.make(from: input, limit: sharp == nil ? 1200 : 900, context: context) else { return nil }
        let backdrop = sharp == nil ? nil : context.createCGImage(result.photo, from: result.photo.extent)
        return Sticker(image: UIImage(cgImage: result.image), frame: result.frame, source: result.photo.extent.size,
                       photo: backdrop.map { UIImage(cgImage: $0) })
    }
}

struct StickerView: View {
    let image: UIImage
    var asset: ReferenceAsset?
    @State private var made: UIImage?

    var body: some View {
        Group {
            if let sticker = asset?.sticker?.image ?? made {
                Image(uiImage: sticker).resizable().scaledToFit().stickerShadow()
            } else {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .transition(.opacity)
        .accessibilityHidden(true)
        .task(id: image) {
            made = nil
            guard asset == nil else { return }
            let result = await StickerRenderer.sticker(from: image)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.16)) { made = result }
        }
    }
}

struct PopoutCard: View {
    let image: UIImage
    var asset: ReferenceAsset?
    var full: (() -> UIImage?)?
    @State private var made: Sticker?
    @State private var sharp: UIImage?

    var body: some View {
        GeometryReader { geometry in
            let card = geometry.size
            if let sticker = asset?.sticker ?? made {
                popout(sticker, in: card).transition(.opacity)
            } else {
                Image(uiImage: sharp ?? asset?.cachedFeedImage ?? image).resizable().scaledToFill()
                    .frame(width: card.width, height: card.height)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .accessibilityHidden(true)
        .task(id: image) {
            made = nil
            sharp = nil
            if let asset {
                guard asset.cachedFeedImage == nil else { return }
                let photo = await Task.detached(priority: .userInitiated) { asset.feedImage }.value
                if !Task.isCancelled { sharp = photo }
                return
            }
            let result = await StickerRenderer.shared.render(image, full: full)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) { made = result }
        }
    }

    /// The head rises 16% above the card and the feet stop just inside it.
    private func popout(_ sticker: Sticker, in card: CGSize) -> some View {
        let source = sticker.source
        let edge = sticker.frame.height * 0.018
        let person = sticker.frame.insetBy(dx: edge, dy: edge)
        let fill = max(card.width / source.width, card.height / source.height)
        let scale = min(fill * 3.2, max(card.width / source.width, card.height * 1.13 / person.height))
        let photo = CGSize(width: source.width * scale, height: source.height * scale)
        let x = max(card.width - photo.width, min(0, card.width / 2 - person.midX * scale))
        let feet = card.height * 0.97 - person.maxY * scale
        let y = max(card.height - photo.height, feet, -card.height * 0.18 - person.minY * scale)
        let left = x + sticker.frame.minX * scale
        let spill = max(-left, left + sticker.frame.width * scale - card.width)
        let sides: CGFloat = spill > 12 ? 0 : -24
        let bottom: CGFloat = y + sticker.frame.maxY * scale > card.height + 8 ? 0 : -16
        return Image(uiImage: sticker.photo ?? sharp ?? asset?.cachedFeedImage ?? image).resizable()
            .frame(width: photo.width, height: photo.height)
            .offset(x: x, y: y)
            .frame(width: card.width, height: card.height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay(alignment: .topLeading) {
                Image(uiImage: sticker.image).resizable()
                    .frame(width: sticker.frame.width * scale, height: sticker.frame.height * scale)
                    .stickerShadow()
                    .offset(x: x + sticker.frame.minX * scale, y: y + sticker.frame.minY * scale)
                    .frame(width: card.width, height: card.height, alignment: .topLeading)
                    .mask {
                        RoundedRectangle(cornerRadius: 20)
                            .padding(.top, -card.height * 0.5)
                            .padding(.horizontal, sides)
                            .padding(.bottom, bottom)
                    }
            }
    }
}
