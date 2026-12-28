import CoreImage
import SwiftUI
import Vision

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

private struct Sticker {
    let image: UIImage
    let frame: CGRect
    let source: CGSize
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

    static func sticker(from image: UIImage) async -> UIImage? {
        await shared.render(image)?.image
    }

    fileprivate func render(_ image: UIImage) -> Sticker? {
        guard !Task.isCancelled else { return nil }
        if let entry = cache.object(forKey: image) { return entry.sticker }
        let sticker = autoreleasepool { cutout(image) }
        let cost = [image.cgImage, sticker?.image.cgImage].compactMap { $0 }.reduce(0) {
            $0 + $1.bytesPerRow * $1.height
        }
        cache.setObject(Entry(sticker), forKey: image, cost: cost)
        return sticker
    }

    private func cutout(_ image: UIImage) -> Sticker? {
        guard let input = CIImage(image: image, options: [.applyOrientationProperty: true]) else { return nil }
        let extent = input.extent
        guard !extent.isInfinite, extent.width > 0, extent.height > 0 else { return nil }
        let scale = min(1, 1200 / max(extent.width, extent.height))
        let photo = input
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let size = photo.extent.size
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(ciImage: photo)
        guard (try? handler.perform([request])) != nil,
              let buffer = request.results?.first?.pixelBuffer,
              let bounds = subjectBounds(buffer) else { return nil }

        let raw = CIImage(cvPixelBuffer: buffer)
        let transform = CGAffineTransform(scaleX: size.width / raw.extent.width, y: size.height / raw.extent.height)
        let subject = bounds.applying(transform)
        let radius = max(2, max(subject.width, subject.height) * 0.016)
        let crop = subject.insetBy(dx: -radius - 3, dy: -radius - 3).integral
        let mask = raw.transformed(by: transform)
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.6])
            .applyingFilter("CIColorClamp")
            .cropped(to: photo.extent)
        let expanded = mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: radius])
        let border = CIImage(color: .white).cropped(to: crop).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: crop), kCIInputMaskImageKey: expanded
        ])
        let result = photo.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: border, kCIInputMaskImageKey: mask
        ])
        guard let cgImage = context.createCGImage(result, from: crop) else { return nil }
        let frame = CGRect(x: crop.minX, y: size.height - crop.maxY, width: crop.width, height: crop.height)
        return Sticker(image: UIImage(cgImage: cgImage), frame: frame, source: size)
    }

    private func subjectBounds(_ buffer: CVPixelBuffer) -> CGRect? {
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var left = width, right = 0, top = height, bottom = 0, count = 0
        for y in 0..<height {
            let row = bytes.advanced(by: y * stride)
            for x in 0..<width where row[x] >= 128 {
                left = min(x, left)
                right = max(x, right)
                top = min(y, top)
                bottom = y
                count += 1
            }
        }
        let coverage = Double(count) / Double(width * height)
        guard (0.02...0.9).contains(coverage), bottom - top > height / 5 else { return nil }
        return CGRect(x: left, y: height - bottom - 1, width: right - left + 1, height: bottom - top + 1)
    }
}

struct StickerView: View {
    let image: UIImage
    @State private var sticker: UIImage?

    var body: some View {
        Group {
            if let sticker {
                Image(uiImage: sticker).resizable().scaledToFit()
                    .shadow(color: .black.opacity(0.22), radius: 3, y: 2)
            } else {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .transition(.opacity)
        .accessibilityHidden(true)
        .task(id: image) {
            sticker = nil
            let result = await StickerRenderer.sticker(from: image)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.16)) { sticker = result }
        }
    }
}

struct PopoutCard: View {
    let image: UIImage
    @State private var sticker: Sticker?

    var body: some View {
        GeometryReader { geometry in
            let card = geometry.size
            if let sticker, let placement = placement(for: sticker, in: card) {
                popout(sticker, placement: placement, card: card)
                    .transition(.opacity)
            } else {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: card.width, height: card.height)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .accessibilityHidden(true)
        .task(id: image) {
            sticker = nil
            let result = await StickerRenderer.shared.render(image)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) { sticker = result }
        }
    }

    private struct Placement {
        let photo: CGRect
        let subject: CGRect
        let rise: CGFloat
    }

    private func placement(for sticker: Sticker, in card: CGSize) -> Placement? {
        let source = sticker.source
        let subject = sticker.frame
        let rise = min(24, card.height * 0.14)
        let fillScale = max(card.width / source.width, card.height / source.height)
        let scale = max(fillScale, (card.height + rise) / (source.height - subject.minY))
        guard fillScale > 0, scale <= fillScale * 2 else { return nil }

        let width = source.width * scale
        let x = min(0, max(card.width - width, card.width / 2 - subject.midX * scale))
        let y = -rise - subject.minY * scale
        return Placement(
            photo: CGRect(x: x, y: y, width: width, height: source.height * scale),
            subject: subject.applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x, ty: y)),
            rise: rise
        )
    }

    private func popout(_ sticker: Sticker, placement: Placement, card: CGSize) -> some View {
        let photo = placement.photo
        let subject = placement.subject
        return Image(uiImage: image).resizable()
            .frame(width: photo.width, height: photo.height)
            .offset(x: photo.minX, y: photo.minY)
            .frame(width: card.width, height: card.height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay(alignment: .topLeading) {
                Image(uiImage: sticker.image).resizable()
                    .frame(width: subject.width, height: subject.height)
                    .shadow(color: .black.opacity(0.22), radius: 3, y: 2)
                    .offset(x: subject.minX, y: subject.minY)
                    .frame(width: card.width, height: card.height, alignment: .topLeading)
                    .mask(RoundedRectangle(cornerRadius: 20).padding(.top, -placement.rise - 8))
            }
    }
}
