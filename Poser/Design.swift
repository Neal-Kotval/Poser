import CoreImage
import SwiftUI
import Vision

struct PoseChoice: Identifiable {
    let id: UUID
    let image: UIImage
    /// The two people to copy, from left to right. Nil when it is one person.
    let pair: [Body3D]?
    var isDuo: Bool { pair != nil }

    init(id: UUID, image: UIImage, pair: [Body3D]? = nil) {
        self.id = id
        self.image = image
        self.pair = pair ?? ReferenceCatalog.asset(id: id)?.pair
    }
}

extension Color {
    static let poserBlue = tone(0x2F4DFF, 0x2F4DFF)
    /// Whoever stands on the right in a duo pose. Too light for text or buttons.
    static let poserPink = tone(0xFF4F93, 0xFF4F93)
    static let poserInk = tone(0x121213, 0xFFFFFF)
    static let poserSecondary = tone(0x66666B, 0xA3A3A8)
    static let poserPage = tone(0xFFFFFF, 0x121213)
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

struct Sticker {
    let image: UIImage
    let frame: CGRect
    let source: CGSize
}

/// How many people pose. It stands where a title would, and everything that lists poses follows it.
struct SoloDuoSwitch: View {
    static let key = "poser.duo"
    let isDuo: Bool
    var size: CGFloat = 34
    let onChange: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Hidden until there is a duo pose to show. Debug builds always have it.
    static func isOffered(with imports: [InspirationItem]) -> Bool {
        #if DEBUG
        true
        #else
        ReferenceCatalog.hasDuo || imports.contains(where: \.isDuo)
        #endif
    }

    var body: some View {
        HStack(spacing: size * 0.38) {
            word("Solo", duo: false)
            word("Duo", duo: true)
        }
        .sensoryFeedback(.selection, trigger: isDuo)
    }

    private func word(_ title: String, duo: Bool) -> some View {
        let on = isDuo == duo
        return Button { if !on { onChange(duo) } } label: {
            Text(title)
                .font(.poser(size, .bold))
                .tracking(-size * 0.02)
                .lineLimit(1).minimumScaleFactor(0.4)
                .opacity(on ? 1 : 0.45)
                .animation(.poserFade, value: on)
                .scaleEffect(on || reduceMotion ? 1 : 0.92, anchor: .leading)
                .animation(.poserSlap, value: on)
                .frame(minWidth: 44, minHeight: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(.poser)
        .accessibilityLabel("\(title) poses")
        .accessibilityAddTraits(on ? [.isSelected, .isHeader] : [])
    }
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

    func markOnPhoto() -> some View { modifier(MarkOnPhoto()) }
}

/// A small white mark straight on a photo. The tight shadow is what keeps it readable on a white one.
private struct MarkOnPhoto: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if contrast == .increased {
            content.foregroundStyle(.white).padding(7).background(.black.opacity(0.8), in: Capsule())
        } else {
            content.foregroundStyle(.white)
                .shadow(color: .black.opacity(0.8), radius: 1)
                .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
        }
    }
}

enum BundledStickers {
    static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()
    static let frames: [String: [Double]] = {
        guard let url = Bundle.main.url(forResource: "stickers", withExtension: "json", subdirectory: "PinterestLibrary"),
              let data = try? Data(contentsOf: url) else { return [:] }
        let boxes = (try? JSONDecoder().decode([String: [Double]].self, from: data)) ?? [:]
        return boxes.merging(BundledPeople.named.mapValues(\.frame)) { $1 }
    }()
}

extension ReferenceAsset {
    /// Cut out ahead of time by Tools/ReferenceLibrary/stickers.swift, so it shows without any work on the phone.
    var sticker: Sticker? {
        guard let box = BundledStickers.frames[assetName], box.count >= 4 else { return nil }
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
                       source: source)
    }
}

extension ReferenceAsset {
    /// The person is tall enough in the original photo to look crisp on a card.
    var isSharp: Bool { (BundledStickers.frames[assetName]?.last ?? 0) >= 800 }
}

extension UIImage {
    /// `CIImage(image:)` ignores the rotation a camera photo carries.
    var uprightCIImage: CIImage? {
        CIImage(image: self)?.oriented(CGImagePropertyOrientation(imageOrientation))
    }
}

/// Cutouts of imported photos, saved next to each photo so they are only made once.
enum ImportedStickers {
    private struct Saved: Codable {
        let box: [Double]
        let image: Data
    }

    private final class Entry {
        let sticker: Sticker
        init(_ sticker: Sticker) { self.sticker = sticker }
    }

    private static let lock = NSLock()
    private static let files = NSMapTable<UIImage, NSURL>.weakToStrongObjects()
    private static let cache: NSCache<NSURL, Entry> = {
        let cache = NSCache<NSURL, Entry>()
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    /// Connects a loaded photo to where its cutout is saved.
    static func link(_ image: UIImage, to file: URL) {
        lock.withLock { files.setObject(file as NSURL, forKey: image) }
    }

    static func file(for image: UIImage) -> URL? {
        lock.withLock { files.object(forKey: image) as URL? }
    }

    static func sticker(for image: UIImage) -> Sticker? {
        guard let file = file(for: image) else { return nil }
        if let entry = cache.object(forKey: file as NSURL) { return entry.sticker }
        guard let data = try? Data(contentsOf: file), let saved = try? PropertyListDecoder().decode(Saved.self, from: data),
              saved.box.count == 4, saved.box[2] > 0, saved.box[3] > 0, let picture = UIImage(data: saved.image) else { return nil }
        let cutout = picture.preparingForDisplay() ?? picture
        let source = CGSize(width: cutout.size.width / saved.box[2], height: cutout.size.height / saved.box[3])
        let sticker = Sticker(image: cutout, frame: CGRect(x: saved.box[0] * source.width, y: saved.box[1] * source.height,
                                                           width: cutout.size.width, height: cutout.size.height), source: source)
        remember(sticker, file)
        return sticker
    }

    static func save(_ sticker: Sticker, for image: UIImage) {
        guard let file = file(for: image) else { return }
        remember(sticker, file)
        let frame = sticker.frame, source = sticker.source
        guard let picture = sticker.image.heicData() ?? sticker.image.pngData() else { return }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let saved = Saved(box: [frame.minX / source.width, frame.minY / source.height, frame.width / source.width, frame.height / source.height], image: picture)
        try? encoder.encode(saved).write(to: file, options: .lockedWithPhone)
    }

    static func forget(_ file: URL) { cache.removeObject(forKey: file as NSURL) }

    private static func remember(_ sticker: Sticker, _ file: URL) {
        cache.setObject(Entry(sticker), forKey: file as NSURL, cost: Int(sticker.frame.width * sticker.frame.height) * 4)
    }
}

actor StickerRenderer {
    fileprivate static let shared = StickerRenderer()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let cache = NSCache<UIImage, Entry>()
    private let shots = NSCache<NSURL, Entry>()
    private var running: [URL: Task<Sticker?, Never>] = [:]
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    private final class Entry {
        let sticker: Sticker?
        init(_ sticker: Sticker?) { self.sticker = sticker }
    }

    private init() {
        cache.totalCostLimit = 96 * 1024 * 1024
        cache.countLimit = 64
        shots.totalCostLimit = 48 * 1024 * 1024
        shots.countLimit = 64
    }

    static func sticker(from image: UIImage) async -> UIImage? {
        await shared.render(image)?.image
    }

    static func cutout(at url: URL) async -> Sticker? { await shared.renderShot(at: url) }
    static func cutout(from image: UIImage) async -> Sticker? { await shared.render(image) }

    private func renderShot(at url: URL) async -> Sticker? {
        guard !Task.isCancelled else { return nil }
        if let entry = shots.object(forKey: url as NSURL) { return entry.sticker }
        if let task = running[url] { return await task.value }
        let task = Task { () -> Sticker? in
            guard let photo = UIImage(contentsOfFile: url.path) else { return nil }
            if let side = url.fragment.flatMap(Int.init) {
                let both = await each(of: photo)
                // Finding one finds the other, and they are usually asked for together.
                if let other = Self.side(1 - side, of: url) { shots.setObject(Entry(both?[1 - side]), forKey: other as NSURL) }
                return both?[side]
            }
            return await cutout(photo, preferForeground: true)
        }
        running[url] = task
        let sticker = await task.value
        running[url] = nil
        let cost = sticker?.image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        shots.setObject(Entry(sticker), forKey: url as NSURL, cost: cost)
        return sticker
    }

    /// The two people in a duo shot, from left to right.
    private func each(of photo: UIImage) async -> [Sticker?]? {
        await waitForTurn()
        defer { endTurn() }
        guard let found = try? await ImportInspection.inspect(photo, includeStickers: true) else { return nil }
        let pair = found.people.sorted { $0.size > $1.size }.prefix(2).sorted { $0.box.midX < $1.box.midX }
        return pair.count == 2 ? pair.map { found.stickers[$0.id] } : nil
    }

    static func side(_ side: Int, of url: URL) -> URL? {
        URL(string: "\(url.absoluteString.prefix { $0 != "#" })#\(side)")
    }

    /// The empty space between the two people in a duo shot, or nil when they are too close to peel one alone.
    static func gap(at url: URL) async -> Sticker? {
        guard let left = side(0, of: url), let right = side(1, of: url),
              let first = await cutout(at: left), let second = await cutout(at: right) else { return nil }
        return first.gap(to: second)
    }

    fileprivate func render(_ image: UIImage) async -> Sticker? {
        guard !Task.isCancelled else { return nil }
        if let file = ImportedStickers.file(for: image) {
            if let saved = ImportedStickers.sticker(for: image) { return saved }
            if let task = running[file] { return await task.value }
            let task = Task { await cutout(image) }
            running[file] = task
            let sticker = await task.value
            running[file] = nil
            if let sticker { ImportedStickers.save(sticker, for: image) }
            return sticker
        }
        if let entry = cache.object(forKey: image) { return entry.sticker }
        let sticker = await cutout(image)
        let cost = [image.cgImage, sticker?.image.cgImage].compactMap { $0 }.reduce(0) {
            $0 + $1.bytesPerRow * $1.height
        }
        cache.setObject(Entry(sticker), forKey: image, cost: cost)
        return sticker
    }

    /// Vision blocks its thread while it waits for work on the same small pool, so a screen full of cutouts would lock up for good.
    /// They run one at a time, newest first, because that is the one someone just tapped.
    private func waitForTurn() async {
        if busy { await withCheckedContinuation { waiting.append($0) } }
        busy = true
    }

    private func endTurn() {
        if let next = waiting.popLast() { next.resume() } else { busy = false }
    }

    private func cutout(_ preview: UIImage, preferForeground: Bool = false) async -> Sticker? {
        await waitForTurn()
        defer { endTurn() }
        guard let input = preview.uprightCIImage,
              let result = await StickerCutout.make(from: input, limit: 1200, context: context, preferForeground: preferForeground) else { return nil }
        return Sticker(image: UIImage(cgImage: result.image), frame: result.frame, source: result.photo.extent.size)
    }
}

/// Stickers with the same white edge on screen, whatever size they are drawn at.
enum StickerEdge {
    static let width: CGFloat = 2

    final class Drawn {
        let image: UIImage
        let room: CGFloat
        init(_ image: UIImage, room: CGFloat) { (self.image, self.room) = (image, room) }
    }

    private final class Sizes { var drawn: [Int: Drawn] = [:] }

    private static let queue = DispatchQueue(label: "poser.sticker-edge", qos: .userInitiated)
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let lock = NSLock()
    private static let cache: NSCache<UIImage, Sizes> = {
        let cache = NSCache<UIImage, Sizes>()
        cache.countLimit = 40
        return cache
    }()

    private static func key(_ width: CGFloat, _ edge: CGFloat) -> Int { Int(width.rounded()) * 100 + Int(edge * 10) }

    static func ready(_ image: UIImage, width: CGFloat, edge: CGFloat = width) -> Drawn? {
        lock.withLock { cache.object(forKey: image)?.drawn[key(width, edge)] }
    }

    /// Returns once every edge asked for so far is drawn. The very first one can take a second, right after installing.
    static func finish() async {
        await withCheckedContinuation { done in queue.async { done.resume() } }
    }

    static func draw(_ image: UIImage, width: CGFloat, edge: CGFloat = width) async -> Drawn? {
        if let drawn = ready(image, width: width, edge: edge) { return drawn }
        return await withCheckedContinuation { done in
            queue.async {
                if let drawn = ready(image, width: width, edge: edge) { return done.resume(returning: drawn) }
                guard let art = image.cgImage,
                      let made = StickerCutout.edged(art, width: width, edge: edge, density: 3, context: context) else { return done.resume(returning: nil) }
                let drawn = Drawn(UIImage(cgImage: made.image), room: made.room)
                lock.withLock {
                    let sizes = cache.object(forKey: image) ?? Sizes()
                    // Resizing one sticker by hand would otherwise keep every size it passed through.
                    if sizes.drawn.count > 3 { sizes.drawn = [:] }
                    sizes.drawn[key(width, edge)] = drawn
                    cache.setObject(sizes, forKey: image)
                }
                done.resume(returning: drawn)
            }
        }
    }
}

/// Lays out exactly like the sticker's own picture. Give it a width when that is known, so it is right from the first frame.
struct StickerArt: View {
    let image: UIImage
    var width: CGFloat?
    var edge = StickerEdge.width
    var template = false
    /// On top of its own photo it can stay hidden until its edge is drawn, instead of starting with the saved one, which is too thick.
    var waits = false
    @State private var measured: CGFloat = 0
    @State private var plain: UIImage?
    @State private var last: (source: UIImage, drawn: StickerEdge.Drawn)?

    private struct Size: Equatable {
        let image: UIImage
        let width: CGFloat
        let edge: CGFloat
    }

    var body: some View {
        let width = (width ?? measured).rounded()
        let drawn = StickerEdge.ready(image, width: width, edge: edge) ?? (last?.source === image ? last?.drawn : nil)
        picture(image)
            .opacity(drawn == nil && (!waits || plain === image) ? 1 : 0)
            .overlay { if let drawn { picture(drawn.image).padding(-drawn.room) } }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if self.width == nil { measured = $0 } }
            .task(id: Size(image: image, width: width, edge: edge)) {
                guard width > 0 else { return }
                if last?.source === image { try? await Task.sleep(for: .milliseconds(80)) }
                guard !Task.isCancelled else { return }
                let made = await StickerEdge.draw(image, width: width, edge: edge)
                guard !Task.isCancelled else { return }
                guard let made else { return plain = image }
                withAnimation(waits && last == nil ? .easeOut(duration: 0.16) : nil) { last = (image, made) }
            }
    }

    private func picture(_ image: UIImage) -> some View {
        Image(uiImage: image).resizable().renderingMode(template ? .template : .original).interpolation(.high)
    }
}

/// A sticker on its way to another size, laid out at the size it starts with. Scaling one picture scales its white edge too,
/// so it would jump on landing. This fades to the edge drawn for the other size on the way.
struct StickerMorph: View {
    let image: UIImage
    let from: CGFloat
    let to: CGFloat
    let arrived: Bool

    var body: some View {
        ZStack {
            // Stretched to the same size, the smaller one has the wider edge, so only that one has to fade.
            art(max(from, to))
            art(min(from, to)).opacity(arrived == (to < from) ? 1 : 0)
        }
    }

    private func art(_ width: CGFloat) -> some View {
        let shape = image.size.height / max(image.size.width, 1)
        return StickerArt(image: image, width: width)
            .frame(width: width, height: width * shape)
            .scaleEffect(from / max(width, 1))
            .frame(width: from, height: from * shape)
    }
}

struct StickerView: View {
    let image: UIImage
    var asset: ReferenceAsset?
    var shotURL: URL?
    @State private var made: UIImage?
    @State private var loaded: UIImage?

    var body: some View {
        // A real container, or the fade between the two would replace any transition the sticker is given.
        ZStack {
            Group {
                if let sticker = asset?.sticker?.image ?? made ?? ImportedStickers.sticker(for: image)?.image {
                    StickerArt(image: sticker).scaledToFit().stickerShadow()
                } else {
                    Image(uiImage: image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .transition(.opacity)
        }
        .accessibilityHidden(true)
        .task(id: image) {
            guard asset == nil, loaded !== image else { return }
            made = nil
            let known = ImportedStickers.sticker(for: image) != nil
            let result: UIImage?
            if let shotURL { result = await StickerRenderer.cutout(at: shotURL)?.image }
            else { result = await StickerRenderer.sticker(from: image) }
            guard !Task.isCancelled else { return }
            withAnimation(known ? nil : .easeOut(duration: 0.16)) { made = result }
            loaded = image
        }
    }
}

/// The whole reference photo, uncropped, with the sticker edge around the person. For when the place matters.
struct ReferencePhoto: View {
    let image: UIImage
    var asset: ReferenceAsset?
    @State private var sharp: UIImage?

    var body: some View {
        Image(uiImage: sharp ?? asset?.cachedFeedImage ?? image).resizable().scaledToFit()
            .overlay {
                GeometryReader { photo in
                    if let sticker = asset?.sticker ?? ImportedStickers.sticker(for: image) {
                        let spot = sticker.place(in: CGRect(origin: .zero, size: photo.size))
                        StickerArt(image: sticker.image, width: spot.width)
                            .frame(width: spot.width, height: spot.height)
                            .position(x: spot.midX, y: spot.midY)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .accessibilityHidden(true)
            .task(id: asset?.id) {
                guard let asset else { return }
                sharp = await Task.detached(priority: .userInitiated) { asset.feedImage }.value
            }
    }
}

/// The card plus everything of the person that sticks out of it, so holding a pose lifts both as one piece.
struct CardOutline: Shape {
    let sticker: Sticker?
    let person: CGPath?

    func path(in card: CGRect) -> Path {
        let rounded = Path(roundedRect: card, cornerRadius: 20)
        guard let sticker, let person else { return rounded }
        let (scale, x, y) = PopoutCard.placement(sticker, in: card.size)
        var place = CGAffineTransform(translationX: card.minX + x + sticker.frame.minX * scale, y: card.minY + y + sticker.frame.minY * scale)
            .scaledBy(x: sticker.frame.width * scale, y: sticker.frame.height * scale)
        guard let placed = person.copy(using: &place) else { return rounded }
        let visible = Path(roundedRect: PopoutCard.reach(sticker, in: card.size).offsetBy(dx: card.minX, dy: card.minY), cornerRadius: 20)
        return rounded.union(Path(placed).intersection(visible))
    }

    /// Traces the sticker in a unit square, a hair outside its white edge.
    static func trace(_ image: UIImage) -> CGPath? {
        guard let picture = image.cgImage else { return nil }
        let fit = 320 / CGFloat(max(picture.width, picture.height)), pad: CGFloat = 4
        let size = CGSize(width: (CGFloat(picture.width) * fit).rounded(), height: (CGFloat(picture.height) * fit).rounded())
        let full = CGSize(width: size.width + pad * 2, height: size.height + pad * 2)
        let small = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        small?.draw(picture, in: CGRect(origin: .zero, size: size))
        guard let shape = small?.makeImage() else { return nil }
        guard let context = CGContext(data: nil, width: Int(full.width), height: Int(full.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        for step in 0..<8 {
            let angle = CGFloat(step) * .pi / 4
            context.saveGState()
            context.clip(to: CGRect(origin: CGPoint(x: pad + cos(angle) * 1.5, y: pad + sin(angle) * 1.5), size: size), mask: shape)
            context.fill(CGRect(origin: .zero, size: full))
            context.restoreGState()
        }
        guard let mask = context.makeImage() else { return nil }
        let request = VNDetectContoursRequest()
        request.detectsDarkOnLight = false
        request.contrastAdjustment = 1
        request.maximumImageDimension = Int(max(full.width, full.height))
        try? VNImageRequestHandler(cgImage: mask).perform([request])
        guard let found = request.results?.first else { return nil }
        let outline = CGMutablePath()
        for contour in found.topLevelContours where contour.pointCount > 12 { outline.addPath(contour.normalizedPath) }
        var unit = CGAffineTransform(translationX: -pad / size.width, y: 1 + pad / size.height)
            .scaledBy(x: full.width / size.width, y: -full.height / size.height)
        return outline.isEmpty ? nil : outline.copy(using: &unit)
    }
}

struct PopoutCard: View {
    let image: UIImage
    var asset: ReferenceAsset?
    @State private var made: Sticker?
    @State private var sharp: UIImage?
    @State private var loaded: UIImage?
    @State private var person: CGPath?
    @State private var size = CGSize.zero

    var body: some View {
        GeometryReader { geometry in
            let card = geometry.size
            if let sticker = asset?.sticker ?? made ?? ImportedStickers.sticker(for: image) {
                Popout(photo: sharp ?? asset?.cachedFeedImage ?? image, sticker: sticker, card: card).transition(.opacity)
            } else {
                Image(uiImage: sharp ?? asset?.cachedFeedImage ?? image).resizable().scaledToFill()
                    .frame(width: card.width, height: card.height)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .transition(.opacity)
            }
        }
        .contentShape(.interaction, Rectangle())
        .contentShape(.contextMenuPreview, CardOutline(sticker: asset?.sticker ?? made ?? ImportedStickers.sticker(for: image), person: person))
        .accessibilityHidden(true)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .task(id: image) {
            // Coming back to a card that already has its picture must not clear it.
            guard loaded !== image else { return }
            made = nil
            sharp = nil
            person = nil
            if let asset {
                let photo = await Task.detached(priority: .userInitiated) { asset.feedImage }.value
                guard !Task.isCancelled else { return }
                sharp = photo
                person = await Self.trace(asset.sticker, in: size)
                guard !Task.isCancelled else { return }
                loaded = image
                return
            }
            let known = ImportedStickers.sticker(for: image) != nil
            let result = await StickerRenderer.shared.render(image)
            guard !Task.isCancelled else { return }
            withAnimation(known ? nil : .easeOut(duration: 0.18)) { made = result }
            person = await Self.trace(result, in: size)
            guard !Task.isCancelled else { return }
            loaded = image
        }
    }

    private static func trace(_ sticker: Sticker?, in card: CGSize) async -> CGPath? {
        guard let sticker else { return nil }
        let drawn = await StickerEdge.draw(sticker.image, width: sticker.frame.width * placement(sticker, in: card).scale)
        let image = (drawn?.room == 0 ? drawn?.image : nil) ?? sticker.image
        return await Task.detached(priority: .utility) { CardOutline.trace(image) }.value
    }

    /// How far the person may stick out: past the sides or feet only by a little, or not at all where the photo itself was cut.
    static func reach(_ sticker: Sticker, in card: CGSize) -> CGRect {
        let (scale, x, y) = placement(sticker, in: card)
        let left = x + sticker.frame.minX * scale
        let spill = max(-left, left + sticker.frame.width * scale - card.width)
        let sides: CGFloat = spill > 12 ? 0 : 24
        let bottom: CGFloat = y + sticker.frame.maxY * scale > card.height + 8 ? 0 : 16
        return CGRect(x: -sides, y: -card.height * 0.5, width: card.width + sides * 2, height: card.height * 1.5 + bottom)
    }

    static func placement(_ sticker: Sticker, in card: CGSize) -> (scale: CGFloat, x: CGFloat, y: CGFloat) {
        let source = sticker.source
        let edge = sticker.frame.height * 0.018
        let person = sticker.frame.insetBy(dx: edge, dy: edge)
        let fill = max(card.width / source.width, card.height / source.height)
        let scale = min(fill * 3.2, max(card.width / source.width, card.height * 1.13 / person.height))
        let x = max(card.width - source.width * scale, min(0, card.width / 2 - person.midX * scale))
        let feet = card.height * 0.97 - person.maxY * scale
        let y = max(card.height - source.height * scale, feet, -card.height * 0.18 - person.minY * scale)
        return (scale, x, y)
    }
}

/// The head rises 16% above the card and the feet stop just inside it.
struct Popout: View {
    let photo: UIImage
    let sticker: Sticker
    let card: CGSize

    var body: some View {
        let (scale, x, y) = PopoutCard.placement(sticker, in: card)
        let reach = PopoutCard.reach(sticker, in: card)
        Image(uiImage: photo).resizable()
            .frame(width: sticker.source.width * scale, height: sticker.source.height * scale)
            .offset(x: x, y: y)
            .frame(width: card.width, height: card.height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay(alignment: .topLeading) {
                StickerArt(image: sticker.image, width: sticker.frame.width * scale, waits: true)
                    .frame(width: sticker.frame.width * scale, height: sticker.frame.height * scale)
                    .stickerShadow()
                    .offset(x: x + sticker.frame.minX * scale, y: y + sticker.frame.minY * scale)
                    .frame(width: card.width, height: card.height, alignment: .topLeading)
                    .mask {
                        RoundedRectangle(cornerRadius: 20)
                            .frame(width: reach.width, height: reach.height)
                            .position(x: reach.midX, y: reach.midY)
                    }
            }
    }
}

/// The pigeon poses on the word.
struct PoserLogo: View {
    /// How tall the word is. The pigeon stands above that.
    let height: CGFloat
    /// Off where another pigeon already stands on the word.
    var pigeon = true
    var isDuo = false

    var body: some View {
        Image("logo").resizable().renderingMode(.template)
            .frame(width: height * 2556 / 730, height: height)
            .overlay(alignment: .topLeading) {
                if pigeon, isDuo {
                    PigeonPair(look: .wave, height: height * 1.05).fixedSize().offset(x: height * 0.95, y: height * -0.705)
                } else if pigeon {
                    Image("pose").resizable().interpolation(.high)
                        .frame(width: height * 0.867, height: height * 1.096)
                        .offset(x: height * 1.37, y: height * -0.751)
                }
            }
            .padding(.top, pigeon ? height * 0.751 : 0)
            .accessibilityElement()
            .accessibilityLabel("Poser")
    }
}
