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
    let onProfile: () -> Void
    let onBrowse: () -> Void

    @EnvironmentObject private var store: ShootStore
    @EnvironmentObject private var profile: UserProfileStore

    var body: some View {
        let days = store.outings
        GeometryReader { geometry in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    HStack {
                        Text("Shots").font(.poser(34, .bold)).tracking(-0.7)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button(action: onProfile) {
                            ProfileAvatar(image: profile.avatarImage, sticker: profile.avatarIsSticker, initials: profile.initials, size: 46)
                        }
                        .buttonStyle(.poser)
                        .accessibilityLabel("Profile")
                    }
                    if days.isEmpty {
                        emptyShots(width: geometry.size.width)
                    } else {
                        ForEach(days) { day in
                            daySection(day)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 22)
                .frame(maxWidth: 650)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.poserPage)
        .foregroundStyle(Color.poserInk)
    }

    private func daySection(_ day: ShotOuting) -> some View {
        let rows = ShotRows.split(day.poses)
        return DayBlock(rows: rows.map(\.count)) {
            Text(shotDay(day.date)).font(.poser(17, .semibold)).accessibilityAddTraits(.isHeader)
            ForEach(Array(rows.enumerated()), id: \.element[0].id) { index, row in
                ForEach(row) { pose in
                    ShotCover(pose: pose, wide: row.count == 1,
                              shape: ShotRows.shape(first: index == 0, last: index == rows.count - 1,
                                                    left: pose.id == row.first?.id, right: pose.id == row.last?.id),
                              transition: transition, onOpen: onOpen, onPeel: onPeel)
                        .id(pose.best.id)
                }
            }
        }
    }

    private func emptyShots(width: CGFloat) -> some View {
        let scale = min(width, 540) / 390
        return VStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                StickerBlanks(scale: scale)
                PigeonView(.wave, height: 158 * scale)
                    .offset(x: 122 * scale, y: 280 * scale)
            }
            .frame(width: 390 * scale, height: 450 * scale, alignment: .topLeading)
            .accessibilityHidden(true)
            Text("No shots yet").font(.poser(34, .bold)).tracking(-0.7)
                .accessibilityAddTraits(.isHeader)
            Text("Your photos show up here, grouped by day.")
                .font(.poser(17)).foregroundStyle(Color.poserSecondary)
            FilledAction("Pick a pose", action: onBrowse).padding(.top, 12).padding(.horizontal, 20)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, -20)
        .padding(.top, 4)
    }

}

/// Lays a day's photos out as one block, with every row filled from edge to edge.
enum ShotRows {
    static func split<Item>(_ items: [Item]) -> [[Item]] {
        var pairs = items.count == 1 ? 0 : (3 - items.count % 3) % 3
        var rows: [[Item]] = []
        var rest = items[...]
        while !rest.isEmpty {
            rows.append(Array(rest.prefix(pairs > 0 ? 2 : 3)))
            rest = rest.dropFirst(pairs > 0 ? 2 : 3)
            pairs -= 1
        }
        return rows
    }

    /// The best take leads across the full width. Two takes sit side by side instead.
    static func led<Item>(by lead: Item, _ items: [Item]) -> [[Item]] where Item: Identifiable {
        items.count < 3 ? split(items) : [[lead]] + split(items.filter { $0.id != lead.id })
    }

    static func shape(first: Bool, last: Bool, left: Bool, right: Bool) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: first && left ? 20 : 0, bottomLeadingRadius: last && left ? 20 : 0,
                               bottomTrailingRadius: last && right ? 20 : 0, topTrailingRadius: first && right ? 20 : 0)
    }

    static func aspect(_ count: Int) -> CGFloat { count == 1 ? 1.2 : count == 2 ? 0.8 : 0.76 }

    /// Whole points only. iOS rounds a held photo to whole points, so any other size changes as it lands.
    static func frames(_ rows: [Int], width: CGFloat, gap: CGFloat = 2) -> [CGRect] {
        var frames: [CGRect] = []
        var y: CGFloat = 0
        for count in rows {
            let room = width.rounded(.down) - gap * CGFloat(count - 1)
            let height = (room / CGFloat(count) / aspect(count)).rounded()
            var x: CGFloat = 0
            for index in 0..<count {
                let end = (room * CGFloat(index + 1) / CGFloat(count)).rounded() + gap * CGFloat(index)
                frames.append(CGRect(x: x, y: y, width: end - x, height: height))
                x = end + gap
            }
            y += height + gap
        }
        return frames
    }

    /// How much of the hidden height goes above the frame, so the person stays in it. When they don't fit, their head does.
    static func top(person: ClosedRange<CGFloat>, visible: CGFloat) -> CGFloat {
        guard visible < 1 else { return 0.5 }
        let height = person.upperBound - person.lowerBound
        let start = height + 0.1 <= visible ? (person.lowerBound + person.upperBound - visible) / 2 : person.lowerBound - 0.05
        return min(1, max(0, start / (1 - visible)))
    }
}

/// A day's name with its photos under it.
private struct DayBlock: Layout {
    let rows: [Int]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 362
        return CGSize(width: width, height: top(subviews, width) + (ShotRows.frames(rows, width: width).last?.maxY ?? 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
        let top = top(subviews, bounds.width)
        for (photo, frame) in zip(subviews.dropFirst(), ShotRows.frames(rows, width: bounds.width)) {
            photo.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + top + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func top(_ subviews: Subviews, _ width: CGFloat) -> CGFloat {
        subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil)).height.rounded(.up) + 9
    }
}

private struct ShotCover: View {
    let pose: ShotPose
    let wide: Bool
    let shape: UnevenRoundedRectangle
    let transition: Namespace.ID
    let onOpen: (CompletedShot) -> Void
    let onPeel: (CompletedShot) -> Void

    @EnvironmentObject private var store: ShootStore
    @State private var top: CGFloat = 0.3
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
                    if let image { CoverPhoto(thumbnail: image, url: store.photoURL(for: shot), top: top) }
                }
                .overlay(alignment: .bottomLeading) {
                    if pose.takes.count > 1 {
                        Text("\(pose.takes.count)").font(.poser(13, .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .frame(minWidth: 24, minHeight: 24)
                            .background(.black.opacity(0.55), in: Capsule())
                            .padding(8)
                    }
                }
                .clipShape(shape)
                .contentShape(Rectangle())
                .contentShape(.contextMenuPreview, shape)
        }
        .buttonStyle(PoserPressStyle(onPress: { hold.press(shot.id) }))
        .closesHold($hold)
        .accessibilityLabel(takeLabel(pose.takes.count))
        .accessibilityHint("Opens takes for this pose")
        .accessibilityAction(named: Text("Peel sticker")) { onPeel(shot) }
        .contextMenu {
            Button("Peel sticker", image: .iconPeel) { onPeel(shot) }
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
        .keepsPerson(in: image, wide: wide, top: $top)
    }

    private func still(_ image: UIImage?) -> some View {
        Color.poserTile
            .overlay { if let image { CroppedShot(image: image, top: top) } }
            .clipShape(shape)
    }
}

private struct ShotPicture: View {
    let shot: CompletedShot
    let wide: Bool
    @EnvironmentObject private var store: ShootStore
    @State private var top: CGFloat = 0.3

    var body: some View {
        let image = store.photoThumbnail(for: shot)
        Color.poserTile
            .overlay { if let image { CoverPhoto(thumbnail: image, url: store.photoURL(for: shot), top: top) } }
            .keepsPerson(in: image, wide: wide, top: $top)
    }
}

private extension View {
    /// Moves the crop to the person. Only a wide photo hides enough to lose someone.
    func keepsPerson(in image: UIImage?, wide: Bool, top: Binding<CGFloat>) -> some View {
        task(id: wide) {
            guard wide, let image, let picture = image.cgImage else { return }
            let visible = image.size.width / ShotRows.aspect(1) / image.size.height
            let person = await Task.detached(priority: .userInitiated) { () -> CGRect? in
                let request = VNDetectHumanRectanglesRequest()
                request.upperBodyOnly = false
                try? VNImageRequestHandler(cgImage: picture).perform([request])
                return request.results?.map(\.boundingBox).max { $0.width * $0.height < $1.width * $1.height }
            }.value
            guard let person, !Task.isCancelled else { return }
            withAnimation(.poserFade) { top.wrappedValue = ShotRows.top(person: (1 - person.maxY)...(1 - person.minY), visible: visible) }
        }
    }
}

private struct CoverPhoto: View {
    let thumbnail: UIImage
    let url: URL
    var top: CGFloat = 0.5
    @State private var sharp: UIImage?

    var body: some View {
        CroppedShot(image: sharp ?? thumbnail, top: top)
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
    let fromCamera: Bool
    let onShoot: (PoseChoice) -> Void
    /// The Shots cover this photo belongs to, so closing shrinks back into the right one.
    let onShow: (UUID) -> Void
    let onClose: () -> Void

    @EnvironmentObject private var store: ShootStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var appearance
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var original: ShotOuting?
    @State private var active: UUID?
    @State private var surface: ReviewSurface = .take
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var deleted: [CompletedShot] = []
    @State private var beforeDelete: UUID?
    @State private var phaseError: String?
    @State private var preview: ReviewPreview?
    @State private var peeling: CompletedShot?
    @State private var pulled: PulledSticker?
    @State private var paging = false
    @State private var lift: Lift?
    @State private var plain = false
    @State private var tiles: [UUID: CGRect] = [:]
    @State private var dragged: Set<UUID> = []
    @State private var dragSelects: Bool?
    @State private var frames = ScreenFrames()
    @State private var flight: TakeFlight?

    private enum ReviewSurface { case take, grid }
    /// Photos stay plain until someone asks to peel one.
    private enum Lift { case preparing, ready, failed }
    private enum ReviewPreview: String, Identifiable {
        case reference, share
        var id: Self { self }
    }

    init(shotID: UUID, fromCamera: Bool, onShoot: @escaping (PoseChoice) -> Void,
         onShow: @escaping (UUID) -> Void = { _ in }, onClose: @escaping () -> Void) {
        self.shotID = shotID
        self.fromCamera = fromCamera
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
        .environment(\.colorScheme, fromCamera ? .dark : appearance)
        .onAppear(perform: start)
        .onChange(of: currentPose?.best.id) { _, cover in if let cover { onShow(cover) } }
        .onChange(of: active) { lift = nil }
        .onDisappear { if !deleted.isEmpty { store.finishDeletion() } }
        .sheet(item: $preview) { mode in
            if let shot = currentShot {
                if mode == .reference, let image = store.reference(for: shot) {
                    NavigationStack {
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.poserPage)
                            .navigationTitle("Pose reference")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { preview = nil } } }
                            .accessibilityLabel("Pose reference photo")
                    }
                } else if let photo = store.photo(for: shot) {
                    ShotSharePreview(photo: photo, url: store.photoURL(for: shot), exportURL: store.exportURL(for: shot))
                }
            }
        }
        .fullScreenCover(item: $peeling) { shot in
            PeelView(shot: shot)
        }
        .fullScreenCover(item: $pulled) { PeelView($0) }
        .alert("Couldn’t update shots", isPresented: errorBinding) {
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
                        .frame(height: max(245, full - 264))
                        .zIndex(1)
                    VStack(spacing: 14) {
                        let title = switch lift {
                        case .preparing: "Cutting out the sticker"
                        case .ready: "Pull the corner to peel"
                        case .failed: "Couldn’t make a sticker"
                        case nil: shot.isBest == true ? "Your best take" : pose.closest?.id == shot.id && pose.takes.count > 1 ? "Closest to the pose" : " "
                        }
                        Text(title)
                            .font(.poser(22, .semibold)).tracking(-0.4)
                            .id(title)
                            .transition(reduceMotion || shot.isBest != true || lift != nil ? .opacity : .asymmetric(insertion: .scale(scale: 1.25).combined(with: .opacity), removal: .opacity.animation(.easeOut(duration: 0.08))))
                            .accessibilityHidden(title == " ")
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
                            ReviewCircle("Share take", symbol: "share", size: 54) { preview = .share }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                    }
                    .padding(.top, 18)
                    .padding(.bottom, 34)
                    .animation(reduceMotion ? .poserFade : .poserRise, value: shot.id)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .ignoresSafeArea()
        }
        .background(Color.poserPage.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: active)
    }

    private func takePhoto(_ shot: CompletedShot, pose: ShotPose, top: CGFloat, screen: CGSize) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
                ForEach(dayShots) { take in
                    TakePage(shot: take, isSticker: lift == .ready && take.id == shot.id)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .clipShape(.rect(bottomLeadingRadius: 32, bottomTrailingRadius: 32))
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.poserFade) { plain.toggle() } }
                        .onLongPressGesture { if lift == nil { toggleLift() } }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollPosition(id: Binding(get: { active }, set: { if let id = $0 { active = id } }))
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            guard !frame.isEmpty else { return }
            if flight != nil, flight?.to == nil { flight?.to = frame }
        }
        .opacity(flight == nil ? 1 : 0)
        .accessibilityHidden(true)
        .onScrollPhaseChange { _, phase in withAnimation(.easeOut(duration: 0.12)) { paging = phase != .idle } }
        .overlay(alignment: .topLeading) {
            if lift != nil, lift != .failed, !paging, flight == nil, pulled == nil {
                PeelCorner(shot: shot, url: store.photoURL(for: shot), size: screen, photoHeight: max(245, screen.height - 264), top: top) { ready in
                    withAnimation(.poserFade) { lift = ready ? .ready : .failed }
                } onPulled: { sticker in
                    withoutSlide { pulled = sticker }
                    lift = nil
                }
                .id(shot.id)
            }
        }
        .overlay(alignment: .top) {
            HStack(alignment: .top, spacing: 10) {
                ReviewCircle(fromCamera ? "Close review" : "Back to Shots", symbol: fromCamera ? "close" : "back", overPhoto: true) { back() }
                ReviewCircle("All takes", symbol: "poses", overPhoto: true) {
                    lift = nil
                    show(.grid)
                }
                Spacer()
                if let reference = store.referenceThumbnail(for: shot) {
                    Button { preview = .reference } label: {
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

    private func toggleLift() {
        withAnimation(.poserFade) { lift = lift == nil ? .preparing : nil }
    }

    private func takeStrip(active id: UUID) -> some View {
        let shots = dayShots
        let closest = Set((currentOuting?.poses ?? []).filter { $0.takes.count > 1 }.compactMap { $0.closest?.id })
        return ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(Array(shots.enumerated()), id: \.element.id) { index, shot in
                        Button { withAnimation(reduceMotion ? .poserFade : .poserRise) { active = shot.id } } label: {
                            tile(shot, closest: closest.contains(shot.id), selected: shot.id == id)
                                .frame(width: shot.id == id ? 62 : 52, height: shot.id == id ? 82 : 70)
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
                .frame(height: 96)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .onChange(of: id, initial: true) {
                if reduceMotion { reader.scrollTo(id, anchor: .center) }
                else { withAnimation(.easeOut(duration: 0.2)) { reader.scrollTo(id, anchor: .center) } }
            }
        }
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
                ContentUnavailableView(deleted.isEmpty ? "Shot unavailable" : "No takes left", systemImage: "photo.on.rectangle")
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
                                 fill: Color(red: 0.851, green: 0.176, blue: 0.227)) { delete(selection) }
                    if includesBest {
                        Text("Includes your best take").font(.poser(15)).foregroundStyle(Color.poserDelete)
                    }
                }
                if !selecting, fromCamera, let shot = currentShot ?? original?.shots.first(where: { $0.id == shotID }) {
                    FilledAction("Keep shooting") { shootAgain(shot) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 4)
        }
    }

    private func poseSection(_ pose: ShotPose) -> some View {
        let rows = ShotRows.led(by: pose.best, pose.takes)
        return DayBlock(rows: rows.map(\.count)) {
            HStack {
                Text(takeLabel(pose.takes.count)).font(.poser(17, .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if !selecting {
                    Button("Shoot again") { shootAgain(pose.best) }
                        .font(.poser(15, .semibold)).foregroundStyle(Color.poserLink)
                        .buttonStyle(.poser)
                }
            }
            .frame(minHeight: 32)
            ForEach(Array(rows.enumerated()), id: \.element[0].id) { index, row in
                ForEach(row) { shot in
                    let shape = ShotRows.shape(first: index == 0, last: index == rows.count - 1,
                                               left: shot.id == row.first?.id, right: shot.id == row.last?.id)
                    take(shot, in: pose, wide: row.count == 1, shape: shape)
                }
            }
        }
        .id(pose.id)
    }

    private func take(_ shot: CompletedShot, in pose: ShotPose, wide: Bool, shape: UnevenRoundedRectangle) -> some View {
        let picked = selection.contains(shot.id)
        let badge = pose.badge(for: shot)
        return Button {
            if selecting { toggleSelection(shot.id) } else { open(shot, from: "grid-\(shot.id)") }
        } label: {
            ShotPicture(shot: shot, wide: wide)
                .overlay(alignment: .bottomLeading) {
                    if let badge {
                        Text(badge == .best ? "Best" : "Closest").font(.poser(13, .semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(.white, in: Capsule()).padding(8)
                    }
                }
                .overlay(alignment: .topTrailing) { if picked { pickedMark.padding(8) } }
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

    private var pickedMark: some View {
        Icon(name: "check", size: 15).foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(Color.poserBlue, in: Circle())
            .background(Circle().fill(.white).padding(-2))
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
            ReviewCircle(fromCamera ? "Back to camera" : "Back to Shots", symbol: "back", action: back)
            Text(title).font(.poser(28, .bold)).tracking(-0.55)
                .lineLimit(1).minimumScaleFactor(0.4)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if trailingEnabled {
                Button(trailing, action: action).font(.poser(17, .semibold))
                    .lineLimit(1).minimumScaleFactor(0.4)
                    .foregroundStyle(Color.poserLink).frame(minWidth: 44, minHeight: 44)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 22)
        .padding(.top, 15)
    }

    private func tile(_ shot: CompletedShot, closest: Bool, selected: Bool) -> some View {
        Color.poserTile
            .aspectRatio(0.75, contentMode: .fit)
            .overlay {
                if let image = store.photoThumbnail(for: shot) { CroppedShot(image: image) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .topTrailing) { if shot.isBest == true { pickedMark.padding(6) } }
            .overlay {
                // Always there, because a view being removed keeps its old size while the photo shrinks.
                RoundedRectangle(cornerRadius: selected ? 14.5 : 10)
                    .stroke(Color.poserLink, lineWidth: selected ? 3 : 0)
                    .padding(selected ? -4.5 : 0)
                    .opacity(selected ? 1 : 0)
            }
            .overlay(alignment: .bottom) {
                if closest {
                    Circle().fill(Color.poserLink).frame(width: 6, height: 6)
                        .offset(y: selected ? 16 : 12)
                        .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                }
            }
            .accessibilityHidden(true)
    }

    private var undoBar: some View {
        HStack {
            Text("\(takeLabel(deleted.count)) deleted").font(.poser(16, .medium))
            Spacer(minLength: 8)
            Button("Undo") {
                withAnimation(reduceMotion ? .poserFade : .poserRise) { perform {
                    try store.undoDeletion()
                    active = beforeDelete
                    deleted = []
                } }
            }
            .font(.poser(16, .semibold))
            .frame(minWidth: 44, minHeight: 44)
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
            phaseError = "The pose reference is unavailable."
            return
        }
        onShoot(PoseChoice(id: shot.poseID, image: photo))
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() }
        catch { phaseError = "Try again. \(error.localizedDescription)" }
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
            .clipShape(.rect(bottomLeadingRadius: 32 * progress, bottomTrailingRadius: 32 * progress))
            .position(x: start.midX + (end.midX - start.midX) * progress - origin.x,
                      y: start.midY + (end.midY - start.midY) * progress - origin.y)
    }
}

private struct TakePage: View {
    let shot: CompletedShot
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
                    Image(uiImage: sticker.image).resizable()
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
            let made = await StickerRenderer.cutout(at: store.photoURL(for: shot))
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

private func takeLabel(_ count: Int) -> String { count == 1 ? "1 take" : "\(count) takes" }

func shotDay(_ date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return "Today" }
    if calendar.isDateInYesterday(date) { return "Yesterday" }
    if let recent = calendar.date(byAdding: .day, value: -6, to: Date()), date >= recent {
        return date.formatted(.dateTime.weekday(.wide))
    }
    return date.formatted(.dateTime.month(.abbreviated).day().year())
}

private struct CroppedShot: View {
    let image: UIImage
    /// How much of the hidden height is above the frame.
    var top: CGFloat = 0.5

    var body: some View {
        GeometryReader { geometry in
            let room = geometry.size
            let scale = max(room.width / image.size.width, room.height / image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            Image(uiImage: image).resizable().interpolation(.high)
                .frame(width: size.width, height: size.height)
                .offset(x: (room.width - size.width) / 2, y: (room.height - size.height) * top)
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
                .background(overPhoto ? Color.black.opacity(0.5) : .poserTile, in: Circle())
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
    var height: CGFloat = 54

    var body: some View {
        Text(title).font(.poser(17, .semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: height)
            .foregroundStyle(quiet ? Color.poserInk : .white)
            .background(quiet ? Color.poserTile : fill, in: Capsule())
    }
}

struct ShareImage: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { value in value.data }
    }
}

private struct SharePhoto: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .jpeg) { value in value.data }
    }
}

struct ShotSharePreview: View {
    let photo: UIImage
    let url: URL
    let exportURL: URL
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var sticker: UIImage?
    @State private var photoData: Data?
    @State private var stickerData: Data?
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Text("Share").font(.poser(20, .semibold)).accessibilityAddTraits(.isHeader)
                HStack(spacing: 14) {
                    CroppedShot(image: photo)
                        .frame(width: 150, height: 224)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .frame(maxWidth: .infinity)
                    if let sticker {
                        Image(uiImage: sticker).resizable().scaledToFit()
                            .stickerShadow()
                            .frame(height: 224)
                            .frame(maxWidth: .infinity)
                    } else if !loaded {
                        ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Preparing sticker")
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(sticker == nil ? "Photo preview" : "Photo and sticker preview")
                if let photoData {
                    let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 14))
                    layout {
                        ShareLink(item: SharePhoto(data: photoData), preview: SharePreview("Photo", image: Image(uiImage: photo))) {
                            FilledActionLabel(title: "Share photo", height: 50)
                        }
                        .buttonStyle(.poser)
                        if let sticker, let stickerData {
                            ShareImageButton(title: "Share sticker", data: stickerData, image: sticker, height: 50)
                        }
                    }
                }
                SaveButton(file: exportURL, title: "Save photo to Photos")
            }
            .padding(.horizontal, 20)
            .padding(.top, 34)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Color.poserInk)
        .presentationBackground(Color.poserSheet)
        .presentationCornerRadius(36)
        .presentationDetents(textSize.isAccessibilitySize ? [.large] : [.height(436)])
        .presentationDragIndicator(.visible)
        .task {
            let file = exportURL
            photoData = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: file) }.value
            sticker = await StickerRenderer.cutout(at: url)?.image
            guard !Task.isCancelled else { return }
            stickerData = sticker?.pngData()
            loaded = true
        }
    }
}

struct ShareImageButton: View {
    let title: String
    let data: Data
    let image: UIImage
    var height: CGFloat = 54

    var body: some View {
        ShareLink(item: ShareImage(data: data), preview: SharePreview(title, image: Image(uiImage: image))) {
            FilledActionLabel(title: title, height: height)
        }
        .buttonStyle(.poser)
    }
}

struct SaveButton: View {
    let file: URL
    let title: String
    @State private var saving = false
    @State private var notice: String?

    var body: some View {
        Button {
            saving = true
            let finish: (Bool) -> Void = { success in
                saving = false
                notice = success ? "Saved to Photos" : "Couldn’t save to Photos. Your shot is still in Poser."
            }
            PhotoLibrarySaver.save(file, completion: finish)
        } label: {
            Text(saving ? "Saving…" : title).font(.poser(17, .semibold)).frame(minHeight: 44)
        }
        .disabled(saving)
        .foregroundStyle(Color.poserLink)
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK") { notice = nil }
        }
    }
}

private struct ProfileAvatar: View {
    let image: UIImage?
    var sticker = false
    let initials: String
    let size: CGFloat
    var selected = false

    var body: some View {
        Circle().fill(Color.poserAvatar)
            .overlay {
                if let image, !sticker {
                    Image(uiImage: image).resizable().scaledToFill().clipShape(Circle())
                } else if image == nil {
                    Text(initials).font(.poser(size > 60 ? 28 : 17, .semibold))
                        .foregroundStyle(Color.poserInk)
                        .minimumScaleFactor(0.45).lineLimit(1)
                }
            }
            .frame(width: size, height: size)
            .overlay {
                if selected { Circle().stroke(Color.poserLink, lineWidth: 3).padding(-4.5) }
            }
            .overlay(alignment: .bottom) {
                if let image, sticker {
                    Color.clear
                        .frame(width: size, height: size * 1.16)
                        .overlay(alignment: .top) {
                            Image(uiImage: image).resizable().stickerShadow()
                                .frame(width: size * 1.05, height: size * 1.05 * image.size.height / max(1, image.size.width))
                                .offset(x: -size * 0.03)
                        }
                        .clipShape(.rect(bottomLeadingRadius: size / 2, bottomTrailingRadius: size / 2))
                }
            }
            .accessibilityHidden(true)
    }
}

struct ProfileHeader: View {
    var onEdit: (() -> Void)?
    @EnvironmentObject private var profile: UserProfileStore

    var body: some View {
        HStack(alignment: .bottom, spacing: 18) {
            ProfileAvatar(image: profile.avatarImage, sticker: profile.avatarIsSticker, initials: profile.initials, size: 92)
            VStack(alignment: .leading, spacing: 0) {
                Text(profile.profile.displayName).font(.poser(34, .bold)).tracking(-0.7)
                    .accessibilityAddTraits(.isHeader)
                Button { onEdit?() } label: {
                    Text("Edit").font(.poser(15, .semibold))
                        .padding(.horizontal, 14).frame(minHeight: 32)
                        .background(Color.poserTile, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.poser)
                .accessibilityLabel("Edit name and picture")
                .opacity(onEdit == nil ? 0 : 1)
                .disabled(onEdit == nil)
                .accessibilityHidden(onEdit == nil)
            }
        }
    }
}

struct ProfileSheet: View {
    let onBrowse: () -> Void
    let onSignOut: () -> Void
    @EnvironmentObject private var profile: UserProfileStore
    @EnvironmentObject private var store: ShootStore
    @Environment(\.dismiss) private var dismiss
    @State private var edit = false
    @State private var share = false
    @State private var settings = false
    @State private var held: HeldSticker?
    @State private var peel: CompletedShot?

    private var bestTakes: [CompletedShot] { store.outings.flatMap { $0.poses.map(\.best) } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    if held != nil {
                        ReviewCircle("Put it back", symbol: "close") { withAnimation(.poserFade) { held = nil } }
                        Spacer()
                    } else {
                        ReviewCircle("Close profile", symbol: "back") { dismiss() }
                        Spacer()
                        if !store.placed.isEmpty {
                            ReviewCircle("Share your stickers", symbol: "share") { share = true }
                        }
                        ReviewCircle("Settings", symbol: "settings") { settings = true }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 9)

                StickerBoard(held: $held) {
                    ProfileHeader { edit = true }
                        .disabled(held != nil)
                } blank: {
                    emptyPage
                }
            }
            .navigationBarHidden(true)
            .navigationDestination(isPresented: $settings) { PoserSettings(onSignOut: onSignOut) }
            .sheet(isPresented: $edit) { EditStickerProfile(shots: bestTakes, initialName: profile.profile.displayName) }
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
                .font(.poser(17)).foregroundStyle(Color.poserSecondary)
            FilledAction(bestTakes.isEmpty ? "Pick a pose" : "Peel your first sticker") {
                if let shot = bestTakes.first { withoutSlide { peel = shot } } else { onBrowse() }
            }
            .frame(maxWidth: 350)
            .padding(.top, 12)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }
}

private struct EditStickerProfile: View {
    let shots: [CompletedShot]
    @EnvironmentObject private var profile: UserProfileStore
    @EnvironmentObject private var store: ShootStore
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var avatar: UIImage?
    @State private var selected: UUID?
    @State private var sticker = false
    @State private var picked: PhotosPickerItem?
    @State private var loading = false
    @State private var editError: String?
    @State private var loadID = UUID()

    init(shots: [CompletedShot], initialName: String) {
        self.shots = shots
        _name = State(initialValue: initialName)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Text("Your name and picture").font(.poser(20, .semibold))
                    .accessibilityAddTraits(.isHeader)
                ProfileAvatar(image: avatar ?? profile.avatarImage, sticker: avatar == nil ? profile.avatarIsSticker : sticker,
                              initials: profile.initials, size: 140)
                    .padding(.top, 24)
                ScrollView(.horizontal) {
                    HStack(spacing: 7.5) {
                        ForEach(shots) { shot in
                            if let image = store.photoThumbnail(for: shot) {
                                let url = store.photoURL(for: shot)
                                Button {
                                    let request = UUID()
                                    loadID = request
                                    loading = true
                                    Task {
                                        let cutout = await StickerRenderer.cutout(at: url)?.image
                                        guard loadID == request else { return }
                                        loading = false
                                        if let cutout {
                                            avatar = cutout
                                            selected = shot.id
                                            sticker = true
                                        } else {
                                            editError = "This photo couldn’t be made into a sticker."
                                        }
                                    }
                                } label: {
                                    StickerPick(image: image, url: url, selected: selected == shot.id)
                                }
                                .buttonStyle(.poser)
                                .accessibilityLabel("Use sticker from \(shotDay(shot.createdAt))")
                                .accessibilityAddTraits(selected == shot.id ? .isSelected : [])
                            }
                        }
                        PhotosPicker(selection: $picked, matching: .images) {
                            Icon(name: "plus")
                                .frame(width: 64, height: 64).background(Color.poserTile, in: Circle())
                        }
                        .buttonStyle(.poser)
                        .accessibilityLabel("Choose profile photo")
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 6)
                }
                .scrollIndicators(.hidden)
                .padding(.horizontal, -20)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Name").font(.poser(15, .medium)).foregroundStyle(Color.poserSecondary)
                    TextField("Name", text: $name)
                        .textContentType(.name)
                        .font(.poser(17, .medium))
                        .padding(.horizontal, 18).frame(minHeight: 54)
                        .background(Color.poserTile, in: RoundedRectangle(cornerRadius: 16))
                        .onChange(of: name) { if name.count > UserProfile.nameLimit { name = String(name.prefix(UserProfile.nameLimit)) } }
                }
                FilledAction(loading ? "Loading…" : "Done") {
                    do {
                        try profile.edit(name: name, avatar: avatar, sticker: sticker)
                        dismiss()
                    } catch {
                        editError = "Your profile couldn’t be saved. Try again."
                    }
                }
                .disabled(loading || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(loading || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1)
            }
            .padding(.horizontal, 20)
            .padding(.top, 34)
            .padding(.bottom, 4)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Color.poserInk)
        .presentationBackground(Color.poserSheet)
        .presentationCornerRadius(36)
        .presentationDetents([.height(556), .large])
        .presentationDragIndicator(.visible)
        .task(id: picked) {
            guard let picked else { return }
            let request = UUID()
            loadID = request
            loading = true
            let data = try? await picked.loadTransferable(type: Data.self)
            guard !Task.isCancelled, loadID == request else { return }
            loading = false
            if let image = data.flatMap(UIImage.init(data:)) {
                avatar = image
                selected = nil
                sticker = false
            } else {
                editError = "This photo couldn’t be opened. Choose another photo."
            }
        }
        .alert(editError ?? "", isPresented: Binding(get: { editError != nil }, set: { if !$0 { editError = nil } })) {
            Button("OK") { editError = nil }
        }
    }
}

private struct StickerPick: View {
    let image: UIImage
    let url: URL
    let selected: Bool
    @State private var sticker: UIImage?

    var body: some View {
        ProfileAvatar(image: sticker ?? image, sticker: sticker != nil, initials: "", size: 64, selected: selected)
            .task(id: url) { sticker = await StickerRenderer.cutout(at: url)?.image }
    }
}

private struct StickerSheetPreview: View {
    let shots: [CompletedShot]
    @EnvironmentObject private var store: ShootStore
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
                        .background(.white, in: RoundedRectangle(cornerRadius: 18))
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .accessibilityLabel("Complete sticker sheet preview")
                }
                .scrollIndicators(.hidden)
                .frame(width: 200)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .shadow(color: .black.opacity(0.18), radius: 11, y: 4)
                ShareImageButton(title: "Share", data: data, image: sheet)
            } else if loaded {
                ContentUnavailableView("No pictures to share", systemImage: "photo.on.rectangle")
            } else {
                ProgressView("Preparing your sticker sheet").frame(maxHeight: .infinity)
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
        .task {
            var images: [UUID: UIImage] = [:]
            for shot in shots {
                guard !Task.isCancelled else { return }
                images[shot.id] = await StickerRenderer.cutout(at: store.photoURL(for: shot))?.image ?? store.photoThumbnail(for: shot)
            }
            loaded = true
            guard !Task.isCancelled, !images.isEmpty else { return }
            let renderer = ImageRenderer(content: StickerPage(placed: shots) { shot in
                if let image = images[shot.id] {
                    Image(uiImage: image).resizable().scaledToFit().stickerShadow()
                }
            }
            .padding(.vertical, 28)
            .background(.white)
            .clipped())
            renderer.scale = min(2, 9000 / (StickerPlacement.pageHeight(shots.compactMap(\.placement)) + 56))
            renderer.isOpaque = true
            sheet = renderer.uiImage
            data = sheet?.pngData()
        }
    }
}

enum DeletionSummary {
    static func text(shots: Int, saved: Int, pending: Int) -> String {
        var parts: [String] = []
        if shots > 0 { parts.append(shots == 1 ? "1 shot" : "\(shots) shots") }
        if saved > 0 { parts.append(saved == 1 ? "1 saved pose" : "\(saved) saved poses") }
        if pending > 0 { parts.append(pending == 1 ? "1 photo that needs a look" : "\(pending) photos that need a look") }
        parts.append("your name, picture and stickers")
        return "This removes \(parts.joined(separator: ", ")), recent searches and favorite places. Photos you saved to your library stay there. You can’t undo this."
    }
}

private struct PoserSettings: View {
    let onSignOut: () -> Void
    @EnvironmentObject private var store: ShootStore
    @EnvironmentObject private var profile: UserProfileStore
    @EnvironmentObject private var inspiration: InspirationStore
    @EnvironmentObject private var likes: ReferenceLikeStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("poser.appearance") private var appearance = "system"
    @AppStorage("poser.autoSave") private var autoSave = false
    @AppStorage("poser.recentSearches") private var recent = Data()
    @State private var confirming = false
    @State private var failed = false

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
    private var storage: String { ByteCountFormatter.string(fromByteCount: store.storageSize(), countStyle: .file) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Settings").font(.poser(34, .bold)).tracking(-0.7)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 14)
                heading("General").padding(.top, 22)
                row { Toggle("Also save shots to Photos", isOn: $autoSave).tint(.poserBlue) }
                row {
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
                } label: { link("Shots on this phone", value: storage) }
                Button(action: onSignOut) {
                    row { Text("Sign out"); Spacer() }
                }
                Button { confirming = true } label: {
                    row { Text("Delete everything").foregroundStyle(Color.poserDelete); Spacer() }
                }
                Text("Your shots and saved poses stay on this phone, even if you sign out.")
                    .font(.poser(15)).lineSpacing(2).foregroundStyle(Color.poserSecondary)
                    .padding(.top, 10)

                heading("Help").padding(.top, 22)
                NavigationLink {
                    SettingsText(title: "How Poser works",
                                 text: "Pick a pose or scan a place for ideas. Line up the photo with the pose you chose, then take as many shots as you like. In Shots, pick a best take for each pose, then peel the sticker off it and put it anywhere on your page.")
                } label: { link("How Poser works") }
                if let feedback = URL(string: "https://github.com/Neal-Kotval/Poser/issues/new") {
                    Link(destination: feedback) { link("Send feedback on GitHub") }
                }
                NavigationLink {
                    SettingsText(title: "Privacy policy",
                                 text: "Poser keeps your shots, saved poses, favorite places, profile and recent searches on this phone. It uses the camera to help you line up a pose, and processes photos on your device. Photo Library access is used when you choose a photo or save one to Photos. When you share, you choose where your image goes. You can remove Poser’s local data in Settings.")
                } label: { link("Privacy policy") }

                VStack(spacing: 2) {
                    SleepyPigeon(height: 84)
                    Text("Poser \(version)").font(.poser(13)).foregroundStyle(Color.poserSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
            }
            .buttonStyle(.poser)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .frame(maxWidth: 650)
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
        .alert("Delete everything?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: clear)
        } message: {
            Text(DeletionSummary.text(shots: store.shots.count, saved: inspiration.items.count + likes.likedIDs.count, pending: inspiration.pending.count))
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

    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 6, content: content)
            .frame(maxWidth: .infinity, minHeight: 49, alignment: .leading)
            .overlay(alignment: .bottom) { Color.poserLine.frame(height: 1).offset(y: 1) }
            .padding(.bottom, 1)
            .contentShape(Rectangle())
    }

    private func link(_ title: String, value: String? = nil) -> some View {
        row {
            Text(title)
            Spacer()
            if let value { Text(value).font(.poser(17)).foregroundStyle(Color.poserSecondary) }
            Icon(name: "next", size: 18).foregroundStyle(Color(white: 0.56))
        }
    }

    private func clear() {
        var incomplete = false
        for erase in [store.clearShots, inspiration.clearSaved, profile.clearProfile] {
            do { try erase() }
            catch { incomplete = true }
        }
        likes.clearSaved()
        for key in ["poser.places", "poser.suggested"] { UserDefaults.standard.removeObject(forKey: key) }
        recent = (try? JSONEncoder().encode([String]())) ?? Data()
        failed = incomplete
    }
}

private struct SettingsText: View {
    let title: String
    let text: String

    var body: some View {
        ScrollView {
            Text(text).font(.poser(17)).foregroundStyle(Color.poserInk)
                .frame(maxWidth: 580, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.poserPage)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarHidden(false)
    }
}
