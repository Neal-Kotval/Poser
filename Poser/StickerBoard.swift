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

    /// The top sticker under a finger. Corners of a sticker are usually empty, so one touched in its middle wins.
    static func hit(_ point: CGPoint, among placed: [(id: UUID, place: StickerPlacement)]) -> UUID? {
        let found = placed.sorted { $0.place.order > $1.place.order }.map { one in
            let local = point.applying(CGAffineTransform(rotationAngle: -one.place.angle * .pi / 180)
                .translatedBy(x: -one.place.x, y: -one.place.y))
            return (one.id, abs(local.x) / max(one.place.width / 2, 22), abs(local.y) / max(one.place.height / 2, 22))
        }
        return (found.first { hypot($0.1, $0.2) <= 1 } ?? found.first { max($0.1, $0.2) <= 1 })?.0
    }

    /// The first few stickers are big enough to fill the page on their own.
    static func room(after count: Int) -> CGSize {
        switch count {
        case 0..<3: CGSize(width: 215, height: 340)
        case 3..<6: CGSize(width: 180, height: 290)
        default: CGSize(width: 150, height: 240)
        }
    }

    /// The highest spot with room for a new sticker. It may tuck under its neighbors a little.
    static func open(for image: CGSize, among placed: [StickerPlacement]) -> StickerPlacement {
        let room = room(after: placed.count)
        let size = image.fitted(in: CGRect(origin: .zero, size: room)).size
        let left = room.width / 2 + 1
        let taken = placed.map(\.frame)
        let bottom = taken.map(\.maxY).max() ?? 0
        let angle = [-4.0, 3, -2, 5][placed.count % 4]
        for top in stride(from: 0, to: bottom, by: 20) {
            for x in [left, pageWidth / 2, pageWidth - left] {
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
        return StickerPlacement(x: left, y: bottom + size.height / 2, width: size.width, height: size.height, angle: angle)
    }
}

/// The page while it is being arranged. Nothing is saved until the person is done.
struct PageDraft {
    static let raise: CGFloat = 1.06

    /// A sticker that was just peeled, where it is on the screen right now.
    struct Arrival {
        let id: UUID
        let image: UIImage
        let center: CGPoint
        let size: CGSize
        let angle: Double
    }

    var places: [UUID: StickerPlacement]
    var paper: PagePaper
    private(set) var selected: UUID?
    var arrival: Arrival?

    init(_ placed: [CompletedShot], paper: PagePaper, arrival: Arrival? = nil) {
        self.paper = paper
        places = Dictionary(uniqueKeysWithValues: placed.compactMap { shot in shot.placement.map { (shot.id, $0) } })
        self.arrival = arrival
    }

    /// The one that was touched last comes to the top.
    mutating func select(_ id: UUID?) {
        selected = id
        guard let id, let top = places.values.map(\.order).max(), let order = places[id]?.order,
              order < top || places.values.filter({ $0.order == top }).count > 1 else { return }
        places[id]?.order = top + 1
    }

    mutating func adjust(_ move: CGSize, _ zoom: CGFloat = 1, _ turn: Double = 0) {
        guard let selected, var place = places[selected] else { return }
        place.x = min(max(place.x + move.width, 0), StickerPlacement.pageWidth)
        place.y = max(place.y + move.height, 0)
        let longest = max(place.width, place.height, 1)
        let scale = min(max(longest * zoom, StickerPlacement.sides.lowerBound), StickerPlacement.sides.upperBound) / longest
        place.width *= scale
        place.height *= scale
        place.angle += turn
        places[selected] = place
    }

    mutating func settle() {
        guard let selected, let place = places[selected] else { return }
        places[selected] = place.onPage()
    }

    mutating func removeSelected() {
        if let selected { places[selected] = nil }
        selected = nil
    }
}

/// The trash that shows while a sticker is being dragged.
struct StickerBin: Equatable {
    /// How far above the trash a caught sticker hovers, so the finger doesn't cover it.
    static let hover: CGFloat = 78

    var center: CGPoint
    private(set) var isHolding = false

    init(center: CGPoint) { self.center = center }

    /// Letting go takes a longer move than catching, so a finger near the edge doesn't flicker between the two.
    mutating func follow(_ finger: CGPoint) {
        isHolding = hypot(finger.x - center.x, finger.y - center.y) < (isHolding ? 84 : 60)
    }
}

private struct BinCircle: View {
    let isHolding: Bool

    var body: some View {
        Icon(name: "trash", size: 24)
            .foregroundStyle(isHolding ? .white : Color.poserInk)
            .frame(width: 60, height: 60)
            .background(isHolding ? Color.poserDeleteFill : .poserTile, in: Circle())
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            .scaleEffect(isHolding ? 1.2 : 1)
    }
}

/// Shrinks a sticker and carries it over the trash. Only the pull animates, so the sticker still follows the finger exactly.
private struct BinPull: GeometryEffect {
    var pull: CGFloat
    let move: CGSize
    let scale: CGFloat

    var animatableData: CGFloat {
        get { pull }
        set { pull = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let scale = 1 + (scale - 1) * pull
        return ProjectionTransform(CGAffineTransform(translationX: size.width / 2 + move.width * pull, y: size.height / 2 + move.height * pull)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -size.width / 2, y: -size.height / 2))
    }
}

struct StickerPage<Item: View>: View {
    let placed: [CompletedShot]
    var bin: StickerBin?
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
            if let bin {
                BinCircle(isHolding: bin.isHolding)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                    .position(bin.center)
                    .zIndex(Double(placed.compactMap(\.placement?.order).max() ?? 0) - 0.5)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: StickerPlacement.pageWidth, height: StickerPlacement.pageHeight(placed.compactMap(\.placement)), alignment: .topLeading)
    }
}

/// The person's page. Tapping a sticker shows where it came from. Holding one starts arranging, and a peeled one arrives that way.
struct StickerBoard<Header: View, Blank: View>: View {
    @Binding var draft: PageDraft?
    let paperScroll: PaperScroll
    /// Still on its way here, so its old spot stays empty.
    var peeling: UUID?
    /// Without it, stickers can only be arranged.
    var onShoot: ((PoseChoice) -> Void)?
    var onSaved: () -> Void = {}
    @ViewBuilder let header: Header
    @ViewBuilder let blank: Blank

    @EnvironmentObject private var store: ShootStore
    @EnvironmentObject private var profile: UserProfileStore
    @Environment(\.pagePaper) private var paper
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var images: [UUID: UIImage] = [:]
    @State private var cutouts: [UUID: Sticker] = [:]
    @State private var frames = ScreenFrames()
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var pressed: UUID?
    @State private var opened: UUID?
    /// The open card, and any that are still sending their sticker back.
    @State private var cards: [UUID] = []
    @State private var away: Set<UUID> = []
    @State private var justBack: UUID?
    @State private var roomBelow: CGFloat = 0
    /// How far the page has scrolled itself, so a sticker on its way back lands on its spot.
    @State private var shift: CGFloat = 0
    @State private var squash: CGFloat = 1
    @State private var bin: StickerBin?
    @State private var landing: UUID?
    @State private var slaps = 0
    @State private var saving = false
    @State private var failed = false

    private var shown: [CompletedShot] {
        guard let draft else { return store.placed.filter { $0.id != peeling } }
        return store.shots.compactMap { shot in
            guard let place = draft.places[shot.id] else { return nil }
            var shot = shot
            shot.placement = place
            return shot
        }
    }

    var body: some View {
        GeometryReader { screen in
            let area = screen.frame(in: .global)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header.padding(.horizontal, 20)
                    if store.placed.isEmpty, draft == nil { blank }
                    StickerPage(placed: shown, bin: bin) { item($0) }
                        .frame(minHeight: draft == nil && roomBelow == 0 ? 1 : area.height, alignment: .top)
                        .overlay { touches(bottom: area.maxY + screen.safeAreaInsets.bottom) }
                        .tracked("page", in: frames)
                        .frame(maxWidth: .infinity)
                }
                .padding(.top, 22)
                .padding(.bottom, max(draft == nil ? 22 : area.height * 0.4, roomBelow))
                .tracked("content", in: frames)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { paperScroll.top = $0 }
            }
            .scrollPosition($scroll)
            .onChange(of: draft?.arrival?.id) { _, id in
                if id != nil { arrive(in: area) }
            }
            .onChange(of: draft == nil) { _, resting in if !resting { opened = nil } }
            .overlay(alignment: .bottom) { cardLayer(area) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if draft != nil {
                controls
                    .opacity(bin == nil ? 1 : 0)
                    .allowsHitTesting(bin == nil)
                    .transition(.opacity)
            }
        }
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 1), trigger: slaps)
        .sensoryFeedback(.impact(weight: .light), trigger: draft?.selected) { _, now in now != nil }
        .sensoryFeedback(.impact(weight: .medium), trigger: bin?.isHolding == true) { _, holding in holding }
        .task(id: store.placed.map(\.id)) {
            for shot in store.placed where images[shot.id] == nil {
                let cutout = await StickerRenderer.cutout(at: store.stickerURL(for: shot))
                guard !Task.isCancelled else { return }
                cutouts[shot.id] = cutout
                withAnimation(.poserFade) { images[shot.id] = cutout?.image ?? store.photoThumbnail(for: shot) }
            }
        }
        .alert("Couldn’t update your page", isPresented: $failed) {
            Button("OK") {}
        } message: { Text("Your photos are still in Shots. Try again.") }
    }

    @ViewBuilder private func item(_ shot: CompletedShot) -> some View {
        if let image = images[shot.id], let place = shot.placement {
            let lifted = draft?.selected == shot.id
            let width = image.size.fitted(in: CGRect(origin: .zero, size: place.size)).width
            let gone = away.contains(shot.id)
            StickerArt(image: image, width: width).scaledToFit()
                .shadow(color: .black.opacity(lifted ? 0.24 : 0.32), radius: lifted ? 11.5 : 2.5, y: lifted ? 18 : 3)
                .scaleEffect(lifted ? PageDraft.raise : pressed == shot.id ? 0.96 : 1)
                .scaleEffect(landing == shot.id ? squash : 1)
                .modifier(binPull(lifted ? place : nil))
                .opacity(gone ? 0 : opened == nil || opened == shot.id || justBack == shot.id ? 1 : 0.3)
                .animation(gone ? nil : .poserFade, value: opened)
                .background {
                    if gone { StickerArt(image: image, width: width, template: true).scaledToFit().foregroundStyle(paper.blank) }
                }
                .transition(.opacity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Sticker from \(shotDay(shot.createdAt))")
                .accessibilityAddTraits(lifted ? [.isButton, .isSelected] : .isButton)
                .accessibilityHint(draft == nil ? "Shows the photo and pose" : "Selects it")
                .accessibilityAction { if draft == nil { open(shot.id) } else { select(shot.id) } }
                .accessibilityActions {
                    if draft == nil {
                        Button("Arrange") { arrange(shot.id) }
                    } else {
                        ForEach(Self.steps, id: \.name) { step in
                            Button(step.name) {
                                select(shot.id)
                                draft?.adjust(step.move, step.zoom, step.turn)
                                draft?.settle()
                            }
                        }
                        Button("Remove from your page") {
                            select(shot.id)
                            removeSelected()
                        }
                    }
                }
        }
    }

    private static var steps: [(name: String, move: CGSize, zoom: CGFloat, turn: Double)] {
        [("Move up", CGSize(width: 0, height: -40), 1, 0), ("Move down", CGSize(width: 0, height: 40), 1, 0),
         ("Move left", CGSize(width: -40, height: 0), 1, 0), ("Move right", CGSize(width: 40, height: 0), 1, 0),
         ("Bigger", .zero, 1.2, 0), ("Smaller", .zero, 1 / 1.2, 0), ("Turn left", .zero, 1, -10), ("Turn right", .zero, 1, 10)]
    }

    private func binPull(_ place: StickerPlacement?) -> BinPull {
        guard let bin, let place else { return BinPull(pull: 0, move: .zero, scale: 1) }
        // The page turns the sticker after this, so the way to the trash is turned back first.
        let way = CGPoint(x: bin.center.x - place.x, y: bin.center.y - StickerBin.hover - place.y)
            .applying(CGAffineTransform(rotationAngle: -place.angle * .pi / 180))
        return BinPull(pull: bin.isHolding ? 1 : 0, move: CGSize(width: way.x, height: way.y), scale: 84 / max(place.width, place.height, 84))
    }

    private func removeSelected() {
        guard !saving else { return }
        withAnimation(.poserFade) { draft?.removeSelected() }
        AccessibilityNotification.Announcement("Sticker removed").post()
    }

    /// The trash takes the place of the buttons, near the bottom of the screen.
    private func drag(to finger: CGPoint, bottom: CGFloat) {
        guard !saving, draft?.selected != nil, let page = frames["page"] else { return }
        let center = CGPoint(x: StickerPlacement.pageWidth / 2, y: bottom - 76 - page.minY)
        var next = bin ?? StickerBin(center: center)
        next.center = center
        next.follow(finger)
        guard next != bin else { return }
        withAnimation(reduceMotion ? .poserFade : .poserSlap) { bin = next }
    }

    private func drop(completed: Bool) {
        let caught = completed && bin?.isHolding == true
        if caught { removeSelected() }
        withAnimation(reduceMotion ? .poserFade : .poserSlap) {
            bin = nil
            if !caught { draft?.settle() }
        }
    }

    private func touches(bottom: CGFloat) -> some View {
        PageTouch(arranging: draft != nil, tapsAnywhere: draft != nil || opened != nil) { point in
            StickerPlacement.hit(point, among: shown.compactMap { shot in shot.placement.map { (shot.id, $0) } })
        } onPress: { id in
            withAnimation(.poserPress) { pressed = id }
        } onTap: { id in
            if draft != nil { select(id) } else { open(id == opened ? nil : id) }
        } onHold: { id in
            arrange(id)
        } onSelect: { id in
            select(id)
        } onChange: { move, zoom, turn in
            if !saving { draft?.adjust(move, zoom, turn) }
        } onDrag: { finger in
            drag(to: finger, bottom: bottom)
        } onEnd: { completed in
            drop(completed: completed)
        }
        .allowsHitTesting(!saving && draft?.arrival == nil)
        .accessibilityHidden(true)
    }

    private func cardLayer(_ area: CGRect) -> some View {
        ZStack(alignment: .bottom) {
            ForEach(cards, id: \.self) { id in
                if let shot = store.placed.first(where: { $0.id == id }), let image = images[id], let onShoot {
                    StickerCard(shot: shot, image: image, cutout: cutouts[id], isActive: opened == id,
                                slides: opened == nil || cards.count == 1, width: min(area.width - 24, 420), shift: shift) {
                        home(of: id, image)
                    } onReady: { height in
                        if cutouts[id] != nil { away.insert(id) }
                        reveal(id, above: height, in: area)
                    } onClose: {
                        open(nil)
                    } onGone: {
                        guard opened != id else { return }
                        cards.removeAll { $0 == id }
                        away.remove(id)
                        justBack = id
                        Task {
                            try? await Task.sleep(for: .milliseconds(20))
                            withAnimation(.poserFade) { if justBack == id { justBack = nil } }
                        }
                    } onShoot: { pose in
                        onShoot(pose)
                    }
                    .zIndex(opened == id ? 1 : 0)
                }
            }
        }
        .padding(.bottom, 4)
        .environment(\.pagePaper, .plain)
    }

    private func open(_ id: UUID?) {
        guard onShoot != nil else { return }
        pressed = nil
        opened = id
        if let id, !cards.contains(id) { cards.append(id) }
    }

    private func home(of id: UUID, _ image: UIImage) -> StickerCard.Home? {
        guard let page = frames["page"], let place = store.placed.first(where: { $0.id == id })?.placement else { return nil }
        return .init(center: CGPoint(x: page.minX + place.x, y: page.minY + place.y),
                     size: image.size.fitted(in: CGRect(origin: .zero, size: place.size)).size, angle: place.angle)
    }

    /// Scrolls just enough to keep the empty spot clear of the card.
    private func reveal(_ id: UUID, above card: CGFloat, in area: CGRect) {
        roomBelow = max(roomBelow, card + 26)
        guard let page = frames["page"], let content = frames["content"],
              let spot = store.placed.first(where: { $0.id == id })?.placement?.frame.offsetBy(dx: 0, dy: page.minY) else { return }
        let top = area.minY + 16, bottom = area.maxY - card - 24
        guard spot.minY < top || spot.maxY > bottom else { return }
        let move = spot.height > bottom - top ? spot.midY - (top + bottom) / 2 : spot.maxY > bottom ? spot.maxY - bottom : spot.minY - top
        Task {
            // The room for the card has to be laid out before the page can scroll into it.
            try? await Task.sleep(for: .milliseconds(30))
            let now = area.minY - content.minY, next = max(0, now + move)
            withAnimation(reduceMotion ? nil : .poserFly) {
                scroll.scrollTo(y: next)
                shift += next - now
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 14) {
            if onShoot != nil, let draft {
                PaperPicker(picked: draft.paper) { paper in
                    withAnimation(.poserFade) { self.draft?.paper = paper }
                }
            }
            HStack(spacing: 12) {
                if let id = draft?.selected, let image = images[id] {
                    FilledAction("Done", action: save)
                    ShareStickerCircle(image: image).id(id)
                        .transition(.opacity)
                } else {
                    FilledAction("Done", action: save)
                }
            }
        }
        .disabled(saving)
        .modifier(StickerBar(paper: paper, scroll: paperScroll))
    }

    private func arrange(_ id: UUID?) {
        guard draft == nil else { return }
        withAnimation(reduceMotion ? .poserFade : .poserSlap) {
            pressed = nil
            draft = PageDraft(store.placed, paper: profile.paper)
            draft?.select(id)
        }
    }

    private func select(_ id: UUID?) {
        guard !saving, draft?.selected != id else { return }
        withAnimation(reduceMotion ? .poserFade : .poserSlap) { draft?.select(id) }
    }

    private func arrive(in area: CGRect) {
        guard var next = draft, let new = next.arrival else { return }
        images[new.id] = new.image
        var end = next.places[new.id] ?? .open(for: new.image.size, among: Array(next.places.values))
        let page = frames["page"] ?? CGRect(x: area.midX - StickerPlacement.pageWidth / 2, y: area.minY + 140, width: StickerPlacement.pageWidth, height: 0)
        next.places[new.id] = StickerPlacement(x: new.center.x - page.minX, y: new.center.y - page.minY,
                                               width: new.size.width, height: new.size.height, angle: new.angle, order: end.order)
        next.select(new.id)
        end.order = next.places[new.id]?.order ?? 0
        withoutSlide { draft = next }
        let ahead = max(0, page.minY + end.y - area.midY)
        Task {
            // It has to be drawn where the peel left it before it can fly from there.
            try? await Task.sleep(for: .milliseconds(30))
            withAnimation(reduceMotion ? nil : .poserFly) {
                draft?.places[new.id] = end
                draft?.arrival = nil
                if ahead > 0 { scroll.scrollTo(y: ahead) }
            }
        }
    }

    private func save() {
        guard let draft, !saving else { return }
        saving = true
        guard let id = draft.selected, !reduceMotion else { return land(draft) }
        landing = id
        withAnimation(.easeIn(duration: 0.12)) {
            self.draft?.select(nil)
            squash = 0.94
        } completion: { land(draft) }
    }

    private func land(_ page: PageDraft) {
        defer { saving = false }
        do {
            try store.arrange(page.places)
            try profile.use(page.paper)
        } catch {
            draft = page
            squash = 1
            failed = true
            return
        }
        slaps += 1
        withAnimation(.poserFade) { draft = nil }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.45)) { squash = 1 }
        AccessibilityNotification.Announcement("Page saved").post()
        onSaved()
    }
}

/// Where a sticker came from, small enough to leave the page in view. The sticker flies into its photo, and back when it closes.
struct StickerCard: View {
    struct Home {
        let center: CGPoint
        let size: CGSize
        let angle: Double
    }

    let shot: CompletedShot
    let image: UIImage
    let cutout: Sticker?
    let isActive: Bool
    /// One card replacing another fades in place instead of sliding.
    let slides: Bool
    let width: CGFloat
    let shift: CGFloat
    let home: () -> Home?
    let onReady: (CGFloat) -> Void
    let onClose: () -> Void
    let onGone: () -> Void
    let onShoot: (PoseChoice) -> Void

    @EnvironmentObject private var store: ShootStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var photo: UIImage?
    @State private var frame: CGRect?
    @State private var start: Home?
    @State private var startShift: CGFloat = 0
    @State private var open = false
    /// The photo has its own copy, cut off at its edge, that takes over once the flight is done.
    @State private var landed = false
    @State private var big = false
    @State private var pull: CGFloat = 0
    @GestureState private var touching = false
    @State private var failed = false

    private static let inset: CGFloat = 12

    private var slot: CGSize {
        guard big else { return CGSize(width: 150, height: 200) }
        let side = width - Self.inset * 2
        return CGSize(width: side, height: min(side * 4 / 3, 380))
    }

    /// Zooms in on the person as far as the whole sticker still fits.
    static func spots(_ sticker: Sticker, in slot: CGSize) -> (photo: CGRect, sticker: CGRect) {
        let fill = max(slot.width / sticker.source.width, slot.height / sticker.source.height)
        let fit = min(slot.width / sticker.frame.width, slot.height / sticker.frame.height) * 0.96
        let scale = max(fill, min(fit, fill * 1.8))
        let size = CGSize(width: sticker.source.width * scale, height: sticker.source.height * scale)
        let x = min(0, max(slot.width - size.width, slot.width / 2 - sticker.frame.midX * scale))
        let y = min(0, max(slot.height - size.height, slot.height / 2 - sticker.frame.midY * scale))
        return (CGRect(origin: CGPoint(x: x, y: y), size: size),
                CGRect(x: x + sticker.frame.minX * scale, y: y + sticker.frame.minY * scale,
                       width: sticker.frame.width * scale, height: sticker.frame.height * scale))
    }

    private var takes: String? {
        let pose = store.outings.lazy.flatMap(\.poses).first { $0.takes.contains { $0.id == shot.id } }
        guard let pose, pose.takes.count > 1 else { return nil }
        return switch pose.badge(for: shot) {
        case .best: "Best of \(pose.takes.count) takes"
        case .closest: "Closest of \(pose.takes.count) takes"
        case nil: "1 of \(pose.takes.count) takes"
        }
    }

    private func land() {
        withAnimation(motion, completionCriteria: .removed) { open = true } completion: { if isActive, open { landed = true } }
    }

    private var motion: Animation { reduceMotion ? .poserFade : .poserFly }

    private var drop: CGFloat { open || reduceMotion || !slides ? pull : (frame?.height ?? 240) + 80 }

    var body: some View {
        content
            .offset(y: drop)
            .opacity(open ? 1 : slides && !reduceMotion && frame != nil ? 1 : 0)
            .overlay(alignment: .topLeading) { flyer }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { now in
                let first = frame == nil
                frame = now
                guard first else { return }
                (start, startShift) = (home(), shift)
                onReady(now.height)
                Task {
                    // It has to be drawn on the page once before it can fly from there.
                    try? await Task.sleep(for: .milliseconds(20))
                    if isActive { land() }
                }
            }
            .onChange(of: isActive) { _, active in
                guard !active else { return land() }
                landed = false
                (start, startShift) = (home(), shift)
                withAnimation(motion) {
                    open = false
                    pull = 0
                } completion: {
                    if !isActive { onGone() }
                }
            }
            .highPriorityGesture(DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .updating($touching) { _, touching, _ in touching = true }
                .onChanged { pull = max(0, $0.translation.height) }
                .onEnded { value in
                    if value.translation.height > 40 || value.predictedEndTranslation.height > 110 { onClose() }
                    else { withAnimation(.poserRise) { pull = 0 } }
                })
            .onChange(of: touching) { _, touching in
                // A cancelled drag never ends on its own.
                if !touching, pull > 0, isActive { withAnimation(.poserRise) { pull = 0 } }
            }
            .allowsHitTesting(isActive)
            .accessibilityElement(children: .contain)
            .accessibilityAction(.escape, onClose)
            .task {
                let url = store.photoURL(for: shot)
                photo = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: url.path)?.preparingForDisplay() }.value
            }
            .alert("Couldn’t open this pose", isPresented: $failed) {
                Button("OK") {}
            } message: { Text("Its photo is missing.") }
    }

    /// Only moved and scaled, never laid out again, so the flight keeps up with a 120 Hz screen.
    @ViewBuilder private var flyer: some View {
        if let cutout, let frame, let start, !reduceMotion {
            let seat = Self.spots(cutout, in: slot).sticker.offsetBy(dx: Self.inset, dy: Self.inset)
            StickerMorph(image: image, from: start.size.width, to: seat.width, arrived: open)
                .shadow(color: .black.opacity(open ? 0 : 0.32), radius: 2.5, y: 3)
                .frame(width: start.size.width, height: start.size.height)
                .scaleEffect(open ? seat.width / start.size.width : 1)
                .rotationEffect(.degrees(open ? 0 : start.angle))
                .offset(x: open ? seat.midX : start.center.x - frame.minX, y: open ? seat.midY + pull : start.center.y - frame.minY - shift + startShift)
                .offset(x: -start.size.width / 2, y: -start.size.height / 2)
                .mask(alignment: .topLeading) {
                    PhotoWindow(progress: open ? 1 : 0)
                        .frame(width: slot.width, height: slot.height)
                        .offset(x: Self.inset, y: Self.inset + drop)
                }
                .opacity(landed ? 0 : 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var content: some View {
        let stacked = big || textSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            Button { withAnimation(reduceMotion ? .poserFade : .poserRise) { big.toggle() } } label: {
                Color.poserTile
                    .overlay(alignment: .topLeading) {
                        ZStack(alignment: .topLeading) {
                            if let picture = photo ?? store.photoThumbnail(for: shot) {
                                let spot = cutout.map { Self.spots($0, in: slot).photo } ?? CGRect(origin: .zero, size: slot)
                                Image(uiImage: picture).resizable().scaledToFill()
                                    .frame(width: spot.width, height: spot.height)
                                    .offset(x: spot.minX, y: spot.minY)
                            }
                            if let cutout {
                                let spot = Self.spots(cutout, in: slot).sticker
                                StickerArt(image: image, width: spot.width)
                                    .frame(width: spot.width, height: spot.height)
                                    .offset(x: spot.minX, y: spot.minY)
                                    .opacity(landed || reduceMotion ? 1 : 0)
                            }
                        }
                    }
                    .frame(width: slot.width, height: slot.height)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(big ? "Make the photo smaller" : "Make the photo bigger")
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(shotDay(shot.createdAt)).font(.poser(22, .semibold)).tracking(-0.4)
                            .accessibilityAddTraits(.isHeader)
                        Text(shot.createdAt.formatted(date: .omitted, time: .shortened))
                            .font(.poser(15)).foregroundStyle(Color.poserSecondary)
                        if let takes { Text(takes).font(.poser(15)).foregroundStyle(Color.poserSecondary) }
                    }
                    .lineLimit(2).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let reference = store.referenceThumbnail(for: shot) {
                        StickerView(image: reference, asset: ReferenceCatalog.asset(id: shot.poseID))
                            .frame(width: 52, height: 84)
                            .rotationEffect(.degrees(4))
                    }
                }
                if !stacked { Spacer(minLength: 0) }
                HStack(spacing: 8) {
                    FilledAction("Try this pose") {
                        guard let pose = store.reference(for: shot) else { return failed = true }
                        onShoot(PoseChoice(id: shot.poseID, image: pose, pair: shot.pair))
                    }
                    .minimumScaleFactor(0.8)
                    ShareStickerCircle(image: image)
                }
            }
            .padding(.top, stacked ? 0 : 6)
            .padding(.horizontal, stacked ? 4 : 0)
            .frame(maxHeight: stacked ? nil : slot.height)
        }
        .padding(Self.inset)
        .frame(width: width, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 32).fill(Color.poserSheet)
                .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
        }
    }
}

/// Wide open while a sticker is in the air, and closed to the photo's edge before it settles.
private struct PhotoWindow: Shape {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let room = 1000 * max(0, 1 - progress / 0.95)
        return Path(roundedRect: rect.insetBy(dx: -room, dy: -room), cornerRadius: 20, style: .continuous)
    }
}

/// Holds the buttons under the page, the same height whether a sticker is in hand or just stuck.
struct StickerBar: ViewModifier {
    var paper = PagePaper.plain
    var scroll: PaperScroll?

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
            .background { PaperSheet(paper: paper, scroll: scroll).ignoresSafeArea(edges: .bottom) }
    }
}

struct ShareStickerCircle: View {
    let image: UIImage
    @Environment(\.pagePaper) private var paper
    @State private var data: Data?

    var body: some View {
        ShareLink(item: ShareImage(data: data ?? Data()), preview: SharePreview("Sticker", image: Image(uiImage: image))) {
            Icon(name: "share")
                .frame(width: 54, height: 54)
                .foregroundStyle(Color.poserInk)
                .background(paper.tile, in: Circle())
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
    @Environment(\.pagePaper) private var paper

    private static let blanks: [(pin: String, x: CGFloat, y: CGFloat, height: CGFloat, angle: Double)] = [
        ("4cf36109-cbca-422e-b03f-cc74e92fec10", 26, 0, 322, -2), ("50d5b10a-df5e-4fb6-bd88-88b615f962e8", 122, 18, 300, 0), ("167cfdd2-cc29-4fab-a46d-16d97d25e4b4", 276, 0, 322, 2)
    ]

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Self.blanks, id: \.pin) { blank in
                if let image = ReferenceCatalog.byPin[blank.pin]?.sticker?.image {
                    StickerArt(image: image, template: true).scaledToFit()
                        .foregroundStyle(paper.blank)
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
struct StickerTouch: UIViewRepresentable {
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

/// One layer over the whole page, so a finger always gets the sticker it is on and empty space still scrolls.
/// While arranging, two fingers anywhere resize and turn the sticker under them, or the selected one.
private struct PageTouch: UIViewRepresentable {
    let arranging: Bool
    let tapsAnywhere: Bool
    let hit: (CGPoint) -> UUID?
    let onPress: (UUID?) -> Void
    let onTap: (UUID?) -> Void
    let onHold: (UUID) -> Void
    let onSelect: (UUID) -> Void
    let onChange: (CGSize, CGFloat, Double) -> Void
    let onDrag: (CGPoint) -> Void
    /// False when the system cut the touch short.
    let onEnd: (Bool) -> Void

    func makeCoordinator() -> Hands { Hands(self) }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.isMultipleTouchEnabled = true
        let hands = context.coordinator
        view.onPress = { [weak hands] point in
            guard let hands, !hands.page.arranging else { return }
            hands.page.onPress(point.flatMap(hands.page.hit))
        }
        hands.hold.minimumPressDuration = 0.35
        for gesture in [hands.tap, hands.hold, hands.pan, hands.pinch, hands.turn] {
            gesture.delegate = hands
            view.addGestureRecognizer(gesture)
        }
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        context.coordinator.page = self
        view.scroller?.panGestureRecognizer.maximumNumberOfTouches = arranging ? 1 : .max
    }

    final class Surface: UIView {
        var onPress: (CGPoint?) -> Void = { _ in }

        var scroller: UIScrollView? {
            sequence(first: superview, next: { $0?.superview }).lazy.compactMap { $0 as? UIScrollView }.first
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { onPress(touches.first?.location(in: self)) }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { onPress(nil) }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { onPress(nil) }
    }

    @MainActor final class Hands: NSObject, UIGestureRecognizerDelegate {
        var page: PageTouch
        private(set) lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        private(set) lazy var hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
        private(set) lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        private(set) lazy var pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
        private(set) lazy var turn = UIRotationGestureRecognizer(target: self, action: #selector(turned))
        private var grabbed: UUID?
        private var last = CGPoint.zero
        private var active: Set<UIGestureRecognizer> = []

        init(_ page: PageTouch) { self.page = page }

        @objc private func tapped() { page.onTap(page.hit(tap.location(in: tap.view))) }

        @objc private func held() {
            let point = hold.location(in: hold.view?.window)
            if hold.state == .began {
                guard let id = page.hit(hold.location(in: hold.view)) else { return }
                page.onHold(id)
            } else if hold.state == .changed {
                page.onChange(CGSize(width: point.x - last.x, height: point.y - last.y), 1, 0)
                page.onDrag(hold.location(in: hold.view))
            } else {
                page.onEnd(hold.state == .ended)
            }
            last = point
        }

        @objc private func panned() {
            if pan.state == .began, let grabbed { page.onSelect(grabbed) }
            let moved = pan.translation(in: pan.view?.window)
            pan.setTranslation(.zero, in: pan.view?.window)
            page.onChange(CGSize(width: moved.x, height: moved.y), 1, 0)
            if pan.state == .began || pan.state == .changed { page.onDrag(pan.location(in: pan.view)) }
            track(pan)
        }

        @objc private func pinched() {
            grab(with: pinch)
            page.onChange(.zero, pinch.scale, 0)
            pinch.scale = 1
            track(pinch)
        }

        @objc private func turned() {
            grab(with: turn)
            page.onChange(.zero, 1, turn.rotation * 180 / .pi)
            turn.rotation = 0
            track(turn)
        }

        /// The first of the gestures to start decides which sticker they all work on.
        private func grab(with gesture: UIGestureRecognizer) {
            guard gesture.state == .began, active.isEmpty, gesture.numberOfTouches > 0 else { return }
            let points = [gesture.location(in: gesture.view)] + (0..<gesture.numberOfTouches).map { gesture.location(ofTouch: $0, in: gesture.view) }
            if let id = points.lazy.compactMap(page.hit).first { page.onSelect(id) }
        }

        private func track(_ gesture: UIGestureRecognizer) {
            switch gesture.state {
            case .began, .changed: active.insert(gesture)
            default:
                active.remove(gesture)
                if active.isEmpty { page.onEnd(gesture.state == .ended) }
            }
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            switch gesture {
            case tap: return page.tapsAnywhere || page.hit(touch.location(in: gesture.view)) != nil
            case hold: return !page.arranging && page.hit(touch.location(in: gesture.view)) != nil
            case pan:
                guard page.arranging else { return false }
                if gesture.numberOfTouches > 0 { return true }
                grabbed = page.hit(touch.location(in: gesture.view))
                return grabbed != nil
            default: return page.arranging
            }
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            let moves: Set<UIGestureRecognizer> = [pan, pinch, turn]
            return moves.contains(gesture) && moves.contains(other)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            gesture === pan && other.view is UIScrollView
        }
    }
}
