import SwiftUI

/// Where a sticker sits on the person's page, which is 390 points wide and as long as it needs to be.
struct StickerPlacement: Codable, Equatable {
    static let pageWidth: CGFloat = 390
    static let sides: ClosedRange<CGFloat> = 80...440

    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat
    var angle: Double
    /// The last one stuck down is on top.
    var order = 0

    var center: CGPoint { CGPoint(x: x, y: y) }
    var size: CGSize { CGSize(width: width, height: height) }

    var frame: CGRect {
        CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
            .applying(CGAffineTransform(translationX: x, y: y).rotated(by: angle * .pi / 180).translatedBy(x: -x, y: -y))
    }

    static func pageHeight(_ placed: [StickerPlacement]) -> CGFloat { placed.map(\.frame.maxY).max() ?? 0 }

    /// Keeps most of the sticker on the page, so it can always be picked up again.
    func onPage() -> StickerPlacement {
        var kept = self
        kept.x = min(max(x, 24), Self.pageWidth - 24)
        kept.y = max(y, height * 0.4)
        return kept
    }

    /// The highest spot with room for a new sticker. It may tuck under its neighbors a little.
    static func open(for image: CGSize, among placed: [StickerPlacement]) -> StickerPlacement {
        let size = image.fitted(in: CGRect(x: 0, y: 0, width: 150, height: 240)).size
        let taken = placed.map(\.frame)
        let bottom = taken.map(\.maxY).max() ?? 0
        let angle = [-4.0, 3, -2, 5][placed.count % 4]
        for top in stride(from: 0, to: bottom, by: 20) {
            for x in [CGFloat(76), 195, 314] {
                let spot = CGRect(x: x - size.width / 2, y: top, width: size.width, height: size.height)
                let covered = taken.reduce(0) { total, other in
                    let shared = spot.intersection(other)
                    return shared.isNull ? total : total + shared.width * shared.height
                }
                if covered < size.width * size.height * 0.12 {
                    return StickerPlacement(x: x, y: spot.midY, width: size.width, height: size.height, angle: angle)
                }
            }
        }
        return StickerPlacement(x: 76, y: bottom + size.height / 2, width: size.width, height: size.height, angle: angle)
    }
}

/// A sticker in the person's hand. Its center is on the screen, so the page can scroll underneath it.
struct HeldSticker {
    static let raise: CGFloat = 1.06

    let shot: CompletedShot
    let image: UIImage
    var center: CGPoint
    var size: CGSize
    var angle: Double
    var justPeeled = false
}

struct StickerPage<Item: View>: View {
    let placed: [CompletedShot]
    @ViewBuilder let item: (CompletedShot) -> Item

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(placed) { shot in
                if let place = shot.placement {
                    item(shot)
                        .frame(width: place.width, height: place.height)
                        .rotationEffect(.degrees(place.angle))
                        .position(place.center)
                        .zIndex(Double(place.order))
                }
            }
        }
        .frame(width: StickerPlacement.pageWidth, height: StickerPlacement.pageHeight(placed.compactMap(\.placement)), alignment: .topLeading)
    }
}

/// The person's page. Tapping a sticker picks it up, and a peeled one arrives already in hand.
struct StickerBoard<Header: View, Blank: View>: View {
    @Binding var held: HeldSticker?
    /// Still on its way here, so its old spot stays empty.
    var peeling: UUID?
    @ViewBuilder let header: Header
    @ViewBuilder let blank: Blank

    @EnvironmentObject private var store: ShootStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var images: [UUID: UIImage] = [:]
    @State private var frames = ScreenFrames()
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var lift: CGFloat = 0
    @State private var squash: CGFloat = 1
    @State private var landed: UUID?
    @State private var slaps = 0
    @State private var sticking = false
    @State private var roomBelow = false
    @State private var failed = false

    var body: some View {
        GeometryReader { screen in
            let area = screen.frame(in: .global)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header.padding(.horizontal, 20)
                    if store.placed.isEmpty, held == nil { blank }
                    StickerPage(placed: store.placed) { item($0) }
                        .frame(minHeight: 1, alignment: .top)
                        .tracked("page", in: frames)
                        .frame(maxWidth: .infinity)
                }
                .padding(.top, 22)
                .padding(.bottom, roomBelow ? area.height * 0.6 : 22)
            }
            .scrollPosition($scroll)
            .overlay(alignment: .topLeading) {
                if let held { inHand(held, area: area) }
            }
            .onChange(of: held?.shot.id) { _, id in
                sticking = false
                if id != nil { pickedUp(in: area) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let held { controls(held).transition(.opacity) }
        }
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 1), trigger: slaps)
        .task(id: store.placed.map(\.id)) {
            for shot in store.placed where images[shot.id] == nil {
                let cutout = await StickerRenderer.cutout(at: store.photoURL(for: shot))?.image
                guard !Task.isCancelled else { return }
                withAnimation(.poserFade) { images[shot.id] = cutout ?? store.photoThumbnail(for: shot) }
            }
        }
        .alert("Couldn’t update your page", isPresented: $failed) {
            Button("OK") {}
        } message: { Text("Your photo is still in Shots. Try again.") }
    }

    @ViewBuilder private func item(_ shot: CompletedShot) -> some View {
        if let image = images[shot.id], shot.id != held?.shot.id, shot.id != peeling {
            Button { pickUp(shot, image) } label: {
                Image(uiImage: image).resizable().interpolation(.high).scaledToFit().stickerShadow()
                    .contentShape(Ellipse())
            }
            .buttonStyle(.poser)
            .disabled(held != nil)
            .scaleEffect(landed == shot.id ? squash : 1)
            .accessibilityLabel("Sticker from \(shotDay(shot.createdAt))")
            .accessibilityHint("Picks it up to move, share or remove")
        }
    }

    private func inHand(_ held: HeldSticker, area: CGRect) -> some View {
        Image(uiImage: held.image).resizable().interpolation(.high)
            .frame(width: held.size.width, height: held.size.height)
            .shadow(color: .black.opacity(0.32 - 0.08 * lift), radius: 2.5 + 9 * lift, y: 3 + 15 * lift)
            .rotationEffect(.degrees(held.angle))
            .scaleEffect(1 + (HeldSticker.raise - 1) * lift)
            .scaleEffect(squash)
            .overlay {
                StickerTouch { move, zoom, turn in adjust(move, zoom, turn, in: area) }
                    .frame(width: max(200, held.size.width + 40), height: max(200, held.size.height + 40))
                    .allowsHitTesting(!sticking)
            }
            .position(x: held.center.x - area.minX, y: held.center.y - area.minY)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Your sticker")
            .accessibilityAction(named: "Move up") { adjust(CGSize(width: 0, height: -40), 1, 0, in: area) }
            .accessibilityAction(named: "Move down") { adjust(CGSize(width: 0, height: 40), 1, 0, in: area) }
            .accessibilityAction(named: "Move left") { adjust(CGSize(width: -40, height: 0), 1, 0, in: area) }
            .accessibilityAction(named: "Move right") { adjust(CGSize(width: 40, height: 0), 1, 0, in: area) }
            .accessibilityAction(named: "Bigger") { adjust(.zero, 1.2, 0, in: area) }
            .accessibilityAction(named: "Smaller") { adjust(.zero, 1 / 1.2, 0, in: area) }
    }

    private func controls(_ held: HeldSticker) -> some View {
        HStack(spacing: 12) {
            if held.shot.placement != nil {
                ReviewCircle("Remove from your page", symbol: "trash", size: 54) { remove(held.shot) }
            }
            FilledAction("Stick it", action: stick)
            ShareStickerCircle(image: held.image)
        }
        .disabled(sticking)
        .modifier(StickerBar())
    }

    private func adjust(_ move: CGSize, _ zoom: CGFloat, _ turn: Double, in area: CGRect) {
        guard var next = held, !sticking else { return }
        next.center.x = min(max(next.center.x + move.width, area.minX), area.maxX)
        next.center.y = min(max(next.center.y + move.height, area.minY), area.maxY)
        let longest = max(next.size.width, next.size.height, 1)
        let scale = min(max(longest * zoom, StickerPlacement.sides.lowerBound), StickerPlacement.sides.upperBound) / longest
        next.size = CGSize(width: next.size.width * scale, height: next.size.height * scale)
        next.angle += turn
        held = next
    }

    private func pickUp(_ shot: CompletedShot, _ image: UIImage) {
        guard held == nil, let place = shot.placement, let page = frames["page"] else { return }
        held = HeldSticker(shot: shot, image: image, center: CGPoint(x: page.minX + place.x, y: page.minY + place.y),
                           size: image.size.fitted(in: CGRect(origin: .zero, size: place.size)).size, angle: place.angle)
    }

    private func pickedUp(in area: CGRect) {
        roomBelow = true
        squash = 1
        guard var next = held, next.justPeeled else {
            lift = 0
            withAnimation(reduceMotion ? nil : .poserSlap) { lift = 1 }
            return
        }
        lift = 1
        next.justPeeled = false
        let place = next.shot.placement ?? .open(for: next.image.size, among: store.placed.compactMap(\.placement))
        let page = frames["page"] ?? CGRect(x: area.midX - StickerPlacement.pageWidth / 2, y: area.minY + 140, width: StickerPlacement.pageWidth, height: 0)
        let ahead = max(0, page.minY + place.y - area.midY)
        next.center = CGPoint(x: page.minX + place.x, y: page.minY + place.y - ahead)
        next.size = next.image.size.fitted(in: CGRect(origin: .zero, size: place.size)).size
        next.angle = place.angle
        withAnimation(reduceMotion ? nil : .poserFly) { held = next }
        guard ahead > 0 else { return }
        Task {
            // The room below has to be laid out before the page can scroll into it.
            try? await Task.sleep(for: .milliseconds(30))
            withAnimation(reduceMotion ? nil : .poserFly) { scroll.scrollTo(y: ahead) }
        }
    }

    private func stick() {
        guard var next = held, !sticking, let page = frames["page"] else { return }
        let place = StickerPlacement(x: next.center.x - page.minX, y: next.center.y - page.minY, width: next.size.width,
                                     height: next.size.height, angle: next.angle.remainder(dividingBy: 360)).onPage()
        sticking = true
        next.center = CGPoint(x: page.minX + place.x, y: page.minY + place.y)
        guard !reduceMotion else { return land(next, place) }
        withAnimation(.easeIn(duration: 0.12)) {
            held = next
            lift = 0
            squash = 0.94
        } completion: { land(next, place) }
    }

    private func land(_ sticker: HeldSticker, _ place: StickerPlacement) {
        do {
            try store.place(sticker.shot.id, at: place)
        } catch {
            sticking = false
            (lift, squash) = (1, 1)
            failed = true
            return
        }
        images[sticker.shot.id] = sticker.image
        landed = sticker.shot.id
        slaps += 1
        held = nil
        withAnimation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.45)) { squash = 1 }
        AccessibilityNotification.Announcement("Sticker added to your page").post()
    }

    private func remove(_ shot: CompletedShot) {
        do {
            try store.place(shot.id, at: nil)
            withAnimation(.poserFade) { held = nil }
        } catch { failed = true }
    }
}

/// Holds the buttons under the page, the same height whether a sticker is in hand or just stuck.
struct StickerBar: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
            .background(Color.poserPage)
    }
}

struct ShareStickerCircle: View {
    let image: UIImage
    @State private var data: Data?

    var body: some View {
        ShareLink(item: ShareImage(data: data ?? Data()), preview: SharePreview("Sticker", image: Image(uiImage: image))) {
            Icon(name: "share")
                .frame(width: 54, height: 54)
                .foregroundStyle(Color.poserInk)
                .background(Color.poserTile, in: Circle())
        }
        .buttonStyle(.poser)
        .disabled(data == nil)
        .accessibilityLabel("Share sticker")
        .task(id: image) {
            let image = image
            data = await Task.detached(priority: .userInitiated) { image.pngData() }.value
        }
    }
}

/// Person-shaped gaps, like a sticker sheet with everything peeled off.
struct StickerBlanks: View {
    let scale: CGFloat

    private static let blanks: [(pin: String, x: CGFloat, y: CGFloat, height: CGFloat, angle: Double)] = [
        ("1060668149757162760", 26, 0, 322, -2), ("1000573242233044334", 122, 18, 300, 0), ("1059964462312971609", 276, 0, 322, 2)
    ]

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Self.blanks, id: \.pin) { blank in
                if let image = ReferenceCatalog.byPin[blank.pin]?.sticker?.image {
                    Image(uiImage: image).resizable().renderingMode(.template).scaledToFit()
                        .foregroundStyle(Color.poserBlank)
                        .frame(height: blank.height * scale)
                        .rotationEffect(.degrees(blank.angle))
                        .offset(x: blank.x * scale, y: blank.y * scale)
                }
            }
        }
        .frame(width: 390 * scale, height: 326 * scale, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// One finger moves, two fingers move, resize and turn at once. Reports each change since the last.
private struct StickerTouch: UIViewRepresentable {
    let onChange: (CGSize, CGFloat, Double) -> Void

    func makeCoordinator() -> Hands { Hands() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isMultipleTouchEnabled = true
        let hands = context.coordinator
        for gesture in [UIPanGestureRecognizer(target: hands, action: #selector(Hands.pan)),
                        UIPinchGestureRecognizer(target: hands, action: #selector(Hands.pinch)),
                        UIRotationGestureRecognizer(target: hands, action: #selector(Hands.rotate))] {
            gesture.delegate = hands
            view.addGestureRecognizer(gesture)
        }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.onChange = onChange }

    final class Hands: NSObject, UIGestureRecognizerDelegate {
        var onChange: (CGSize, CGFloat, Double) -> Void = { _, _, _ in }

        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            let moved = gesture.translation(in: gesture.view?.window)
            gesture.setTranslation(.zero, in: gesture.view?.window)
            onChange(CGSize(width: moved.x, height: moved.y), 1, 0)
        }

        @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
            onChange(.zero, gesture.scale, 0)
            gesture.scale = 1
        }

        @objc func rotate(_ gesture: UIRotationGestureRecognizer) {
            onChange(.zero, 1, gesture.rotation * 180 / .pi)
            gesture.rotation = 0
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            gesture.view === other.view
        }
    }
}
