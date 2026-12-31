import CoreImage
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import Vision

struct ShotsView: View {
    let transition: Namespace.ID
    let onOpen: (CompletedShot) -> Void
    let onPeel: (CompletedShot) -> Void
    /// Says whether the takes are gone.
    let onDelete: (Set<UUID>) -> Bool
    let onProfile: () -> Void
    let onBrowse: () -> Void

    @EnvironmentObject private var store: ShootStore
    @EnvironmentObject private var profile: UserProfileStore
    @EnvironmentObject private var accounts: AccountStore
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var loggingIn = false

    var body: some View {
        let days = store.outings
        VStack(spacing: 0) {
            header(days)
            GeometryReader { geometry in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        if days.isEmpty {
                            emptyShots(width: geometry.size.width)
                        } else {
                            // Bigger text needs the whole width for a date.
                            ForEach(ShotRows.shelves(days, sharing: textSize <= .large) { $0.poses.count }, id: \.[0].id) { days in
                                shelf(days)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 22)
                    .frame(maxWidth: 650)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !selection.isEmpty {
                FilledAction("Delete \(takeLabel(selection.count))", fill: .poserDeleteFill) { delete(selection) }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                    .transition(.bar(reduceMotion))
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
        .background(Color.poserPage)
        .foregroundStyle(Color.poserInk)
        .fullScreenCover(isPresented: $loggingIn) { AccountCover(loggingIn: true) }
    }

    /// Stays put while the photos scroll, so "Cancel" is always in reach.
    private func header(_ days: [ShotOuting]) -> some View {
        HStack(spacing: 0) {
            Text(selecting ? "\(days.flatMap(\.poses).filter { selection.contains($0.best.id) }.count) selected" : "Shots")
                .font(.poser(34, .bold)).tracking(-0.7)
                .lineLimit(1).minimumScaleFactor(0.4)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if !days.isEmpty {
                TextAction(selecting ? "Cancel" : "Select") {
                    withAnimation(.poserFade) {
                        selecting.toggle()
                        selection = []
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.4)
                .padding(.trailing, selecting ? 0 : 12)
            }
            if !selecting {
                Button(action: onProfile) {
                    ProfileAvatar(profile, size: 46)
                }
                .buttonStyle(.poser)
                .accessibilityLabel("Profile")
            }
        }
        .frame(minHeight: 46)
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 12)
        .frame(maxWidth: 650)
    }

    private func toggle(_ pose: ShotPose) {
        let takes = Set(pose.takes.map(\.id))
        withAnimation(reduceMotion ? .poserFade : .poserRise) {
            if selection.isSuperset(of: takes) { selection.subtract(takes) } else { selection.formUnion(takes) }
        }
    }

    private func delete(_ takes: Set<UUID>) {
        guard onDelete(takes) else { return }
        withAnimation(.poserFade) {
            selecting = false
            selection = []
        }
    }

    private func shelf(_ days: [ShotOuting]) -> some View {
        DayShelf(days: days.map(\.poses.count)) {
            ForEach(days) { day in
                Text(shotDay(day.date)).font(.poser(17, .semibold))
                    .lineLimit(textSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(day.poses.enumerated()), id: \.element.id) { index, pose in
                    ShotCover(pose: pose, shape: ShotRows.shape(index, of: day.poses.count),
                              transition: transition, picked: selecting ? selection.contains(pose.best.id) : nil,
                              onOpen: { selecting ? toggle(pose) : onOpen($0) }, onPeel: onPeel, onDelete: { delete(Set(pose.takes.map(\.id))) })
                        .id(pose.best.id)
                }
            }
        }
    }

    private func emptyShots(width: CGFloat) -> some View {
        let hidden = accounts.offered && accounts.hidden == .shots
        // Smaller when there are two buttons, so both fit on a small phone.
        let scale = min(width, 540) / 390 * (hidden ? 0.62 : 1)
        return VStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                StickerBlanks(scale: scale)
                PigeonView(.wave, height: 158 * scale)
                    .offset(x: 122 * scale, y: 280 * scale)
            }
            .frame(width: 390 * scale, height: 450 * scale, alignment: .topLeading)
            .accessibilityHidden(true)
            Text(hidden ? "No shots here" : "No shots yet").font(.poser(34, .bold)).tracking(-0.7)
                .accessibilityAddTraits(.isHeader)
            Text(hidden ? "Your shots are in your account." : "Your photos show up here, grouped by day.")
                .font(.poser(17)).foregroundStyle(Color.poserSecondary)
            VStack(spacing: 4) {
                if hidden { FilledAction("Log in") { loggingIn = true } }
                FilledAction("Pick a pose", quiet: hidden, action: onBrowse)
            }
            .padding(.top, 12).padding(.horizontal, 20)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, -20)
        .padding(.top, 4)
    }

}

/// Lays photos out in blocks where every photo is one size. Shots fits three across, and a day's takes two, so they're easier to compare.
enum ShotRows {

    /// Puts short days next to each other while they fit.
    static func shelves<Day>(_ days: [Day], sharing: Bool = true, across: Int = 3, count: (Day) -> Int) -> [[Day]] {
        var shelves: [[Day]] = []
        var used = across
        for day in days {
            if sharing, used + count(day) <= across {
                shelves[shelves.count - 1].append(day)
            } else {
                shelves.append([day])
                used = 0
            }
            used += count(day)
        }
        return shelves
    }

    /// Where each day's photos go on a shelf. Whole points only. iOS rounds a held photo to whole points, so any other size changes as it lands.
    static func shelf(_ days: [Int], width: CGFloat, across: Int = 3, gap: CGFloat = 2, between: CGFloat = 10) -> [[CGRect]] {
        let width = width.rounded(.down)
        let column = (width - between * CGFloat(across - 1)) / CGFloat(across)
        let height = (width / CGFloat(across) / aspect(across)).rounded()
        var start = 0
        return days.map { count in
            let columns = min(count, across)
            let left = (CGFloat(start) * (column + between)).rounded()
            let right = (CGFloat(start + columns) * (column + between) - between).rounded()
            let room = right - left - gap * CGFloat(columns - 1)
            start += columns
            return (0..<count).map { index in
                let place = CGFloat(index % across), row = CGFloat(index / across)
                let x = (room * place / CGFloat(columns)).rounded(), end = (room * (place + 1) / CGFloat(columns)).rounded()
                return CGRect(x: left + x + gap * place, y: row * (height + gap), width: end - x, height: height)
            }
        }
    }

    /// Rounds the outside corners of a day, including where its last row stops short.
    static func shape(_ index: Int, of count: Int, across: Int = 3) -> UnevenRoundedRectangle {
        let endsRow = index % across == across - 1
        return UnevenRoundedRectangle(topLeadingRadius: index == 0 ? 20 : 0,
                                      bottomLeadingRadius: index == (count - 1) / across * across ? 20 : 0,
                                      bottomTrailingRadius: index == count - 1 || endsRow && index + across >= count ? 20 : 0,
                                      topTrailingRadius: index == min(count, across) - 1 ? 20 : 0)
    }

    static func aspect(_ across: Int) -> CGFloat { across == 2 ? 0.8 : 0.76 }
}

/// Days side by side, each with its name over its photos. A pose's takes are a shelf of their own.
private struct DayShelf: Layout {
    let days: [Int]
    var across = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 362
        let photos = frames(width)
        return CGSize(width: width, height: top(subviews, photos, width) + (photos.joined().map(\.maxY).max() ?? 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let photos = frames(bounds.width)
        let top = top(subviews, photos, bounds.width)
        var next = 0
        for day in photos {
            subviews[next].place(at: CGPoint(x: bounds.minX + day[0].minX, y: bounds.minY), proposal: ProposedViewSize(width: room(day, bounds.width), height: nil))
            for (index, frame) in day.enumerated() {
                subviews[next + 1 + index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + top + frame.minY), proposal: ProposedViewSize(frame.size))
            }
            next += day.count + 1
        }
    }

    private func frames(_ width: CGFloat) -> [[CGRect]] {
        ShotRows.shelf(days, width: width, across: across, between: across == 2 ? 2 : 10)
    }

    /// A day alone on its shelf can use the whole width for its name.
    private func room(_ day: [CGRect], _ width: CGFloat) -> CGFloat { days.count == 1 ? width : (day.map(\.maxX).max() ?? 0) - day[0].minX }

    private func top(_ subviews: Subviews, _ photos: [[CGRect]], _ width: CGFloat) -> CGFloat {
        var next = 0, height: CGFloat = 0
        for day in photos {
            height = max(height, subviews[next].sizeThatFits(ProposedViewSize(width: room(day, width), height: nil)).height)
            next += day.count + 1
        }
        return height.rounded(.up) + 9
    }
}

private struct ShotCover: View {
    let pose: ShotPose
    let shape: UnevenRoundedRectangle
    let transition: Namespace.ID
    /// Nil when nothing is being picked.
    let picked: Bool?
    let onOpen: (CompletedShot) -> Void
    let onPeel: (CompletedShot) -> Void
    let onDelete: () -> Void

    @EnvironmentObject private var store: ShootStore
    @State private var hold = CardHold()

    var body: some View {
        let shot = pose.best
        let image = store.photoThumbnail(for: shot)
        Button {
            hold.release()
            onOpen(shot)
        } label: {
            Color.poserTile
                .overlay {
                    if let image { CoverPhoto(thumbnail: image, url: store.photoURL(for: shot), top: 0.3) }
                }
                .overlay(alignment: .bottomLeading) {
                    if pose.takes.count > 1 {
                        HStack(spacing: 4) {
                            Icon(name: "takes", size: 18)
                            Text("\(pose.takes.count)").font(.poser(15, .semibold))
                        }
                        .markOnPhoto()
                        .padding(10)
                    }
                }
                .overlay(alignment: .topTrailing) { if picked == true { PickedMark().padding(8) } }
                .clipShape(shape)
                .overlay { if picked == true { shape.strokeBorder(Color.poserLink, lineWidth: 4) } }
                .contentShape(Rectangle())
                .contentShape(.contextMenuPreview, shape)
        }
        .buttonStyle(PoserPressStyle(onPress: { if picked == nil { hold.press(shot.id) } }))
        .closesHold($hold)
        .accessibilityLabel(takeLabel(pose.takes.count))
        .accessibilityHint(picked == nil ? "Opens takes for this pose" : "")
        .accessibilityAddTraits(picked == true ? .isSelected : [])
        .accessibilityActions {
            if picked == nil {
                Button("Peel sticker") { onPeel(shot) }
                Button("Delete \(takeLabel(pose.takes.count))", action: onDelete)
            }
        }
        .contextMenu {
            if picked == nil {
                Button("Peel sticker", image: .iconPeel) { onPeel(shot) }
                Button("Delete \(takeLabel(pose.takes.count))", image: .iconTrash, role: .destructive, action: onDelete)
                    .tint(Color.poserDelete)
            }
        }
        .background {
            // Hidden while held, because iOS fades the held photo and these edges would show through.
            ZStack {
                // The review grows out of this copy without fighting the menu's lift.
                still(image).matchedTransitionSource(id: shot.id, in: transition) { $0.clipShape(RoundedRectangle(cornerRadius: 20)) }
                // iOS lands a held photo slightly small before it settles. This keeps the lines around it still.
                still(image)
            }
            .opacity(hold.id == nil ? 1 : 0)
        }
    }

    private func still(_ image: UIImage?) -> some View {
        Color.poserTile
            .overlay { if let image { CroppedShot(image: image, top: 0.3) } }
            .clipShape(shape)
    }
}

struct ShotPicture: View {
    let shot: CompletedShot
    @EnvironmentObject private var store: ShootStore

    var body: some View {
        let image = store.photoThumbnail(for: shot)
        Color.poserTile
            .overlay { if let image { CoverPhoto(thumbnail: image, url: store.photoURL(for: shot), top: 0.3) } }
    }
}

struct CoverPhoto: View {
    let thumbnail: UIImage
    let url: URL
    var top: CGFloat = 0.5
    var place: CGRect?
    @State private var sharp: UIImage?

    var body: some View {
        CroppedShot(image: sharp ?? thumbnail, top: top, place: place)
            .allowsHitTesting(false)
            .task(id: url) {
                guard sharp == nil else { return }
                let url = url
                sharp = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                    guard let full = UIImage(contentsOfFile: url.path) else { return nil }
                    let scale = min(1, 1200 / max(min(full.size.width, full.size.height), 1))
                    return full.preparingThumbnail(of: CGSize(width: full.size.width * scale, height: full.size.height * scale))
                }.value
            }
    }
}

struct ShotReviewView: View {
    let shotID: UUID
    let onShoot: (PoseChoice) -> Void
    /// The Shots cover this photo belongs to, so closing shrinks back into the right one.
    let onShow: (UUID) -> Void
    let onClose: () -> Void

    @EnvironmentObject private var store: ShootStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var original: ShotOuting?
    @State private var active: UUID?
    @State private var surface: ReviewSurface = .take
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var deleted: [CompletedShot] = []
    @State private var beforeDelete: UUID?
    @State private var phaseError: String?
    @State private var showingReference = false
    @State private var sharedTake: SharedTake?
    @State private var peeling: CompletedShot?
    @State private var pulled: PulledSticker?
    @State private var paging = false
    @State private var lift: Lift?
    /// Who gets peeled out of a duo shot, until it is pulled off and saved.
    @State private var side: Int?
    /// Between the two in a duo shot. Nil when they are too close to peel one alone.
    @State private var gap: Sticker?
    @State private var plain = false
    @State private var tiles: [UUID: CGRect] = [:]
    @State private var dragged: Set<UUID> = []
    @State private var dragSelects: Bool?
    @State private var frames = ScreenFrames()
    @State private var flight: TakeFlight?
    /// Everything under the photo. Only grows, so the photo holds still while the line under it changes.
    /// Starts over at a new width: zooming in from a small tile squeezes everything tall for a moment.
    @State private var footer = CGSize(width: 0, height: 264)

    /// The lines over the strip. The strip fills their room until peeling needs them.
    @State private var linesHeight: CGFloat = 27

    private enum ReviewSurface { case take, grid }

    private struct SharedTake: Identifiable {
        let shot: CompletedShot
        let photo: UIImage
        let url: URL
        let exportURL: URL
        let pose: UIImage?
        var id: UUID { shot.id }
    }

    /// Photos stay plain until someone asks to peel one.
    private enum Lift { case preparing, ready, failed }

    init(shotID: UUID, onShoot: @escaping (PoseChoice) -> Void,
         onShow: @escaping (UUID) -> Void = { _ in }, onClose: @escaping () -> Void) {
        self.shotID = shotID
        self.onShoot = onShoot
        self.onShow = onShow
        self.onClose = onClose
        _active = State(initialValue: shotID)
    }

    private var currentOuting: ShotOuting? {
        let outings = store.outings
        guard let original else {
            // The zoom needs the selected photo in the destination's first frame.
            return outings.first { $0.shots.contains { $0.id == shotID } }
        }
        let ids = Set(original.shots.map(\.id))
        let latest = outings.filter { $0.shots.contains { ids.contains($0.id) } }.flatMap(\.shots)
        guard !latest.isEmpty else { return nil }
        return ShotOuting(shots: latest.sorted { $0.createdAt < $1.createdAt })
    }

    /// Every photo from the day, one pose after another.
    private var dayShots: [CompletedShot] { currentOuting?.poses.flatMap(\.takes) ?? [] }

    private var currentShot: CompletedShot? { currentOuting?.shots.first { $0.id == active } }
    private var currentPose: ShotPose? { currentOuting?.poses.first { $0.id == currentShot?.poseID } }

    var body: some View {
        ZStack {
            if surface == .take, let shot = currentShot, let pose = currentPose {
                takeView(shot, pose: pose).transition(.opacity)
            } else {
                gridView.transition(.opacity)
            }
            if let flight {
                TakeFlightView(flight: flight) {
                    if self.flight?.id == flight.id { self.flight = nil }
                }.id(flight.id)
            }
        }
        .background { Color.clear.ignoresSafeArea().tracked("screen", in: frames) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.poserPage.ignoresSafeArea())
        .foregroundStyle(Color.poserInk)
        .onAppear(perform: start)
        .onChange(of: currentPose?.best.id) { _, cover in if let cover { onShow(cover) } }
        .onChange(of: active) { lift = nil }
        .onChange(of: lift == nil) { _, isOff in if isOff { gap = nil } else { side = currentShot?.peeled } }
        .task(id: lift == .ready && gap == nil ? currentShot?.id : nil) {
            guard lift == .ready, let shot = currentShot, shot.isDuo else { return }
            let found = await StickerRenderer.gap(at: store.photoURL(for: shot))
            guard !Task.isCancelled else { return }
            if found == nil, side != nil { peel(nil) }
            withAnimation(.poserFade) { gap = found }
        }
        .onDisappear { if !deleted.isEmpty { store.finishDeletion() } }
        // Logging in from here can put this day's shots away.
        .sheet(item: $sharedTake, onDismiss: { if currentOuting == nil { onClose() } }) { take in
            ShotSharePreview(photo: take.photo, url: take.url, exportURL: take.exportURL, pose: take.pose, reference: take.shot.referenceID, pair: take.shot.pair)
        }
        .fullScreenCover(isPresented: $showingReference) {
            if let shot = currentShot, let image = store.reference(for: shot) { PoseReferenceView(image: image) }
        }
        .fullScreenCover(item: $peeling) { shot in
            PeelView(shot: shot)
        }
        .fullScreenCover(item: $pulled) { PeelView($0) }
        .alert("Couldn’t finish", isPresented: errorBinding) {
            Button("OK") { phaseError = nil }
        } message: { Text(phaseError ?? "") }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { phaseError != nil }, set: { if !$0 { phaseError = nil } })
    }

    private func show(_ next: ReviewSurface) {
        withAnimation(.poserFade) { surface = next }
    }

    private func open(_ shot: CompletedShot, from tile: String) {
        guard flight == nil else { return }
        active = shot.id
        if !reduceMotion, let from = frames[tile], let photo = store.photoThumbnail(for: shot) {
            flight = TakeFlight(shotID: shot.id, photo: photo, from: from)
        }
        show(.take)
    }

    private func start() {
        guard original == nil, let outing = currentOuting else { return }
        original = outing
        if outing.shots.contains(where: { $0.matchScore == nil }) {
            Task { await store.scoreMissingMatches() }
        }
    }

    private func takeView(_ shot: CompletedShot, pose: ShotPose) -> some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let full = geometry.size.height + insets.top + insets.bottom
            ScrollView {
                VStack(spacing: 0) {
                    takePhoto(shot, pose: pose, top: insets.top, screen: CGSize(width: geometry.size.width, height: full))
                        .frame(height: photoHeight(full))
                        .zIndex(1)
                    VStack(spacing: 14) {
                        VStack(spacing: 8) {
                            let title = switch lift {
                            case .preparing: "Cutting out the sticker"
                            case .ready: "Pull the corner to peel"
                            case .failed: "Couldn’t make a sticker"
                            case nil: " "
                            }
                            Text(title)
                                .font(.poser(22, .semibold)).tracking(-0.4)
                                .id(title)
                                .transition(.opacity)
                                .accessibilityHidden(title == " ")
                            // Keeps its line on a day with duo shots, so the photo holds still when it shows.
                            if dayShots.contains(where: \.isDuo) {
                                let hint = !shot.isDuo || lift != .ready || gap == nil ? " "
                                    : side == nil ? "Tap one of them to peel just them." : "Tap the photo to peel both."
                                Text(hint)
                                    .font(.poser(17)).foregroundStyle(Color.poserSecondary)
                                    .multilineTextAlignment(.center)
                                    .id(hint)
                                    .transition(.opacity)
                                    .accessibilityHidden(hint == " ")
                                    .accessibilityActions {
                                        if side == nil {
                                            Button("Peel the one on the left") { peel(0) }
                                            Button("Peel the one on the right") { peel(1) }
                                        } else if side != nil {
                                            Button("Peel both") { peel(nil) }
                                        }
                                    }
                            }
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { linesHeight = $0 }
                        .opacity(lift == nil ? 0 : 1)
                        // Waits for the strip to get out of the way.
                        .animation(lift == nil ? .easeOut(duration: 0.08) : .easeOut(duration: 0.2).delay(0.12), value: lift == nil)
                        takeStrip(active: shot.id)
                        HStack(spacing: 12) {
                            ReviewCircle("Delete take", symbol: "trash", size: 54) { delete([shot.id]) }
                            if !deleted.isEmpty {
                                undoBar
                            } else {
                                ReviewCircle(lift == nil ? "Peel sticker" : "Stop peeling", symbol: lift == nil ? "peel" : "close", size: 54) { toggleLift() }
                                FilledAction(shot.isBest == true ? "Undo" : "Pick as best", quiet: shot.isBest == true) {
                                    withAnimation(reduceMotion ? .poserFade : .poserSlap) {
                                        perform { try store.pickBest(shot, selected: shot.isBest != true) }
                                    }
                                }
                                .sensoryFeedback(.impact(weight: .light), trigger: shot.isBest) { _, now in now == true }
                                .accessibilityLabel(shot.isBest == true ? "Undo best take" : "Pick as best")
                            }
                            ReviewCircle("Share take", symbol: "share", size: 54) { share(shot) }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                    }
                    .padding(.top, 18)
                    .padding(.bottom, 34)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                        let height = size.height.rounded(.down)
                        footer = CGSize(width: size.width, height: size.width == footer.width ? max(footer.height, height) : height)
                    }
                    .animation(reduceMotion ? .poserFade : .poserRise, value: shot.id)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .ignoresSafeArea()
        }
        .background(Color.poserPage.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: active)
    }

    private func share(_ shot: CompletedShot) {
        guard let photo = store.photo(for: shot) else { return }
        sharedTake = SharedTake(shot: shot, photo: photo, url: store.stickerURL(for: shot), exportURL: store.exportURL(for: shot),
                               pose: store.reference(for: shot))
    }

    private func photoHeight(_ screen: CGFloat) -> CGFloat { max(245, screen - footer.height) }

    private func takePhoto(_ shot: CompletedShot, pose: ShotPose, top: CGFloat, screen: CGSize) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
                ForEach(dayShots) { take in
                    TakePage(shot: take, url: store.stickerURL(for: aimed(take)), isSticker: lift == .ready && take.id == shot.id)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .clipShape(.rect(bottomLeadingRadius: 30, bottomTrailingRadius: 30))
                        .contentShape(Rectangle())
                        .onTapGesture { tap in
                            if let gap, take.id == shot.id, lift == .ready {
                                let middle = gap.place(in: CGRect(x: 0, y: 0, width: screen.width, height: photoHeight(screen.height))).midX
                                peel(side == nil ? (tap.x < middle ? 0 : 1) : nil)
                            }
                            else { withAnimation(.poserFade) { plain.toggle() } }
                        }
                        .onLongPressGesture { if lift == nil { toggleLift() } }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollPosition(id: Binding(get: { active }, set: { if let id = $0 { active = id } }))
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        // A new width leaves it scrolled to where another photo is now, so it starts over at the right one.
        .id(screen.width)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            guard !frame.isEmpty else { return }
            if flight != nil, flight?.to == nil { flight?.to = frame }
        }
        .opacity(flight == nil ? 1 : 0)
        .accessibilityHidden(true)
        .onScrollPhaseChange { _, phase in withAnimation(.easeOut(duration: 0.12)) { paging = phase != .idle } }
        .overlay(alignment: .topLeading) {
            if lift != nil, lift != .failed, !paging, flight == nil, pulled == nil {
                PeelCorner(shot: aimed(shot), url: store.stickerURL(for: aimed(shot)), size: screen, photoHeight: photoHeight(screen.height), top: top) { ready in
                    if !ready, side != nil {
                        gap = nil
                        side = nil
                    } else {
                        withAnimation(.poserFade) { lift = ready ? .ready : .failed }
                    }
                } onPulled: { sticker in
                    if shot.peeled != side { perform { try store.peel(side, of: shot) } }
                    withoutSlide { pulled = sticker }
                    lift = nil
                }
                .id(store.stickerURL(for: aimed(shot)))
            }
        }
        .overlay(alignment: .top) {
            HStack(alignment: .top, spacing: 10) {
                ReviewCircle("Back", symbol: "back", overPhoto: true) { back() }
                ReviewCircle("All takes", symbol: "poses", overPhoto: true) {
                    lift = nil
                    show(.grid)
                }
                Spacer()
                if let reference = store.referenceThumbnail(for: shot) {
                    Button { showingReference = true } label: {
                        StickerView(image: reference, asset: ReferenceCatalog.asset(id: pose.id))
                            .frame(width: 84, height: 112)
                            .rotationEffect(.degrees(4))
                    }
                    .buttonStyle(.poser)
                    .accessibilityLabel("View pose reference")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, top + 9)
            .opacity(plain ? 0 : 1)
            .allowsHitTesting(!plain)
        }
    }

    private func aimed(_ shot: CompletedShot) -> CompletedShot {
        var shot = shot
        if lift != nil, shot.id == active { shot.peeled = side }
        return shot
    }

    private func peel(_ side: Int?) {
        withAnimation(.poserFade) {
            self.side = side
            lift = .preparing
        }
    }

    private func toggleLift() {
        withAnimation(.poserFade) { lift = lift == nil ? .preparing : nil }
    }

    private func takeStrip(active id: UUID) -> some View {
        let shots = dayShots
        let closest = Set((currentOuting?.poses ?? []).filter { $0.takes.count > 1 }.compactMap { $0.closest?.id })
        return Growing(amount: lift == nil ? 1 : 0) { amount in
            strip(shots, active: id, closest: closest, grown: amount)
        }
        .animation(reduceMotion ? nil : .poserRise, value: lift == nil)
    }

    private func strip(_ shots: [CompletedShot], active id: UUID, closest: Set<UUID>, grown: CGFloat) -> some View {
        let room = (linesHeight + 14) * grown
        // Leaves space under the photos for "Closest".
        let height = 82 + (min(120, 86 + linesHeight) - 82) * grown
        return ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 6 + 2 * grown) {
                    ForEach(Array(shots.enumerated()), id: \.element.id) { index, shot in
                        Button { withAnimation(reduceMotion ? .poserFade : .poserRise) { active = shot.id } } label: {
                            tile(shot, closest: closest.contains(shot.id), selected: shot.id == id)
                                .frame(width: height * (shot.id == id ? 0.75 : 0.64), height: height * (shot.id == id ? 1 : 0.85))
                                .padding(.horizontal, shot.id == id ? 8 : 0)
                        }
                        .buttonStyle(.poser)
                        .padding(.leading, index > 0 && shots[index - 1].poseID != shot.poseID ? 10 : 0)
                        .id(shot.id)
                        .accessibilityLabel("Photo \(index + 1) of \(shots.count)")
                        .accessibilityValue([shot.isBest == true ? "Best take" : nil, closest.contains(shot.id) ? "Closest to the pose" : nil].compactMap { $0 }.joined(separator: ", "))
                        .accessibilityAddTraits(shot.id == id ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 20)
                .frame(height: 96 + room)
                // Keeps this one in the middle while they all change size.
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in reader.scrollTo(id, anchor: .center) }
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollClipDisabled()
            .onChange(of: id, initial: true) {
                if reduceMotion { reader.scrollTo(id, anchor: .center) }
                else { withAnimation(.easeOut(duration: 0.2)) { reader.scrollTo(id, anchor: .center) } }
            }
        }
        .padding(.top, -room)
    }

    private var gridView: some View {
        let poses = currentOuting?.poses ?? []
        let includesBest = dayShots.contains { selection.contains($0.id) && $0.isBest == true }
        return VStack(spacing: 14) {
            reviewHeader(selecting ? "\(selection.count) selected" : original.map { shotDay($0.date) } ?? "Shots",
                         trailing: selecting ? "Cancel" : "Select", trailingEnabled: !poses.isEmpty || selecting) {
                withAnimation(.poserFade) {
                    selecting.toggle()
                    selection = []
                }
            }
            if poses.isEmpty {
                Text(deleted.isEmpty ? "Shot unavailable" : "No takes left").font(.poser(22, .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 20) {
                            ForEach(poses) { pose in poseSection(pose) }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                    }
                    .coordinateSpace(name: "takeGrid")
                    .onPreferenceChange(TakeTileFrames.self) { tiles = $0 }
                    .simultaneousGesture(dragToSelect, including: selecting ? .all : .none)
                    .onAppear { if let id = currentPose?.id, id != poses.first?.id { reader.scrollTo(id, anchor: .top) } }
                }
            }
            VStack(spacing: 8) {
                if !deleted.isEmpty && !selecting {
                    undoBar
                } else if selecting, !selection.isEmpty {
                    FilledAction("Delete \(takeLabel(selection.count))",
                                 fill: .poserDeleteFill) { delete(selection) }
                    if includesBest {
                        Text("Includes your best take").font(.poser(15)).foregroundStyle(Color.poserDelete)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 4)
        }
    }

    private func poseSection(_ pose: ShotPose) -> some View {
        let takes = [pose.best] + pose.takes.filter { $0.id != pose.best.id }
        return DayShelf(days: [takes.count], across: 2) {
            HStack {
                Text(takeLabel(pose.takes.count)).font(.poser(17, .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if !selecting {
                    TextAction("Shoot again", size: 15) { shootAgain(pose.best) }
                        .padding(.vertical, -6)
                }
            }
            .frame(minHeight: 32)
            ForEach(Array(takes.enumerated()), id: \.element.id) { index, shot in
                take(shot, in: pose, shape: ShotRows.shape(index, of: takes.count, across: 2))
            }
        }
        .id(pose.id)
    }

    private func take(_ shot: CompletedShot, in pose: ShotPose, shape: UnevenRoundedRectangle) -> some View {
        let picked = selection.contains(shot.id)
        let badge = pose.badge(for: shot)
        return Button {
            if selecting { toggleSelection(shot.id) } else { open(shot, from: "grid-\(shot.id)") }
        } label: {
            ShotPicture(shot: shot)
                .overlay(alignment: .bottomLeading) {
                    if let badge {
                        Text(badge == .best ? "Best" : "Closest").font(.poser(13, .semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(.white, in: Capsule()).padding(8)
                    }
                }
                .overlay(alignment: .topTrailing) { if picked { PickedMark().padding(8) } }
                .clipShape(shape)
                .overlay { if picked { shape.strokeBorder(Color.poserLink, lineWidth: 4) } }
                .contentShape(Rectangle())
                .contentShape(.contextMenuPreview, shape)
                .tracked("grid-\(shot.id)", in: frames)
                .opacity(flight?.shotID == shot.id ? 0 : 1)
        }
        .buttonStyle(.poser)
        .accessibilityLabel(takeAccessibility(shot, in: pose.takes, badge: badge))
        .accessibilityAddTraits(picked ? .isSelected : [])
        .contextMenu { if !selecting { Button("Peel sticker", image: .iconPeel) { active = shot.id; withoutSlide { peeling = shot } } } }
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: TakeTileFrames.self, value: [shot.id: geometry.frame(in: .named("takeGrid"))])
            }
        }
    }

    private var dragToSelect: some Gesture {
        LongPressGesture(minimumDuration: 0.18)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("takeGrid")))
            .onChanged { value in
                guard case let .second(true, drag?) = value,
                      let id = tiles.first(where: { $0.value.contains(drag.location) })?.key,
                      dragged.insert(id).inserted else { return }
                let select = dragSelects ?? !selection.contains(id)
                dragSelects = select
                if select { selection.insert(id) }
                else { selection.remove(id) }
            }
            .onEnded { _ in dragged = []; dragSelects = nil }
    }

    private func toggleSelection(_ id: UUID) {
        if !selection.insert(id).inserted { selection.remove(id) }
    }

    private func reviewHeader(_ title: String, trailing: String, trailingEnabled: Bool = true,
                              action: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            ReviewCircle("Back", symbol: "back", action: back)
            Text(title).font(.poser(28, .bold)).tracking(-0.55)
                .lineLimit(1).minimumScaleFactor(0.4)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if trailingEnabled {
                TextAction(trailing, action: action).lineLimit(1).minimumScaleFactor(0.4)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 22)
        .padding(.top, 15)
    }

    private func tile(_ shot: CompletedShot, closest: Bool, selected: Bool) -> some View {
        Color.poserTile
            .aspectRatio(0.75, contentMode: .fit)
            .overlay { StripPhoto(shot: shot) }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .topTrailing) {
                if shot.isBest == true {
                    PickedMark().padding(6)
                        .transition(reduceMotion ? .opacity : .scale(scale: 1.6).combined(with: .opacity))
                }
            }
            .overlay {
                // Always there, because a view being removed keeps its old size while the photo shrinks.
                RoundedRectangle(cornerRadius: selected ? 14.5 : 10)
                    .stroke(Color.poserLink, lineWidth: selected ? 3 : 0)
                    .padding(selected ? -4.5 : 0)
                    .opacity(selected ? 1 : 0)
            }
            .overlay(alignment: .bottom) {
                if closest {
                    Text("Closest").font(.poser(13, .medium)).foregroundStyle(Color.poserInk)
                        .dynamicTypeSize(...DynamicTypeSize.large)
                        .fixedSize()
                        .frame(height: 0, alignment: .top)
                        .offset(y: selected ? 8 : 5)
                        .opacity(lift == nil ? 1 : 0)
                        .animation(.easeOut(duration: lift == nil ? 0.2 : 0.08), value: lift == nil)
                        .transition(.opacity)
                }
            }
            .accessibilityHidden(true)
    }

    private var undoBar: some View {
        HStack {
            Text("\(takeLabel(deleted.count)) deleted").font(.poser(15, .medium))
            Spacer(minLength: 8)
            TextAction("Undo", size: 15, color: .white) {
                withAnimation(reduceMotion ? .poserFade : .poserRise) { perform {
                    try store.undoDeletion()
                    active = beforeDelete
                    deleted = []
                } }
            }
        }
        .padding(.leading, 22)
        .padding(.trailing, 14)
        .frame(minHeight: 52)
        .foregroundStyle(.white)
        .background(Color.poserToast, in: Capsule())
        .accessibilityElement(children: .contain)
        .swipeAway {
            deleted = []
            store.finishDeletion()
            if dayShots.isEmpty { back() }
        }
        .id(deleted.first?.id)
        .transition(.bar(reduceMotion))
    }

    private func delete(_ ids: Set<UUID>) {
        let order = dayShots
        let removed = order.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        let originalIndex = order.firstIndex { $0.id == active } ?? 0
        withAnimation(reduceMotion ? .poserFade : .poserRise) { perform {
            try store.delete(ids)
            beforeDelete = active
            deleted = removed
            selection = []
            selecting = false
            if let active, ids.contains(active) {
                let left = order.enumerated().filter { !ids.contains($0.element.id) }
                let samePose = left.filter { $0.element.poseID == order[originalIndex].poseID }
                let remaining = samePose.isEmpty ? left : samePose
                self.active = remaining.min(by: {
                    abs($0.offset - originalIndex) < abs($1.offset - originalIndex)
                })?.element.id ?? dayShots.first?.id
            }
            if dayShots.isEmpty { surface = .grid }
        } }
    }

    /// Always leaves, the same as swiping the page away.
    private func back() {
        if selecting { withAnimation(.poserFade) { selecting = false; selection = [] } } else { onClose() }
    }

    private func shootAgain(_ shot: CompletedShot) {
        guard let photo = store.reference(for: shot) else {
            phaseError = "The photo for this pose is missing, so it can’t be shot again."
            return
        }
        onShoot(PoseChoice(id: shot.poseID, image: photo, pair: shot.pair))
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() }
        catch { phaseError = error.message(or: "Your shots couldn’t be updated. Try again.") }
    }
}

private struct TakeFlight {
    let id = UUID()
    let shotID: UUID
    let photo: UIImage
    let from: CGRect
    var to: CGRect?
}

private struct TakeFlightView: View {
    let flight: TakeFlight
    let onLand: () -> Void
    @State private var progress: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            TakeFlightPhoto(flight: flight, origin: geometry.frame(in: .global).origin, progress: progress)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: flight.to) {
            guard flight.to != nil else { return }
            withAnimation(.easeInOut(duration: 0.34), completionCriteria: .removed) { progress = 1 } completion: { onLand() }
        }
    }
}

private struct TakeFlightPhoto: View, Animatable {
    let flight: TakeFlight
    let origin: CGPoint
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let start = flight.from
        let end = flight.to ?? start
        Image(uiImage: flight.photo).resizable().scaledToFill()
            .frame(width: start.width + (end.width - start.width) * progress,
                   height: start.height + (end.height - start.height) * progress)
            .clipShape(.rect(bottomLeadingRadius: 30 * progress, bottomTrailingRadius: 30 * progress))
            .position(x: start.midX + (end.midX - start.midX) * progress - origin.x,
                      y: start.midY + (end.midY - start.midY) * progress - origin.y)
    }
}

private struct TakePage: View {
    let shot: CompletedShot
    let url: URL
    let isSticker: Bool
    @EnvironmentObject private var store: ShootStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sticker: Sticker?

    var body: some View {
        GeometryReader { page in
            ZStack {
                if let thumbnail = store.photoThumbnail(for: shot) {
                    CoverPhoto(thumbnail: thumbnail, url: store.photoURL(for: shot))
                }
                if let sticker {
                    let place = sticker.place(in: CGRect(origin: .zero, size: page.size))
                    StickerArt(image: sticker.image, width: place.width)
                        .frame(width: place.width, height: place.height)
                        .position(x: place.midX, y: place.midY)
                        .transition(reduceMotion ? .opacity : .scale(scale: 1.02).combined(with: .opacity))
                }
            }
        }
        .background(Color.poserTile)
        .task(id: isSticker) {
            guard isSticker else {
                withAnimation(.easeOut(duration: 0.18)) { sticker = nil }
                return
            }
            let made = await StickerRenderer.cutout(at: url)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.32, dampingFraction: 0.76)) { sticker = made }
        }
    }
}

private struct TakeTileFrames: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private func takeAccessibility(_ shot: CompletedShot, in shots: [CompletedShot], badge: ShotPose.Badge?) -> String {
    let position = (shots.firstIndex { $0.id == shot.id } ?? 0) + 1
    switch badge {
    case .best: return "Take \(position), best"
    case .closest: return "Take \(position), closest to the pose"
    case nil: return "Take \(position)"
    }
}

func takeLabel(_ count: Int) -> String { count == 1 ? "1 take" : "\(count) takes" }

func shotDay(_ date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return "Today" }
    if calendar.isDateInYesterday(date) { return "Yesterday" }
    if let recent = calendar.date(byAdding: .day, value: -6, to: Date()), date >= recent {
        return date.formatted(.dateTime.weekday(.wide))
    }
    return date.formatted(.dateTime.month(.abbreviated).day().year())
}

/// Lays out every step of a size change, so scrolling can keep up with it.
private struct Growing<Content: View>: View, Animatable {
    var amount: CGFloat
    @ViewBuilder let content: (CGFloat) -> Content
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    var body: some View { content(amount) }
}

/// Only reads the photo once it's in view, because a day can have a lot of them.
private struct StripPhoto: View {
    let shot: CompletedShot
    @EnvironmentObject private var store: ShootStore
    @State private var seen = false

    var body: some View {
        Color.clear
            .overlay { if seen, let image = store.photoThumbnail(for: shot) { CroppedShot(image: image) } }
            .onScrollVisibilityChange(threshold: 0.01) { if $0 { seen = true } }
    }
}

private struct CroppedShot: View {
    let image: UIImage
    /// How much of the hidden height is above the frame.
    var top: CGFloat = 0.5
    /// Where the whole photo goes. It fills the frame when nil.
    var place: CGRect?

    var body: some View {
        GeometryReader { geometry in
            let room = geometry.size
            let scale = max(room.width / image.size.width, room.height / image.size.height)
            let size = place?.size ?? CGSize(width: image.size.width * scale, height: image.size.height * scale)
            Image(uiImage: image).resizable().interpolation(.high)
                .frame(width: size.width, height: size.height)
                .offset(x: place?.minX ?? (room.width - size.width) / 2, y: place?.minY ?? (room.height - size.height) * top)
                .frame(width: room.width, height: room.height, alignment: .topLeading)
                .clipped()
        }
        .accessibilityHidden(true)
    }
}

struct ReviewCircle: View {
    let label: String
    let symbol: String
    var overPhoto = false
    var size: CGFloat = 46
    let action: () -> Void
    @Environment(\.pagePaper) private var paper

    init(_ label: String, symbol: String, overPhoto: Bool = false, size: CGFloat = 46, action: @escaping () -> Void) {
        self.size = size
        self.label = label
        self.symbol = symbol
        self.overPhoto = overPhoto
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Icon(name: symbol)
                .frame(width: size, height: size)
                .foregroundStyle(overPhoto ? .white : Color.poserInk)
                .background(overPhoto ? Color.black.opacity(0.5) : paper.tile, in: Circle())
        }
        .buttonStyle(.poser)
        .accessibilityLabel(label)
    }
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

struct TextAction: View {
    let title: String
    var size: CGFloat
    var color: Color
    var wide: Bool
    let action: () -> Void

    init(_ title: String, size: CGFloat = 17, color: Color = .poserLink, wide: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.size = size
        self.color = color
        self.wide = wide
        self.action = action
    }

    var body: some View {
        Button(action: action) { TextActionLabel(title: title, size: size, color: color, wide: wide) }
            .buttonStyle(.poser)
    }
}

struct TextActionLabel: View {
    let title: String
    var size: CGFloat = 17
    var color = Color.poserLink
    var wide = false

    var body: some View {
        Text(title).font(.poser(size, .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(color)
            .frame(minWidth: 44, maxWidth: wide ? .infinity : nil, minHeight: 44)
            .contentShape(Rectangle())
    }
}

struct PickedMark: View {
    var body: some View {
        Icon(name: "check", size: 16).foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(Color.poserBlue, in: Circle())
            .background(Circle().fill(.white).padding(-2))
            .accessibilityHidden(true)
    }
}

struct PoseReferenceView: View {
    let image: UIImage
    /// Kept from when it opened, because reporting it takes the pose away while the report is still open.
    @State var shared: SharedPose?
    var onPick: (PoseChoice) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Image(uiImage: image).resizable().scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel("Pose reference photo")
            .safeAreaInset(edge: .top, alignment: .leading, spacing: 12) {
                ReviewCircle("Close pose reference", symbol: "close") { dismiss() }
                    .padding(.leading, 16)
                    .padding(.top, 9)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let shared { SharedPoseBar(pose: shared, onPick: onPick) }
            }
            .background(Color.poserPage.ignoresSafeArea())
    }
}

struct ShareImage: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { value in value.data }
    }
}

struct ShareImageButton: View {
    let title: String
    let data: Data
    let image: UIImage

    var body: some View {
        ShareLink(item: ShareImage(data: data), preview: SharePreview(title, image: Image(uiImage: image))) {
            FilledActionLabel(title: title)
        }
        .buttonStyle(.poser)
    }
}

struct SaveButton: View {
    let data: Data?
    let title: String
    @State private var saving = false
    @State private var notice: String?

    var body: some View {
        Button {
            guard let data else { return }
            saving = true
            let finish: (Bool) -> Void = { success in
                saving = false
                notice = success ? "Saved to Photos" : "Couldn’t save to Photos. Your shot is still in Poser."
            }
            PhotoLibrarySaver.save(data, completion: finish)
        } label: {
            Text(saving ? "Saving…" : title).font(.poser(17, .semibold)).frame(minHeight: 44)
        }
        .disabled(saving || data == nil)
        .foregroundStyle(Color.poserLink)
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK") { notice = nil }
        }
    }
}

struct ProfileHeader: View {
    var onEdit: (() -> Void)?
    var onJoin: (() -> Void)?
    @Environment(\.pagePaper) private var paper
    @EnvironmentObject private var profile: UserProfileStore
    @EnvironmentObject private var accounts: AccountStore

    var body: some View {
        HStack(alignment: .bottom, spacing: 18) {
            Button { onEdit?() } label: { ProfileAvatar(profile, size: 92).contentShape(Circle()) }
                .buttonStyle(.poser)
                .allowsHitTesting(onEdit != nil)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(profile.profile.displayName).font(.poser(34, .bold)).tracking(-0.7)
                    .accessibilityAddTraits(.isHeader)
                if let username = accounts.account?.username {
                    Text("@\(username)").font(.poser(17)).foregroundStyle(paper.secondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { actions }
                    VStack(alignment: .leading, spacing: 0) { actions }
                }
                .buttonStyle(.poser)
                .opacity(onEdit == nil ? 0 : 1)
                .disabled(onEdit == nil)
                .accessibilityHidden(onEdit == nil)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        Button { onEdit?() } label: { pill("Edit") }
            .accessibilityLabel(accounts.account == nil ? "Edit name and picture" : "Edit name, username and picture")
        if accounts.account != nil, accounts.account?.username == nil {
            Button { onEdit?() } label: { pill("Add username") }
        } else if accounts.offered, accounts.account == nil {
            Button { onJoin?() } label: { pill("Make an account") }
        }
    }

    private func pill(_ title: String) -> some View {
        Text(title).font(.poser(15, .semibold)).lineLimit(1)
            .padding(.horizontal, 14).frame(minHeight: 32)
            .background(paper.tile, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

struct ProfileSheet: View {
    let onBrowse: () -> Void
    let onShoot: (PoseChoice) -> Void
    let onSignOut: () -> Void
    @EnvironmentObject private var profile: UserProfileStore
    @EnvironmentObject private var store: ShootStore
    @EnvironmentObject private var accounts: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var edit = false
    @State private var joining = false
    @State private var share = false
    @State private var settings = false
    @State private var draft: PageDraft?
    @State private var paperScroll = PaperScroll()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var peel: CompletedShot?
    @State private var adding = false
    @State private var next: CompletedShot?

    private var bestTakes: [CompletedShot] { store.outings.flatMap { $0.poses.map(\.best) } }
    private var paper: PagePaper { draft?.paper ?? profile.paper }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    if draft != nil {
                        ReviewCircle("Cancel changes", symbol: "close") {
                            withAnimation(reduceMotion ? .poserFade : .poserRise) { draft = nil }
                        }
                        Text("Drag or pinch any sticker").font(.poser(17, .semibold))
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity)
                            .padding(.trailing, 56)
                    } else {
                        ReviewCircle("Close profile", symbol: "back") { dismiss() }
                        Spacer()
                        if !store.placed.isEmpty {
                            Button { withAnimation(.poserFade) { draft = PageDraft(store.placed, paper: profile.paper) } } label: {
                                Text("Arrange").font(.poser(15, .semibold))
                                    .lineLimit(1).minimumScaleFactor(0.6)
                                    .padding(.horizontal, 16).frame(height: 46)
                                    .background(paper.tile, in: Capsule())
                            }
                            .buttonStyle(.poser)
                            .accessibilityHint("Move, resize, turn or remove your stickers, and pick the paper")
                            ReviewCircle("Add a sticker", symbol: "plus") { adding = true }
                            ReviewCircle("Share your stickers", symbol: "share") { share = true }
                        }
                        ReviewCircle("Settings", symbol: "settings") { settings = true }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 9)

                StickerBoard(draft: $draft, paperScroll: paperScroll, onShoot: onShoot) {
                    ProfileHeader(onEdit: draft == nil ? { edit = true } : nil, onJoin: { joining = true })
                } blank: {
                    emptyPage
                }
            }
            .background { PaperSheet(paper: paper, scroll: paperScroll).ignoresSafeArea() }
            .environment(\.pagePaper, paper)
            .navigationBarHidden(true)
            .navigationDestination(isPresented: $settings) { PoserSettings(onSignOut: onSignOut) }
            .fullScreenCover(isPresented: $edit) { ProfileEditor(shots: bestTakes, profile: profile, username: accounts.account?.username) }
            .fullScreenCover(isPresented: $joining) { AccountCover() }
            .sheet(isPresented: $adding, onDismiss: {
                if let next { withoutSlide { peel = next } }
                next = nil
            }) {
                StickerSource(shots: bestTakes.filter { $0.placement == nil }) { shot in
                    next = shot
                    adding = false
                } onBrowse: {
                    adding = false
                    onBrowse()
                }
            }
            .sheet(isPresented: $share) { StickerSheetPreview(shots: store.placed) }
            .fullScreenCover(item: $peel) { shot in
                PeelView(shot: shot)
            }
            .foregroundStyle(Color.poserInk)
            .background(Color.poserPage)
        }
        .tint(.poserLink)
    }

    private var emptyPage: some View {
        VStack(spacing: 8) {
            StickerBlanks(scale: 0.9)
            Text("No stickers yet").font(.poser(22, .semibold)).accessibilityAddTraits(.isHeader)
                .padding(.top, 12)
            Text(bestTakes.isEmpty ? "Take a shot, then peel yourself off it." : "Peel one off a photo and stick it here.")
                .font(.poser(17)).foregroundStyle(paper.secondary)
            FilledAction(bestTakes.isEmpty ? "Pick a pose" : "Peel your first sticker") {
                if bestTakes.count > 1 { adding = true }
                else if let shot = bestTakes.first { withoutSlide { peel = shot } }
                else { onBrowse() }
            }
            .frame(maxWidth: 350)
            .padding(.top, 12)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }
}

private struct StickerSheetPreview: View {
    private func drawnWidth(_ image: UIImage, _ place: StickerPlacement) -> CGFloat {
        image.size.fitted(in: CGRect(origin: .zero, size: place.size)).width
    }

    let shots: [CompletedShot]
    @EnvironmentObject private var profile: UserProfileStore
    @EnvironmentObject private var store: ShootStore
    @EnvironmentObject private var accounts: AccountStore
    @Environment(\.colorScheme) private var scheme
    @State private var sheet: UIImage?
    @State private var data: Data?
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 20) {
            Text("Share your stickers").font(.poser(20, .semibold)).accessibilityAddTraits(.isHeader)
            if let sheet, let data {
                ScrollView {
                    Image(uiImage: sheet).resizable().scaledToFit()
                        .frame(width: 200)
                        .frame(minHeight: 500, alignment: .top)
                        .background { PaperSheet(paper: profile.paper) }
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .accessibilityLabel("Complete sticker sheet preview")
                }
                .scrollIndicators(.hidden)
                .frame(width: 200)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .shadow(color: .black.opacity(0.18), radius: 11, y: 4)
                ShareImageButton(title: "Share", data: data, image: sheet)
            } else if loaded {
                Text("No pictures to share").font(.poser(22, .semibold)).frame(maxHeight: .infinity)
            } else {
                ProgressView("Preparing your sticker sheet").font(.poser(17)).frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 34)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .foregroundStyle(Color.poserInk)
        .presentationBackground(Color.poserSheet)
        .presentationCornerRadius(36)
        .presentationDetents([.height(666), .large])
        .presentationDragIndicator(.visible)
        .task(id: scheme) {
            var images: [UUID: UIImage] = [:]
            for shot in shots {
                guard !Task.isCancelled else { return }
                images[shot.id] = await StickerRenderer.cutout(at: store.stickerURL(for: shot))?.image ?? store.photoThumbnail(for: shot)
            }
            // The page is drawn in one go, so every edge has to be ready first.
            for shot in shots {
                guard let image = images[shot.id], let place = shot.placement else { continue }
                _ = await StickerEdge.draw(image, width: drawnWidth(image, place))
            }
            if profile.avatarIsSticker, let image = profile.avatarImage {
                let place = profile.profile.look?.place ?? .filling(image.size, sticker: true)
                _ = await StickerEdge.draw(image, width: place.width * 92, edge: ProfileAvatar.edge(92))
            }
            loaded = true
            guard !Task.isCancelled, !images.isEmpty else { return }
            // Whole points, or the last row of pixels is left half empty.
            let height = (StickerPlacement.pageHeight(shots.compactMap(\.placement)) + 188).rounded(.up)
            let renderer = ImageRenderer(content: VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 18) {
                    ProfileAvatar(profile, size: 92)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(profile.profile.displayName).font(.poser(34, .bold)).tracking(-0.7)
                            .lineLimit(2).minimumScaleFactor(0.5)
                        if let username = accounts.account?.username {
                            Text("@\(username)").font(.poser(17)).foregroundStyle(profile.paper.secondary)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .frame(width: StickerPlacement.pageWidth, height: 112, alignment: .bottomLeading)
                StickerPage(placed: shots) { shot in
                    if let image = images[shot.id], let place = shot.placement {
                        StickerArt(image: image, width: drawnWidth(image, place)).scaledToFit().stickerShadow()
                    }
                }
            }
            .foregroundStyle(Color.poserInk)
            .padding(.vertical, 28)
            .frame(height: height, alignment: .top)
            .background { PaperSheet(paper: profile.paper) }
            .clipped()
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, .large))
            renderer.scale = min(2, 9000 / height)
            renderer.isOpaque = true
            sheet = renderer.uiImage
            data = sheet?.pngData()
        }
    }
}

enum DeletionSummary {
    static func text(shots: Int, saved: Int, boards: Int = 0, pending: Int, signedIn: Bool = false, othersHidden: Bool = false) -> String {
        var parts: [String] = []
        if shots > 0 { parts.append(shots == 1 ? "1 shot" : "\(shots) shots") }
        if saved > 0 { parts.append(saved == 1 ? "1 saved pose" : "\(saved) saved poses") }
        if boards > 0 { parts.append(boards == 1 ? "1 board" : "\(boards) boards") }
        if pending > 0 { parts.append(pending == 1 ? "1 photo that needs a look" : "\(pending) photos that need a look") }
        parts.append(signedIn ? "your picture and stickers" : "your name, picture and stickers")
        let account = signedIn ? " You’ll still have your account." : othersHidden ? " Photos in an account that’s logged out stay too." : ""
        return "This removes \(parts.joined(separator: ", ")), recent searches and favorite places. Photos you saved to your library stay there.\(account) You can’t undo this."
    }
}

private struct PoserSettings: View {
    let onSignOut: () -> Void
    @EnvironmentObject private var store: ShootStore
    @EnvironmentObject private var profile: UserProfileStore
    @EnvironmentObject private var inspiration: InspirationStore
    @EnvironmentObject private var likes: ReferenceLikeStore
    @EnvironmentObject private var accounts: AccountStore
    @EnvironmentObject private var sharing: SharingStore
    @AppStorage("poser.appearance") private var appearance = "system"
    @AppStorage("poser.autoSave") private var autoSave = false
    @AppStorage("poser.recentSearches") private var recent = Data()
    @State private var confirming = false
    @State private var failed = false
    @State private var joining = false
    @State private var leaving = false
    @State private var problem: String?

    private static let licenses = [("BodyPose-LICENSE", ""), ("Libraries-LICENSE", ""), ("OFL", "Fonts")]
        .compactMap { name, folder in Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: folder) }
        .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        .joined(separator: "\n\n\n")

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
    private var storage: String { ByteCountFormatter.string(fromByteCount: store.storageSize(), countStyle: .file) }

    var body: some View {
        SettingsPage(title: "Settings") {
            VStack(alignment: .leading, spacing: 0) {
                if accounts.offered {
                    heading("Account").padding(.top, 22)
                    if let account = accounts.account {
                        NavigationLink { AccountSettings() } label: {
                            SettingsLink(account.username.map { "@\($0)" } ?? account.email ?? account.method.title)
                        }
                        Button { leaving = true } label: {
                            SettingsRow { Text("Log out"); Spacer() }
                        }
                    } else {
                        Button { joining = true } label: { SettingsLink("Make an account or log in") }
                    }
                }
                heading("General").padding(.top, 22)
                SettingsRow { Toggle("Also save shots to Photos", isOn: $autoSave).tint(.poserBlue) }
                SettingsRow {
                    Text("Appearance").accessibilityHidden(true)
                    Spacer()
                    // The menu grows out of its label, so the label is only the value and the row stays put.
                    Menu {
                        Picker("Appearance", selection: $appearance) {
                            Text("System").tag("system")
                            Text("Light").tag("light")
                            Text("Dark").tag("dark")
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(appearance.capitalized).font(.poser(17)).foregroundStyle(Color.poserSecondary)
                            Icon(name: "next", size: 18).rotationEffect(.degrees(90)).foregroundStyle(Color(white: 0.56))
                        }
                        .frame(minWidth: 44, minHeight: 49, alignment: .trailing)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Appearance")
                    .accessibilityValue(appearance.capitalized)
                    // VoiceOver sees the whole row, but only its end opens the menu.
                    .accessibilityActivationPoint(UnitPoint(x: 0.92, y: 0.5))
                }

                heading("Your stuff").padding(.top, 22)
                NavigationLink {
                    SettingsText(title: "Shots on this phone",
                                 text: "\(storage) used by your shots and their pose references. Manage individual takes in Shots.")
                } label: { SettingsLink("Shots on this phone", value: storage) }
                Button { confirming = true } label: {
                    SettingsRow { Text("Delete everything").foregroundStyle(Color.poserDelete); Spacer() }
                }
                Text(accounts.account == nil ? "Your shots and saved poses stay on this phone." : "Your shots and saved poses are only on this phone. They’re hidden when you log out.")
                    .font(.poser(15)).lineSpacing(2).foregroundStyle(Color.poserSecondary)
                    .padding(.top, 10)

                heading("Help").padding(.top, 22)
                if sharing.on { NavigationLink { SafetySettings() } label: { SettingsLink("Privacy and safety") } }
                NavigationLink {
                    SettingsText(title: "How Poser works",
                                 text: "Pick a pose or scan a place for ideas. Line up the photo with the pose you chose, then take as many shots as you like. In Shots, pick a best take for each pose, then peel the sticker off it and put it anywhere on your page.")
                } label: { SettingsLink("How Poser works") }
                if let feedback = URL(string: "https://github.com/Neal-Kotval/Poser/issues/new") {
                    Link(destination: feedback) { SettingsLink("Send feedback on GitHub") }
                }
                NavigationLink {
                    SettingsText(title: "Privacy policy",
                                 text: "Poser keeps your shots, saved poses, favorite places, profile and recent searches on this phone. It uses the camera to help you line up a pose, and processes photos on your device. Photo Library access is used when you choose a photo or save one to Photos. If you share a link to Poser, it opens that page to get the photo. When you share, you choose where your image goes. You can remove Poser’s local data in Settings.\(accounts.offered ? " If you make an account, your email, name and username are stored online with Firebase, a Google service. Making one doesn’t upload your photos. Each account has its own shots, saved poses, stickers and profile on this phone, hidden while it’s logged out. Delete everything only removes what you can see, so log in to an account first to remove its photos. You can delete your account in Settings, and its photos stay on this phone." : "")\(sharing.on ? " Photos you add to Poses are stored there too, without where they were taken, and shown to everyone once they have been checked, first by software running on GitHub, which doesn’t keep them, and then by a person. Before you share, Apple asks if we can know whether you’re 18 or older. We don’t get your birthday or store the answer. You can remove them any time, and deleting your account removes them all. If you report a photo, we keep what you write so we can handle it." : "")")
                } label: { SettingsLink("Privacy policy") }
                NavigationLink { SettingsText(title: "Licenses", text: Self.licenses) } label: { SettingsLink("Licenses") }

                VStack(spacing: 2) {
                    SleepyPigeon(height: 84)
                    Text("Poser \(version)").font(.poser(13)).foregroundStyle(Color.poserSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
            }
        }
        .fullScreenCover(isPresented: $joining) { AccountCover() }
        .alert("Log out?", isPresented: $leaving) {
            Button("Cancel", role: .cancel) {}
            Button("Log out", action: signOut)
        } message: {
            Text("Your shots, saved poses and stickers stay on this phone, hidden until you log in\(accounts.account?.username.map { " to @\($0)" } ?? "") again.")
        }
        .alert("Couldn’t log out", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: {
            Text(problem ?? "")
        }
        .alert("Delete everything?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: clear)
        } message: {
            Text(DeletionSummary.text(shots: store.shots.count, saved: inspiration.items.count + likes.likedIDs.count, boards: likes.boards.count, pending: inspiration.pending.count, signedIn: accounts.account != nil, othersHidden: accounts.hidden != .nothing))
        }
        .alert("Some data couldn’t be deleted", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try Delete everything again to remove the remaining data.")
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.poser(20, .semibold)).foregroundStyle(Color.poserInk)
            .accessibilityAddTraits(.isHeader)
    }

    private func signOut() {
        Task {
            do {
                try await accounts.signOut()
                onSignOut()
            } catch {
                problem = AccountError.message(for: error)
            }
        }
    }

    private func clear() {
        var incomplete = false
        for erase in [store.clearShots, inspiration.clearSaved, profile.clearProfile] {
            do { try erase() }
            catch { incomplete = true }
        }
        if let name = accounts.account?.name { profile.updateDisplayName(name) }
        likes.clearSaved()
        for key in ["poser.places", "poser.suggested"] { UserDefaults.standard.removeObject(forKey: key) }
        recent = (try? JSONEncoder().encode([String]())) ?? Data()
        failed = incomplete
    }
}

struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.poser(34, .bold)).tracking(-0.7)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 14)
                content()
            }
            .buttonStyle(.poser)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .frame(maxWidth: 650, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .font(.poser(17, .medium))
        .background(Color.poserPage)
        .foregroundStyle(Color.poserInk)
        .safeAreaInset(edge: .top, alignment: .leading, spacing: 0) {
            ReviewCircle("Back", symbol: "back") { dismiss() }
                .padding(.leading, 16)
                .padding(.top, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.poserPage)
        }
        .navigationBarHidden(true)
    }
}

struct SettingsRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 6, content: content)
            .frame(maxWidth: .infinity, minHeight: 49, alignment: .leading)
            .overlay(alignment: .bottom) { Color.poserLine.frame(height: 1).offset(y: 1) }
            .padding(.bottom, 1)
            .contentShape(Rectangle())
    }
}

struct SettingsLink: View {
    let title: String
    let value: String?

    init(_ title: String, value: String? = nil) {
        self.title = title
        self.value = value
    }

    var body: some View {
        SettingsRow {
            Text(title)
            Spacer()
            if let value { Text(value).font(.poser(17)).foregroundStyle(Color.poserSecondary) }
            Icon(name: "next", size: 18).foregroundStyle(Color(white: 0.56))
        }
    }
}

private struct SettingsText: View {
    let title: String
    let text: String

    var body: some View {
        SettingsPage(title: title) {
            Text(text).font(.poser(17)).lineSpacing(3).padding(.top, 14)
        }
    }
}
