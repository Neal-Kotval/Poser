import CoreImage
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import Vision

struct ShotsView: View {
    let onOpen: (CompletedShot) -> Void
    let onPeel: (CompletedShot) -> Void
    let onProfile: () -> Void
    let onBrowse: () -> Void

    @EnvironmentObject private var store: ShootStore
    @EnvironmentObject private var profile: UserProfileStore

    private var days: [(Date, [ShotOuting])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: store.outings) { calendar.startOfDay(for: $0.date) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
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
                        ForEach(days, id: \.0) { day, outings in
                            daySection(day, outings: outings)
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

    private func daySection(_ day: Date, outings: [ShotOuting]) -> some View {
        let today = Calendar.current.isDateInToday(day)
        return VStack(alignment: .leading, spacing: 14) {
            Text(shotDay(day)).font(.poser(20, .semibold)).accessibilityAddTraits(.isHeader)
            if today, let first = outings.first {
                cover(first, large: true)
            }
            let rest = today ? Array(outings.dropFirst()) : outings
            if !rest.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 14, alignment: .top)], alignment: .leading, spacing: 20) {
                    ForEach(rest) { cover($0, large: false) }
                }
            }
        }
    }

    private func cover(_ outing: ShotOuting, large: Bool) -> some View {
        let poseCount = outing.poses.count
        let takeCount = outing.shots.count
        let text = poseCount == 1 ? takeLabel(takeCount) : "\(poseCount) poses, \(takeLabel(takeCount))"
        return Button { onOpen(outing.cover) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Color.poserTile
                    .aspectRatio(large ? 1.05 : 0.8, contentMode: .fit)
                    .overlay {
                        if let image = store.photoThumbnail(for: outing.cover) {
                            CoverPhoto(thumbnail: image, url: store.photoURL(for: outing.cover))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .contentShape(Rectangle())
                Text(text).font(.poser(15, .medium)).foregroundStyle(Color.poserSecondary)
            }
        }
        .buttonStyle(.poser)
        .accessibilityLabel(text)
        .accessibilityHint("Opens the outing")
        .accessibilityAction(named: Text("Peel sticker")) { onPeel(outing.cover) }
        .contextMenu {
            Button("Peel sticker", systemImage: "seal") { onPeel(outing.cover) }
        }
    }

    private static let blanks: [(pin: String, x: CGFloat, y: CGFloat, height: CGFloat, angle: Double)] = [
        ("1060668149757162760", 26, 0, 322, -2), ("1000573242233044334", 122, 18, 300, 0), ("1059964462312971609", 276, 0, 322, 2)
    ]

    private func emptyShots(width: CGFloat) -> some View {
        let scale = min(width, 540) / 390
        return VStack(spacing: 8) {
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
                PigeonView(.wave, height: 158 * scale)
                    .offset(x: 122 * scale, y: 280 * scale)
            }
            .frame(width: 390 * scale, height: 450 * scale, alignment: .topLeading)
            .accessibilityHidden(true)
            Text("No shots yet").font(.poser(34, .bold)).tracking(-0.7)
                .accessibilityAddTraits(.isHeader)
            Text("Take one and your sticker goes here.")
                .font(.poser(17)).foregroundStyle(Color.poserSecondary)
            FilledAction("Pick a pose", action: onBrowse).padding(.top, 12).padding(.horizontal, 20)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, -20)
        .padding(.top, 4)
    }

}

private struct CoverPhoto: View {
    let thumbnail: UIImage
    let url: URL
    @State private var sharp: UIImage?

    var body: some View {
        GeometryReader { card in
            Image(uiImage: sharp ?? thumbnail).resizable().interpolation(.high).scaledToFill()
                .frame(width: card.size.width, height: card.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
    let onClose: () -> Void

    @EnvironmentObject private var store: ShootStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var appearance
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var original: ShotOuting?
    @State private var active: UUID?
    @State private var gridPose: UUID?
    @State private var surface: ReviewSurface = .take
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var deleted: [CompletedShot] = []
    @State private var beforeDelete: UUID?
    @State private var phaseError: String?
    @State private var preview: ReviewPreview?
    @State private var peeling: CompletedShot?
    @State private var tiles: [UUID: CGRect] = [:]
    @State private var dragged: Set<UUID> = []
    @State private var dragSelects: Bool?
    @State private var photoID: UUID?
    @State private var displayedPhoto: UIImage?
    @State private var outlinedTake: UUID?
    @State private var outline: UIImage?

    private enum ReviewSurface { case outing, take, grid }
    private enum ReviewPreview: String, Identifiable {
        case reference, share
        var id: Self { self }
    }

    private var currentOuting: ShotOuting? {
        guard let original else { return nil }
        let ids = Set(original.shots.map(\.id))
        let latest = store.outings.filter { $0.shots.contains { ids.contains($0.id) } }.flatMap(\.shots)
        guard !latest.isEmpty else { return nil }
        return ShotOuting(shots: latest.sorted { $0.createdAt < $1.createdAt })
    }

    private var gridShots: [CompletedShot] {
        guard let currentOuting else { return [] }
        guard let gridPose else { return currentOuting.shots }
        return currentOuting.poses.first { $0.id == gridPose }?.takes ?? []
    }

    private var currentShot: CompletedShot? { currentOuting?.shots.first { $0.id == active } }
    private var currentPose: ShotPose? { currentOuting?.poses.first { $0.id == currentShot?.poseID } }

    var body: some View {
        Group {
            if surface == .take, let shot = currentShot, let pose = currentPose {
                takeView(shot, pose: pose)
            } else if surface == .outing {
                outingView
            } else {
                gridView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.poserPage.ignoresSafeArea())
        .foregroundStyle(Color.poserInk)
        .environment(\.colorScheme, fromCamera ? .dark : appearance)
        .onAppear(perform: start)
        .onChange(of: currentShot?.id, initial: true) {
            photoID = currentShot?.id
            displayedPhoto = currentShot.flatMap { store.photo(for: $0) }
        }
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
                    ShotSharePreview(photo: photo)
                }
            }
        }
        .fullScreenCover(item: $peeling) { shot in
            if let photo = store.photo(for: shot) { PeelView(photo: photo) }
        }
        .alert("Couldn’t update shots", isPresented: errorBinding) {
            Button("OK") { phaseError = nil }
        } message: { Text(phaseError ?? "") }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { phaseError != nil }, set: { if !$0 { phaseError = nil } })
    }

    private func start() {
        guard original == nil,
              let outing = store.outings.first(where: { $0.shots.contains { $0.id == shotID } }) else { return }
        original = outing
        active = shotID
        surface = fromCamera || outing.poses.count == 1 ? .take : .outing
        if !fromCamera, outing.poses.count == 1 { active = outing.cover.id }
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
                    takePhoto(shot, pose: pose, top: insets.top)
                        .frame(height: max(245, full - 264))
                    VStack(spacing: 14) {
                        Text(shot.isBest == true ? "Your best take" : pose.closest?.id == shot.id ? "Closest to the pose" : " ")
                            .font(.poser(22, .semibold)).tracking(-0.4)
                            .id(shot.isBest == true)
                            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .scale(scale: 1.25).combined(with: .opacity), removal: .opacity.animation(.easeOut(duration: 0.08))))
                            .accessibilityHidden(shot.isBest != true && pose.closest?.id != shot.id)
                        takeStrip(pose, active: shot.id)
                        HStack(spacing: 12) {
                            ReviewCircle("Delete take", symbol: "trash", size: 54) { delete([shot.id]) }
                            if !deleted.isEmpty {
                                undoBar
                            } else {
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
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .ignoresSafeArea()
        }
    }

    private func takePhoto(_ shot: CompletedShot, pose: ShotPose, top: CGFloat) -> some View {
        Color.poserTile
            .overlay {
                if let image = (photoID == shot.id ? displayedPhoto : nil) ?? store.photoThumbnail(for: shot) {
                    Image(uiImage: image).resizable().scaledToFill().accessibilityHidden(true)
                }
            }
            .overlay {
                if shot.isBest == true, outlinedTake == shot.id, let outline {
                    Image(uiImage: outline).resizable().scaledToFill()
                        .transition(reduceMotion ? .opacity : .scale(scale: 1.02).combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .clipped()
            .clipShape(.rect(bottomLeadingRadius: 32, bottomTrailingRadius: 32))
            .task(id: shot.isBest == true ? shot.id : nil) {
                guard shot.isBest == true, let photo = store.photoThumbnail(for: shot) else {
                    withAnimation(.easeOut(duration: 0.18)) { outlinedTake = nil; outline = nil }
                    return
                }
                let rendered = await TakeOutlineRenderer.shared.render(photo)
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.32, dampingFraction: 0.76)) {
                    outline = rendered
                    outlinedTake = shot.id
                }
            }
            .overlay(alignment: .top) {
                HStack(alignment: .top, spacing: 10) {
                    ReviewCircle(surfaceBackLabel, symbol: fromCamera || original?.poses.count == 1 ? "close" : "back", overPhoto: true) { back() }
                    ReviewCircle("All takes", symbol: "poses", overPhoto: true) {
                        gridPose = pose.id
                        surface = .grid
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
            }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 25).onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                moveTake(value.translation.width < 0 ? 1 : -1, pose: pose)
            })
            .accessibilityAction(named: Text("Peel sticker")) { withoutSlide { peeling = shot } }
            .onLongPressGesture { withoutSlide { peeling = shot } }
    }

    private var surfaceBackLabel: String {
        fromCamera || original?.poses.count == 1 ? "Close review" : "Back to outing"
    }

    private func takeStrip(_ pose: ShotPose, active id: UUID) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(pose.takes.enumerated()), id: \.element.id) { index, shot in
                        Button { active = shot.id } label: {
                            tile(shot, best: shot.isBest == true, selected: shot.id == id, size: .strip)
                                .frame(width: shot.id == id ? 62 : 52, height: shot.id == id ? 82 : 70)
                                .padding(.horizontal, shot.id == id ? 8 : 0)
                        }
                        .buttonStyle(.poser)
                        .id(shot.id)
                        .accessibilityLabel("Take \(index + 1) of \(pose.takes.count)")
                        .accessibilityValue(shot.isBest == true ? "Best take" : "")
                        .accessibilityAddTraits(shot.id == id ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 20)
                .frame(height: 96)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollIndicators(.hidden)
            .onChange(of: id, initial: true) {
                if reduceMotion { reader.scrollTo(id, anchor: .center) }
                else { withAnimation(.easeOut(duration: 0.2)) { reader.scrollTo(id, anchor: .center) } }
            }
        }
    }

    private func moveTake(_ direction: Int, pose: ShotPose) {
        guard let index = pose.takes.firstIndex(where: { $0.id == active }),
              pose.takes.indices.contains(index + direction) else { return }
        active = pose.takes[index + direction].id
    }

    private var outingView: some View {
        VStack(spacing: 20) {
            reviewHeader(original.map { shotDay($0.date) } ?? "Outing", trailing: "Select", backLabel: "Close outing") {
                selection = []
                selecting = true
                gridPose = nil
                surface = .grid
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 34) {
                    ForEach(Array((currentOuting?.poses ?? []).enumerated()), id: \.element.id) { index, pose in
                        poseSection(pose, position: index)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
            if !deleted.isEmpty { undoBar.padding(.horizontal, 20).padding(.bottom, 8) }
        }
    }

    private func poseSection(_ pose: ShotPose, position: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if let reference = store.referenceThumbnail(for: pose.best) {
                    Button {
                        active = pose.best.id
                        preview = .reference
                    } label: {
                        StickerView(image: reference, asset: ReferenceCatalog.asset(id: pose.id))
                            .frame(width: 64, height: 92, alignment: .leading)
                    }
                    .buttonStyle(.poser)
                    .accessibilityLabel("View reference for pose \(position + 1)")
                }
                Text(takeLabel(pose.takes.count)).font(.poser(17, .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { shootAgain(pose.best) } label: {
                    Text("Shoot again").font(.poser(15, .semibold))
                        .padding(.horizontal, 14).frame(minHeight: 34)
                        .background(Color.poserTile, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.poser)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), alignment: .leading, spacing: 10) {
                ForEach(pose.takes) { shot in
                    Button {
                        active = shot.id
                        surface = .take
                    } label: {
                        tile(shot, best: pose.best.id == shot.id, selected: false, size: .grid)
                    }
                    .buttonStyle(.poser)
                    .accessibilityLabel(takeAccessibility(shot, in: pose.takes, best: pose.best.id == shot.id))
                    .contextMenu { Button("Peel sticker", systemImage: "seal") { active = shot.id; withoutSlide { peeling = shot } } }
                }
            }
        }
    }

    private var gridView: some View {
        let takes = gridShots
        let includesBest = takes.contains { selection.contains($0.id) && $0.isBest == true }
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: takes.count <= 4 ? 2 : 3)
        return VStack(spacing: 20) {
            reviewHeader(selecting ? "\(selection.count) selected" : takeLabel(takes.count),
                         trailing: selecting ? "Cancel" : "Select", backLabel: "Back", trailingEnabled: !takes.isEmpty || selecting) {
                selecting.toggle()
                selection = []
            }
            if takes.isEmpty, !deleted.isEmpty {
                ContentUnavailableView("No takes left", systemImage: "photo.on.rectangle")
                    .frame(maxHeight: .infinity)
            } else if takes.isEmpty {
                ContentUnavailableView("Shot unavailable", systemImage: "photo")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(takes) { shot in
                            let isBest = currentOuting?.poses.first { $0.id == shot.poseID }?.best.id == shot.id
                            Button {
                                if selecting { toggleSelection(shot.id) }
                                else { active = shot.id; surface = .take }
                            } label: {
                                tile(shot, best: isBest, selected: selection.contains(shot.id), size: takes.count <= 4 ? .few : .grid)
                            }
                            .buttonStyle(.poser)
                            .accessibilityLabel(takeAccessibility(shot, in: takes, best: isBest))
                            .accessibilityAddTraits(selection.contains(shot.id) ? .isSelected : [])
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(key: TakeTileFrames.self,
                                                           value: [shot.id: geometry.frame(in: .named("takeGrid"))])
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                }
                .coordinateSpace(name: "takeGrid")
                .onPreferenceChange(TakeTileFrames.self) { tiles = $0 }
                .simultaneousGesture(dragToSelect, including: selecting ? .all : .none)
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
                } else if !selecting, deleted.isEmpty, gridPose != nil, let shot = currentShot {
                    FilledAction("Shoot again") { shootAgain(shot) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 4)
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

    private func reviewHeader(_ title: String, trailing: String, backLabel: String, trailingEnabled: Bool = true,
                              action: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            ReviewCircle(backLabel, symbol: "back", action: back)
            Text(title).font(.poser(28, .bold)).tracking(-0.55)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if trailingEnabled {
                Button(trailing, action: action).font(.poser(17, .semibold))
                    .foregroundStyle(Color.poserLink).frame(minWidth: 44, minHeight: 44)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 22)
        .padding(.top, 15)
    }

    private enum TileSize { case strip, grid, few }

    private func tile(_ shot: CompletedShot, best: Bool, selected: Bool, size: TileSize) -> some View {
        let radius: CGFloat = switch size { case .strip: 10; case .grid: 16; case .few: 20 }
        let aspect: CGFloat = switch size { case .strip: 0.75; case .grid: 110 / 186; case .few: 170 / 262 }
        return Color.poserTile
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                if let image = store.photoThumbnail(for: shot) { CroppedShot(image: image) }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .overlay(alignment: .bottomLeading) {
                if best, size != .strip {
                    Text("Best").font(.poser(13, .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(.white, in: Capsule()).padding(8)
                }
            }
            .overlay(alignment: .topTrailing) {
                if selected && size != .strip || best && size == .strip {
                    Icon(name: "check", size: 15).foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(Color.poserBlue, in: Circle())
                        .background(Circle().fill(.white).padding(-2))
                        .padding(6)
                }
            }
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: radius + 4.5).stroke(Color.poserLink, lineWidth: 3).padding(-4.5)
                }
            }
            .scaleEffect(selected && size != .strip ? 0.92 : 1)
            .accessibilityHidden(true)
    }

    private var undoBar: some View {
        HStack {
            Text("\(takeLabel(deleted.count)) deleted").font(.poser(16, .medium))
            Spacer(minLength: 8)
            Button("Undo") {
                perform {
                    try store.undoDeletion()
                    active = beforeDelete
                    deleted = []
                }
            }
            .font(.poser(16, .semibold))
            .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.leading, 22)
        .padding(.trailing, 14)
        .frame(minHeight: 52)
        .foregroundStyle(.white)
        .background(Color.poserToast, in: Capsule())
    }

    private func delete(_ ids: Set<UUID>) {
        let removed = (currentOuting?.shots ?? []).filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        let order = currentPose?.takes ?? gridShots
        let originalIndex = order.firstIndex { $0.id == active } ?? 0
        perform {
            try store.delete(ids)
            beforeDelete = active
            deleted = removed
            selection = []
            selecting = false
            if let active, ids.contains(active) {
                let remaining = order.enumerated().filter { !ids.contains($0.element.id) }
                self.active = remaining.min(by: {
                    abs($0.offset - originalIndex) < abs($1.offset - originalIndex)
                })?.element.id ?? currentOuting?.shots.first?.id
            }
            if surface == .take, currentShot?.poseID != gridPose {
                gridPose = order.first?.poseID
            }
            surface = .grid
        }
    }

    private func back() {
        switch surface {
        case .outing:
            onClose()
        case .take:
            if !fromCamera, (currentOuting?.poses.count ?? 0) > 1 { surface = .outing }
            else { onClose() }
        case .grid:
            if selecting { selecting = false; selection = []; return }
            if gridPose == nil, !fromCamera { surface = .outing; return }
            if currentShot != nil { surface = .take }
            else if currentOuting != nil, !fromCamera { surface = .outing }
            else { onClose() }
        }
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

private struct TakeTileFrames: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private actor TakeOutlineRenderer {
    static let shared = TakeOutlineRenderer()
    private let context = CIContext(options: [.cacheIntermediates: false])

    func render(_ image: UIImage) async -> UIImage? {
        guard let oriented = image.uprightCIImage else { return nil }
        let photo = oriented.transformed(by: CGAffineTransform(translationX: -oriented.extent.minX,
                                                               y: -oriented.extent.minY))
        guard let mask = await SubjectMask.mask(for: photo, context: context) else { return nil }
        let expanded = mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 4])
        let silhouette = CIImage(color: .white).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: expanded
        ])
        let border = CIImage.empty().applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: silhouette, kCIInputMaskImageKey: mask
        ])
        return context.createCGImage(border, from: photo.extent).map { UIImage(cgImage: $0) }
    }
}

private func takeAccessibility(_ shot: CompletedShot, in shots: [CompletedShot], best: Bool) -> String {
    let position = (shots.firstIndex { $0.id == shot.id } ?? 0) + 1
    return best ? "Take \(position), best" : "Take \(position)"
}

private func takeLabel(_ count: Int) -> String { count == 1 ? "1 take" : "\(count) takes" }

private func shotDay(_ date: Date) -> String {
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

    var body: some View {
        GeometryReader { geometry in
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
        }
        .accessibilityHidden(true)
    }
}

private struct ReviewCircle: View {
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

private struct FilledAction: View {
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

private struct FilledActionLabel: View {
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

private struct ShareImage: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { value in value.data }
    }
}

struct ShotSharePreview: View {
    let photo: UIImage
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
                        ShareImageButton(title: "Share photo", data: photoData, image: photo, height: 50)
                        if let sticker, let stickerData {
                            ShareImageButton(title: "Share sticker", data: stickerData, image: sticker, height: 50)
                        }
                    }
                }
                SaveButton(image: photo, title: "Save photo to Photos")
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
            photoData = photo.pngData()
            sticker = await StickerRenderer.sticker(from: photo)
            guard !Task.isCancelled else { return }
            stickerData = sticker?.pngData()
            loaded = true
        }
    }
}

private struct ShareImageButton: View {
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

/// The page fades back and the sticker lifts off it with one corner curled.
struct PeelView: View {
    let photo: UIImage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var sticker: UIImage?
    @State private var data: Data?
    @State private var shown = false
    @State private var lifted = false
    @State private var failed = false

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                Group {
                    if let sticker {
                        PeeledSticker(image: sticker, lifted: lifted)
                            .draggable(ShareImage(data: data ?? Data())) {
                                Image(uiImage: sticker).resizable().scaledToFit().frame(width: 130, height: 170)
                            }
                            .accessibilityLabel("Peeled sticker")
                    } else if failed {
                        Color.clear
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: geometry.size.width - 60, maxHeight: .infinity)
                .padding(.top, 40)
                .padding(.bottom, 24)
                Text(failed ? "No one to peel here" : "Peel it off").font(.poser(22, .semibold)).tracking(-0.4)
                    .accessibilityAddTraits(.isHeader)
                Text(failed ? "This photo has no person to cut out." : "Drag it into a message, or\ndrop it on another photo.")
                    .font(.poser(17)).foregroundStyle(Color.poserSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
                    .padding(.bottom, 20)
                if failed {
                    FilledAction("Close", action: close).padding(.horizontal, 20).padding(.bottom, 44)
                } else {
                    Group {
                        if let sticker, let data {
                            ShareImageButton(title: "Send as a sticker", data: data, image: sticker)
                            SaveButton(image: sticker, title: "Save to Photos", transparentData: data).padding(.top, 10)
                        } else {
                            Color.clear.frame(height: 108)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Color.poserInk)
        .background {
            LinearGradient(stops: [.init(color: Color.poserPage.opacity(0.72), location: 0.5), .init(color: Color.poserPage, location: 0.68)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
                .accessibilityLabel("Close")
                .accessibilityAddTraits(.isButton)
        }
        .opacity(shown ? 1 : 0)
        .gesture(DragGesture(minimumDistance: 30).onEnded { if $0.translation.height > 80 { close() } })
        .accessibilityAction(.escape, close)
        .presentationBackground(.clear)
        .onAppear { withAnimation(.easeOut(duration: 0.18)) { shown = true } }
        .task {
            let made = await StickerRenderer.sticker(from: photo)
            guard !Task.isCancelled else { return }
            data = made?.pngData()
            sticker = made
            failed = made == nil
            if reduceMotion { lifted = true; return }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.73)) { lifted = true }
        }
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.15)) { shown = false } completion: { withoutSlide { dismiss() } }
    }
}

/// Folds the bottom corner over a diagonal line: the part past the line is mirrored across it and shown as white paper.
private struct PeeledSticker: View {
    let image: UIImage
    let lifted: Bool

    var body: some View {
        Color.clear
            .aspectRatio(image.size.width / image.size.height, contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    let size = geometry.size
                    let angle = -28.0 * .pi / 180
                    let anchor = CGPoint(x: size.width * 0.5, y: size.height * (lifted ? 0.8 : 1.3))
                    ZStack {
                        Image(uiImage: image).resizable()
                            .mask { HalfPlane(anchor: anchor, angle: angle, below: false) }
                        Image(uiImage: image).resizable().renderingMode(.template)
                            .foregroundStyle(LinearGradient(colors: [Color(white: 0.76), Color(white: 0.97), .white],
                                                            startPoint: UnitPoint(x: 0.5, y: 0.8), endPoint: UnitPoint(x: 0.62, y: 1)))
                            .mask { HalfPlane(anchor: anchor, angle: angle, below: true) }
                            .transformEffect(Self.mirror(anchor, angle))
                            .shadow(color: .black.opacity(0.28), radius: 6, x: -2, y: -3)
                    }
                }
            }
            .rotationEffect(.degrees(lifted ? -4 : 0))
            .shadow(color: .black.opacity(0.32), radius: lifted ? 22 : 4, y: lifted ? 22 : 3)
    }

    private static func mirror(_ point: CGPoint, _ angle: Double) -> CGAffineTransform {
        CGAffineTransform(translationX: point.x, y: point.y).rotated(by: angle).scaledBy(x: 1, y: -1)
            .rotated(by: -angle).translatedBy(x: -point.x, y: -point.y)
    }
}

private struct HalfPlane: Shape {
    var anchor: CGPoint
    let angle: Double
    let below: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(anchor.x, anchor.y) }
        set { anchor = CGPoint(x: newValue.first, y: newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        let far = 3 * max(rect.width, rect.height)
        return Path(CGRect(x: -far, y: below ? 0 : -far, width: far * 2, height: far))
            .applying(CGAffineTransform(translationX: anchor.x, y: anchor.y).rotated(by: angle))
    }
}

private struct SaveButton: View {
    let image: UIImage
    let title: String
    var transparentData: Data?
    @State private var saving = false
    @State private var notice: String?

    var body: some View {
        Button {
            saving = true
            let finish: (Bool) -> Void = { success in
                saving = false
                notice = success ? "Saved to Photos" : "Couldn’t save to Photos. Your shot is still in Poser."
            }
            if let transparentData {
                Task {
                    let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                    guard status == .authorized || status == .limited else { finish(false); return }
                    do {
                        try await PHPhotoLibrary.shared().performChanges {
                            let options = PHAssetResourceCreationOptions()
                            options.uniformTypeIdentifier = UTType.png.identifier
                            options.originalFilename = "Poser Sticker.png"
                            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: transparentData, options: options)
                        }
                        finish(true)
                    } catch {
                        finish(false)
                    }
                }
            } else {
                PhotoLibrarySaver.save(image, completion: finish)
            }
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

/// Stickers overlap and tilt like a real sticker sheet. The twelve places repeat for longer sheets.
private struct StickerSheet<Item: View>: View {
    let count: Int
    @ViewBuilder let item: (Int) -> Item

    private static var places: [(x: CGFloat, y: CGFloat, height: CGFloat, angle: Double, front: Double)] {
        [(68, 14, 250, -3, 4), (195, 0, 264, 2, 3), (315, 6, 262, 2, 4),
         (72, 284, 170, -4, 5), (195, 272, 250, -2, 4), (319, 300, 206, 3, 5),
         (70, 454, 200, 0, 3), (198, 516, 180, 0, 3), (321, 500, 210, 0, 3),
         (71, 670, 190, 0, 3), (194, 686, 176, 0, 3), (315, 710, 190, 0, 3)]
    }

    private func top(_ index: Int) -> CGFloat { Self.places[index % 12].y + CGFloat(index / 12) * 890 }

    var body: some View {
        let height = (0..<count).map { top($0) + Self.places[$0 % 12].height }.max() ?? 0
        ZStack(alignment: .topLeading) {
            ForEach(0..<count, id: \.self) { index in
                let place = Self.places[index % 12]
                item(index)
                    .frame(width: 136, height: place.height)
                    .rotationEffect(.degrees(place.angle))
                    .offset(x: place.x - 68, y: top(index))
                    .zIndex(place.front)
            }
        }
        .frame(width: 390, height: height, alignment: .topLeading)
    }
}

struct ProfileSheet: View {
    @EnvironmentObject private var profile: UserProfileStore
    @EnvironmentObject private var store: ShootStore
    @Environment(\.dismiss) private var dismiss
    @State private var edit = false
    @State private var share = false
    @State private var settings = false
    @State private var peel: CompletedShot?

    private var stickers: [CompletedShot] { store.outings.flatMap { $0.poses.map(\.best) } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    ReviewCircle("Close profile", symbol: "back") { dismiss() }
                    Spacer()
                    if !stickers.isEmpty {
                        ReviewCircle("Share your stickers", symbol: "share") { share = true }
                    }
                    ReviewCircle("Settings", symbol: "settings") { settings = true }
                }
                .padding(.horizontal, 16)
                .padding(.top, 9)

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(alignment: .bottom, spacing: 18) {
                            ProfileAvatar(image: profile.avatarImage, sticker: profile.avatarIsSticker, initials: profile.initials, size: 92)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(profile.profile.displayName).font(.poser(34, .bold)).tracking(-0.7)
                                    .accessibilityAddTraits(.isHeader)
                                Button { edit = true } label: {
                                    Text("Edit").font(.poser(15, .semibold))
                                        .padding(.horizontal, 14).frame(minHeight: 32)
                                        .background(Color.poserTile, in: Capsule())
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.poser)
                                .accessibilityLabel("Edit name and picture")
                            }
                        }
                        .padding(.horizontal, 20)
                        if stickers.isEmpty {
                            VStack(spacing: 6) {
                                Text("No stickers yet").font(.poser(22, .semibold)).accessibilityAddTraits(.isHeader)
                                Text("Your best takes appear here.").font(.poser(17)).foregroundStyle(Color.poserSecondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                        } else {
                            StickerSheet(count: stickers.count) { index in
                                let shot = stickers[index]
                                Button { withoutSlide { peel = shot } } label: {
                                    if let image = store.photoThumbnail(for: shot) { StickerView(image: image) }
                                }
                                .buttonStyle(.poser)
                                .accessibilityLabel("Peel sticker from \(shotDay(shot.createdAt))")
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.top, 22)
                    .padding(.bottom, 22)
                }
            }
            .navigationBarHidden(true)
            .navigationDestination(isPresented: $settings) { PoserSettings() }
            .sheet(isPresented: $edit) { EditStickerProfile(shots: stickers, initialName: profile.profile.displayName) }
            .sheet(isPresented: $share) { StickerSheetPreview(shots: stickers) }
            .fullScreenCover(item: $peel) { shot in
                if let image = store.photo(for: shot) { PeelView(photo: image) }
            }
            .foregroundStyle(Color.poserInk)
            .background(Color.poserPage)
        }
        .tint(.poserLink)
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
                                Button {
                                    let request = UUID()
                                    loadID = request
                                    loading = true
                                    Task {
                                        let cutout = await StickerRenderer.sticker(from: image)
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
                                    StickerPick(image: image, selected: selected == shot.id)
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
    let selected: Bool
    @State private var sticker: UIImage?

    var body: some View {
        ProfileAvatar(image: sticker ?? image, sticker: sticker != nil, initials: "", size: 64, selected: selected)
            .task { sticker = await StickerRenderer.sticker(from: image) }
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
            var images: [UIImage] = []
            for shot in shots {
                guard !Task.isCancelled else { return }
                guard let photo = store.photoThumbnail(for: shot) else { continue }
                images.append(await StickerRenderer.sticker(from: photo) ?? photo)
            }
            loaded = true
            guard !Task.isCancelled, !images.isEmpty else { return }
            let renderer = ImageRenderer(content: StickerSheet(count: images.count) { index in
                Image(uiImage: images[index]).resizable().scaledToFit().stickerShadow()
            }
            .padding(.vertical, 28)
            .background(.white))
            renderer.scale = min(2, 9000 / max(1, CGFloat(images.count + 11) / 12 * 890))
            renderer.isOpaque = true
            sheet = renderer.uiImage
            data = sheet?.pngData()
        }
    }
}

private struct PoserSettings: View {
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
                Menu {
                    Picker("Appearance", selection: $appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                } label: { link("Appearance", value: appearance.capitalized) }

                heading("Your stuff").padding(.top, 22)
                NavigationLink {
                    SettingsText(title: "Shots on this phone",
                                 text: "\(storage) used by your shots and their pose references. Manage individual takes in Shots.")
                } label: { link("Shots on this phone", value: storage) }
                Button { confirming = true } label: {
                    row { Text("Delete everything").foregroundStyle(Color.poserDelete); Spacer() }
                }
                Text("Your shots and saved poses stay on this phone. There is no account.")
                    .font(.poser(15)).lineSpacing(2).foregroundStyle(Color.poserSecondary)
                    .padding(.top, 10)

                heading("Help").padding(.top, 22)
                NavigationLink {
                    SettingsText(title: "How Poser works",
                                 text: "Pick a pose or scan a place for ideas. Line up the photo with the pose you chose, then take as many shots as you like. In Shots, pick a best take for each pose and share it as a photo or a sticker.")
                } label: { link("How Poser works") }
                if let feedback = URL(string: "https://github.com/Neal-Kotval/Poser/issues/new") {
                    Link(destination: feedback) { link("Send feedback") }
                }
                NavigationLink {
                    SettingsText(title: "Privacy policy",
                                 text: "Poser keeps your shots, saved poses, profile and recent searches on this phone. It uses the camera to help you line up a pose, and processes photos on your device. Photo Library access is used when you choose a photo or save one to Photos. When you share, you choose where your image goes. You can remove Poser’s local data in Settings.")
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
            Text("This removes \(store.shots.count) shots, \(inspiration.items.count + likes.likedIDs.count) saved poses, your name and picture, and recent searches. Photos you saved to your library stay there. You can’t undo this.")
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
