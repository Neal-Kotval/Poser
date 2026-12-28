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
    @Environment(\.colorScheme) private var scheme
    @State private var blanks: [UIImage] = []

    private var days: [(Date, [ShotOuting])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: store.outings) { calendar.startOfDay(for: $0.date) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack {
                        Text("Shots").font(.poser(34, .bold)).tracking(-0.7)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button(action: onProfile) {
                            ProfileAvatar(image: profile.avatarImage, initials: profile.initials, size: 46)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Profile")
                    }
                    if days.isEmpty {
                        emptyShots(height: geometry.size.height)
                    } else {
                        ForEach(days, id: \.0) { day, outings in
                            daySection(day, outings: outings)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 22)
                .frame(maxWidth: 650)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.poserPage)
        .foregroundStyle(Color.poserInk)
        .task {
            guard days.isEmpty, blanks.isEmpty else { return }
            let choices = ["sitting", "interacting", "standing"].compactMap { keyword in
                ReferenceCatalog.items.first { $0.pose?.contains(keyword) == true }?.preview
            }
            for image in choices {
                if let blank = await StickerRenderer.sticker(from: image), !Task.isCancelled { blanks.append(blank) }
            }
        }
    }

    private func daySection(_ day: Date, outings: [ShotOuting]) -> some View {
        let today = Calendar.current.isDateInToday(day)
        return VStack(alignment: .leading, spacing: 10) {
            Text(shotDay(day)).font(.poser(20, .semibold)).accessibilityAddTraits(.isHeader)
            if today, let first = outings.first {
                cover(first, large: true)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 14)], alignment: .leading, spacing: 18) {
                ForEach(today ? Array(outings.dropFirst()) : outings) { cover($0, large: false) }
            }
        }
    }

    private func cover(_ outing: ShotOuting, large: Bool) -> some View {
        let poseCount = outing.poses.count
        let takeCount = outing.shots.count
        let text = poseCount == 1 ? takeLabel(takeCount) : "\(poseCount) poses, \(takeLabel(takeCount))"
        return Button { onOpen(outing.cover) } label: {
            VStack(alignment: .leading, spacing: 7) {
                Color.poserTile
                    .aspectRatio(large ? 1.4 : 1.15, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .overlay {
                        if let image = store.photoThumbnail(for: outing.cover) { PopoutCard(image: image) }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if let graphic = placeGraphic(outing) {
                            Image(graphic).resizable().scaledToFit().frame(width: 42, height: 42)
                                .padding(6)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.top, 24)
                Text(text).font(.poser(15)).foregroundStyle(Color.poserSecondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text)
        .accessibilityHint("Opens the outing")
        .accessibilityAction(named: Text("Peel sticker")) { onPeel(outing.cover) }
        .contextMenu {
            Button("Peel sticker", systemImage: "seal") { onPeel(outing.cover) }
        }
    }

    private func emptyShots(height: CGFloat) -> some View {
        VStack(spacing: 8) {
            ZStack(alignment: .bottom) {
                HStack(spacing: 14) {
                    ForEach(Array(blanks.enumerated()), id: \.offset) { _, blank in
                        Image(uiImage: blank).resizable().scaledToFit()
                            .colorMultiply(scheme == .dark ? Color(white: 0.17) : Color(white: 0.91))
                            .frame(maxWidth: .infinity, maxHeight: min(240, max(100, height * 0.32)))
                    }
                }
                .padding(.bottom, 48)
                Image("pose").resizable().scaledToFit().frame(width: 118, height: 126)
            }
            .accessibilityHidden(true)
            Text("No shots yet").font(.poser(28, .bold))
            Text("Take one and your sticker goes here.")
                .font(.poser(17)).foregroundStyle(Color.poserSecondary)
            FilledAction("Pick a pose", action: onBrowse).padding(.top, 6)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: max(0, height - 138))
    }

    private func placeGraphic(_ outing: ShotOuting) -> String? {
        let settings = outing.poses.map { ReferenceCatalog.asset(id: $0.id)?.setting }
        let graphics = settings.map { setting -> String? in
            switch setting {
            case "cafe": "cup"
            case "street", "wall", "window": "taxi"
            case "stairs": "steps"
            case "garden", "park", "landscape": "flower"
            case "beach", "waterfront": "boat"
            default: nil
            }
        }
        guard let first = graphics.first ?? nil, graphics.allSatisfy({ $0 == first }) else { return nil }
        return first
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
    @State private var tiles: [UUID: CGRect] = [:]
    @State private var dragged: Set<UUID> = []
    @State private var dragSelects: Bool?
    @State private var photoID: UUID?
    @State private var displayedPhoto: UIImage?
    @State private var outlinedTake: UUID?
    @State private var outline: UIImage?

    private enum ReviewSurface { case outing, take, grid }
    private enum ReviewPreview: String, Identifiable {
        case reference, share, peel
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
                    ShotSharePreview(photo: photo, peel: mode == .peel)
                }
            }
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
            let compact = geometry.size.height < 560 || textSize.isAccessibilitySize
            ScrollView {
                VStack(spacing: 12) {
                    takePhoto(shot, pose: pose)
                        .frame(height: max(245, geometry.size.height - (compact ? 225 : 161)))
                    if shot.isBest == true {
                        Text("Your best take").font(.poser(20, .semibold))
                    } else if pose.closest?.id == shot.id {
                        Text("Closest to the pose").font(.poser(20, .semibold))
                    }
                    takeStrip(pose, active: shot.id)
                    HStack(spacing: 10) {
                        ReviewCircle("Delete take", symbol: "trash") { delete([shot.id]) }
                        if !deleted.isEmpty {
                            undoBar
                        } else {
                            FilledAction(shot.isBest == true ? "Undo best pick" : "Pick as best",
                                         quiet: shot.isBest == true) {
                                perform { try store.pickBest(shot, selected: shot.isBest != true) }
                            }
                        }
                        ReviewCircle("Share take", symbol: "square.and.arrow.up") { preview = .share }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func takePhoto(_ shot: CompletedShot, pose: ShotPose) -> some View {
        Color.poserTile
            .overlay {
                if let image = (photoID == shot.id ? displayedPhoto : nil) ?? store.photoThumbnail(for: shot) {
                    Image(uiImage: image).resizable().scaledToFit().accessibilityHidden(true)
                }
            }
            .overlay {
                if shot.isBest == true, outlinedTake == shot.id, let outline {
                    Image(uiImage: outline).resizable().scaledToFit()
                        .transition(reduceMotion ? .opacity : .scale(scale: 1.02).combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .clipped()
            .clipShape(.rect(bottomLeadingRadius: 30, bottomTrailingRadius: 30))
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
                HStack(alignment: .top, spacing: 6) {
                    ReviewCircle(surfaceBackLabel, symbol: fromCamera || original?.poses.count == 1 ? "xmark" : "chevron.left", overPhoto: true) { back() }
                    ReviewCircle("All takes", symbol: "square.grid.2x2", overPhoto: true) {
                        gridPose = pose.id
                        surface = .grid
                    }
                    Spacer()
                    if let reference = store.referenceThumbnail(for: shot) {
                        Button { preview = .reference } label: {
                            StickerView(image: reference).frame(width: 74, height: 104)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("View pose reference")
                    }
                }
                .padding(.horizontal, 15)
                .padding(.top, 10)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 25).onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                moveTake(value.translation.width < 0 ? 1 : -1, pose: pose)
            })
            .accessibilityAction(named: Text("Peel sticker")) { preview = .peel }
            .onLongPressGesture { preview = .peel }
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
                                .frame(width: 55, height: 68)
                        }
                        .buttonStyle(.plain)
                        .id(shot.id)
                        .accessibilityLabel("Take \(index + 1) of \(pose.takes.count)")
                        .accessibilityValue(shot.isBest == true ? "Best take" : "")
                        .accessibilityAddTraits(shot.id == id ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 20)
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
        VStack(spacing: 6) {
            reviewHeader(original.map { shotDay($0.date) } ?? "Outing", trailing: "Select", backLabel: "Close outing") {
                selection = []
                selecting = true
                gridPose = nil
                surface = .grid
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if let reference = store.referenceThumbnail(for: pose.best) {
                    Button {
                        active = pose.best.id
                        preview = .reference
                    } label: {
                        StickerView(image: reference).frame(width: 62, height: 78)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("View reference for pose \(position + 1)")
                }
                Text(takeLabel(pose.takes.count)).font(.poser(17, .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { shootAgain(pose.best) } label: {
                    Text("Shoot again").font(.poser(15, .semibold))
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .background(Color.poserTile, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), alignment: .leading, spacing: 10) {
                ForEach(pose.takes) { shot in
                    Button {
                        active = shot.id
                        surface = .take
                    } label: {
                        tile(shot, best: pose.best.id == shot.id, selected: false, size: .grid)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(takeAccessibility(shot, in: pose.takes, best: pose.best.id == shot.id))
                    .contextMenu { Button("Peel sticker", systemImage: "seal") { active = shot.id; preview = .peel } }
                }
            }
        }
    }

    private var gridView: some View {
        let takes = gridShots
        let includesBest = takes.contains { selection.contains($0.id) && $0.isBest == true }
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: takes.count <= 4 ? 2 : 3)
        return VStack(spacing: 10) {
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
                                tile(shot, best: isBest, selected: selection.contains(shot.id), size: .grid)
                            }
                            .buttonStyle(.plain)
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
                                 fill: Color(red: 0.78, green: 0.12, blue: 0.19)) { delete(selection) }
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
            .padding(.bottom, 8)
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
        HStack(spacing: 12) {
            ReviewCircle(backLabel, symbol: "chevron.left", action: back)
            Text(title).font(.poser(28, .bold)).tracking(-0.55)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if trailingEnabled {
                Button(trailing, action: action).font(.poser(17, .semibold))
                    .foregroundStyle(Color.poserLink).frame(minWidth: 44, minHeight: 44)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 5)
    }

    private enum TileSize { case strip, grid }

    private func tile(_ shot: CompletedShot, best: Bool, selected: Bool, size: TileSize) -> some View {
        let radius: CGFloat = size == .grid ? 14 : 9
        return Color.poserTile
            .aspectRatio(size == .grid ? 0.66 : 0.81, contentMode: .fit)
            .overlay {
                if let image = store.photoThumbnail(for: shot) { CroppedShot(image: image) }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .overlay(alignment: .bottomLeading) {
                if best, size == .grid {
                    Text("Best").font(.poser(13, .semibold)).foregroundStyle(Color.poserInk)
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(Color.poserPage, in: Capsule()).padding(5)
                }
            }
            .overlay(alignment: .topTrailing) {
                if selected && size == .grid || best && size == .strip {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white, Color.poserBlue)
                        .background(.white, in: Circle())
                        .padding(5)
                }
            }
            .padding(2)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: radius + 2).strokeBorder(Color.poserLink, lineWidth: 2)
                }
            }
            .accessibilityHidden(true)
    }

    private var undoBar: some View {
        HStack {
            Text("\(takeLabel(deleted.count)) deleted").font(.poser(15, .semibold))
            Spacer(minLength: 8)
            Button("Undo") {
                perform {
                    try store.undoDeletion()
                    active = beforeDelete
                    deleted = []
                }
            }
            .font(.poser(15, .bold))
            .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .foregroundStyle(.white)
        .background(Color(white: 0.14), in: Capsule())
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

    func render(_ image: UIImage) -> UIImage? {
        guard let oriented = CIImage(image: image, options: [.applyOrientationProperty: true]) else { return nil }
        let photo = oriented.transformed(by: CGAffineTransform(translationX: -oriented.extent.minX,
                                                               y: -oriented.extent.minY))
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        guard VisionRunner.perform(request, on: VNImageRequestHandler(ciImage: photo)) == nil,
              let maskBuffer = request.results?.first?.pixelBuffer else { return nil }
        let rawMask = CIImage(cvPixelBuffer: maskBuffer)
        let size = photo.extent.size
        let mask = rawMask.transformed(by: CGAffineTransform(scaleX: size.width / rawMask.extent.width,
                                                             y: size.height / rawMask.extent.height))
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.6])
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
    let action: () -> Void

    init(_ label: String, symbol: String, overPhoto: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.symbol = symbol
        self.overPhoto = overPhoto
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                .frame(width: 46, height: 46)
                .foregroundStyle(overPhoto ? .white : Color.poserInk)
                .background(overPhoto ? Color.black.opacity(0.5) : .poserTile, in: Circle())
        }
        .buttonStyle(.plain)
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
            .buttonStyle(.plain)
    }
}

private struct FilledActionLabel: View {
    let title: String
    var quiet = false
    var fill = Color.poserBlue

    var body: some View {
        Text(title).font(.poser(17, .semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 54)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var peel: Bool
    @State private var detent: PresentationDetent = .large
    @State private var sticker: UIImage?
    @State private var photoData: Data?
    @State private var stickerData: Data?
    @State private var loaded = false
    @State private var curled = false
    @State private var saving = false
    @State private var notice: String?

    init(photo: UIImage, peel: Bool) {
        self.photo = photo
        _peel = State(initialValue: peel)
        _detent = State(initialValue: .height(peel ? 545 : 470))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text(peel && (sticker != nil || !loaded) ? "Peel it off" : "Share")
                    .font(.poser(22, .semibold)).accessibilityAddTraits(.isHeader)
                if peel, let sticker {
                    peeledSticker(sticker)
                    Text("Drag the sticker into a message or share it below.")
                        .font(.poser(17)).foregroundStyle(Color.poserSecondary)
                        .multilineTextAlignment(.center)
                    if let stickerData { share("Send as a sticker", data: stickerData, image: sticker) }
                    saveButton(sticker, title: "Save to Photos", transparentData: stickerData)
                } else {
                    HStack(spacing: 14) {
                        Image(uiImage: photo).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .accessibilityLabel("Photo preview")
                        if let sticker {
                            Image(uiImage: sticker).resizable().scaledToFit()
                                .shadow(color: .black.opacity(0.18), radius: 5, y: 3)
                                .accessibilityLabel("Sticker preview")
                        }
                    }
                    .frame(height: 220)
                    if !loaded { ProgressView().accessibilityLabel("Preparing sticker") }
                    if let photoData {
                        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                        layout {
                            share("Share photo", data: photoData, image: photo)
                            if let sticker, let stickerData { share("Share sticker", data: stickerData, image: sticker) }
                        }
                    }
                    let actions = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 18))
                    actions {
                        saveButton(photo, title: "Save photo to Photos")
                        if sticker != nil {
                            Button("Peel sticker") {
                                peel = true
                                detent = .height(545)
                                animatePeel()
                            }
                            .font(.poser(17, .semibold))
                            .foregroundStyle(Color.poserLink)
                            .frame(minHeight: 44)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 22)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Color.poserInk)
        .background(Color.poserPage)
        .presentationDetents([.height(470), .height(545), .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .task {
            photoData = photo.pngData()
            sticker = await StickerRenderer.sticker(from: photo)
            guard !Task.isCancelled else { return }
            stickerData = sticker?.pngData()
            loaded = true
            if peel { animatePeel() }
        }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK") { notice = nil }
        }
    }

    private func animatePeel() {
        guard !reduceMotion else { return }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.73)) { curled = true }
    }

    private func peeledSticker(_ sticker: UIImage) -> some View {
        Image(uiImage: sticker).resizable().scaledToFit()
            .rotationEffect(.degrees(curled ? -7 : 0))
            .shadow(color: .black.opacity(0.24), radius: curled ? 14 : 4, y: curled ? 11 : 2)
            .frame(height: 280)
            .overlay(alignment: .bottom) {
                if curled {
                    Image(uiImage: sticker).resizable().scaledToFit()
                        .colorMultiply(.black)
                        .colorInvert()
                        .frame(height: 280)
                        .mask(alignment: .bottom) {
                            PeelFold().fill(.white).frame(width: 104, height: 52)
                        }
                        .rotation3DEffect(.degrees(47), axis: (x: 1, y: 0, z: 0), anchor: .bottom)
                        .rotationEffect(.degrees(-16), anchor: .bottom)
                        .shadow(color: .black.opacity(0.32), radius: 7, y: 8)
                }
            }
            .draggable(ShareImage(data: stickerData ?? Data())) {
                Image(uiImage: sticker).resizable().scaledToFit().frame(width: 130, height: 170)
            }
            .accessibilityLabel("Peeled sticker preview")
    }

    private func share(_ title: String, data: Data, image: UIImage) -> some View {
        ShareLink(item: ShareImage(data: data), preview: SharePreview(title, image: Image(uiImage: image))) {
            FilledActionLabel(title: title)
        }
        .buttonStyle(.plain)
    }

    private func saveButton(_ image: UIImage, title: String, transparentData: Data? = nil) -> some View {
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
    }
}

private struct PeelFold: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 0, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.width * 0.38, y: rect.height * 0.24),
                              control: CGPoint(x: rect.width * 0.22, y: rect.height * 0.92))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: 0),
                              control: CGPoint(x: rect.width * 0.57, y: rect.height * 0.08))
            path.addQuadCurve(to: CGPoint(x: rect.width * 0.82, y: rect.maxY),
                              control: CGPoint(x: rect.width * 0.94, y: rect.height * 0.67))
            path.closeSubpath()
        }
    }
}

private struct ProfileAvatar: View {
    let image: UIImage?
    let initials: String
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Circle().fill(scheme == .dark ? Color.poserTile : Color(red: 0.84, green: 0.89, blue: 1))
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Text(initials).font(.poser(size > 60 ? 28 : 17, .semibold))
                        .foregroundStyle(Color.poserInk)
                        .minimumScaleFactor(0.45).lineLimit(1)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .accessibilityHidden(true)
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
                HStack(spacing: 8) {
                    ReviewCircle("Close profile", symbol: "chevron.left") { dismiss() }
                    Spacer()
                    if !stickers.isEmpty {
                        ReviewCircle("Share your stickers", symbol: "square.and.arrow.up") { share = true }
                    }
                    ReviewCircle("Settings", symbol: "slider.horizontal.3") { settings = true }
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(spacing: 16) {
                            ProfileAvatar(image: profile.avatarImage, initials: profile.initials, size: 88)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.profile.displayName).font(.poser(34, .bold)).tracking(-0.7)
                                    .accessibilityAddTraits(.isHeader)
                                Button { edit = true } label: {
                                    Text("Edit").font(.poser(15, .semibold))
                                        .padding(.horizontal, 16).frame(minHeight: 44)
                                        .background(Color.poserTile, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Edit name and picture")
                            }
                        }
                        if stickers.isEmpty {
                            ContentUnavailableView("No stickers yet", systemImage: "photo.on.rectangle",
                                                   description: Text("Your best takes appear here."))
                                .frame(maxWidth: .infinity)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
                                ForEach(stickers) { shot in
                                    if let image = store.photoThumbnail(for: shot) {
                                        Button { peel = shot } label: {
                                            StickerView(image: image).frame(height: 162)
                                                .frame(maxWidth: .infinity)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Peel sticker from \(shotDay(shot.createdAt))")
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 22)
                    .frame(maxWidth: 650)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationBarHidden(true)
            .navigationDestination(isPresented: $settings) { PoserSettings() }
            .sheet(isPresented: $edit) { EditStickerProfile(shots: stickers, initialName: profile.profile.displayName) }
            .sheet(isPresented: $share) { StickerSheetPreview(shots: stickers) }
            .sheet(item: $peel) { shot in
                if let image = store.photo(for: shot) { ShotSharePreview(photo: image, peel: true) }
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
            VStack(spacing: 18) {
                Text("Your name and picture").font(.poser(22, .semibold))
                    .accessibilityAddTraits(.isHeader)
                ProfileAvatar(image: avatar ?? profile.avatarImage, initials: profile.initials, size: 122)
                ScrollView(.horizontal) {
                    HStack(spacing: 9) {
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
                                    StickerView(image: image)
                                        .frame(width: 56, height: 56)
                                        .background(Color.poserTile, in: Circle())
                                        .clipShape(Circle())
                                        .padding(2)
                                        .overlay { if selected == shot.id { Circle().strokeBorder(Color.poserLink, lineWidth: 2) } }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Use sticker from \(shotDay(shot.createdAt))")
                                .accessibilityAddTraits(selected == shot.id ? .isSelected : [])
                            }
                        }
                        PhotosPicker(selection: $picked, matching: .images) {
                            Image(systemName: "plus").font(.system(size: 19, weight: .medium))
                                .frame(width: 56, height: 56).background(Color.poserTile, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Choose profile photo")
                    }
                    .padding(.horizontal, 2)
                }
                .scrollIndicators(.hidden)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Name").font(.poser(15, .medium)).foregroundStyle(Color.poserSecondary)
                    TextField("Name", text: $name)
                        .textContentType(.name)
                        .font(.poser(17))
                        .padding(.horizontal, 14).frame(minHeight: 52)
                        .background(Color.poserTile, in: RoundedRectangle(cornerRadius: 14))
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
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.poserPage)
        .foregroundStyle(Color.poserInk)
        .presentationDetents([.medium, .large])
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

private struct StickerSheetPreview: View {
    let shots: [CompletedShot]
    @EnvironmentObject private var store: ShootStore
    @State private var sheet: UIImage?
    @State private var data: Data?
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 18) {
            Text("Share your stickers").font(.poser(22, .semibold)).accessibilityAddTraits(.isHeader)
            if let sheet, let data {
                ScrollView {
                    Image(uiImage: sheet).resizable().scaledToFit()
                        .frame(maxWidth: 390)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Complete sticker sheet preview")
                }
                ShareLink(item: ShareImage(data: data),
                          preview: SharePreview("Poser sticker sheet", image: Image(uiImage: sheet))) {
                    FilledActionLabel(title: "Share")
                }
                .buttonStyle(.plain)
            } else if loaded {
                ContentUnavailableView("No pictures to share", systemImage: "photo.on.rectangle")
            } else {
                ProgressView("Preparing your sticker sheet").frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .background(Color.poserPage)
        .foregroundStyle(Color.poserInk)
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
            let rows = (images.count + 2) / 3
            let width = 660.0
            let height = Double(rows) * 280 + 32
            let scale = min(1, 9000 / height)
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
            sheet = renderer.image { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                for (index, image) in images.enumerated() {
                    let cell = CGRect(x: 16 + (index % 3) * 210, y: 16 + (index / 3) * 280, width: 207, height: 270)
                    let fit = min(cell.width / max(image.size.width, 1), cell.height / max(image.size.height, 1))
                    let size = CGSize(width: image.size.width * fit, height: image.size.height * fit)
                    image.draw(in: CGRect(x: cell.midX - size.width / 2, y: cell.midY - size.height / 2,
                                          width: size.width, height: size.height))
                }
            }
            data = sheet?.pngData()
        }
    }
}

private struct PoserSettings: View {
    @EnvironmentObject private var store: ShootStore
    @EnvironmentObject private var profile: UserProfileStore
    @EnvironmentObject private var inspiration: InspirationStore
    @EnvironmentObject private var likes: ReferenceLikeStore
    @AppStorage("poser.appearance") private var appearance = "system"
    @AppStorage("poser.autoSave") private var autoSave = false
    @AppStorage("poser.recentSearches") private var recent = Data()
    @State private var confirming = false
    @State private var failed = false

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
    private var storage: String { ByteCountFormatter.string(fromByteCount: store.storageSize(), countStyle: .file) }

    var body: some View {
        List {
            Section {
                Toggle("Also save shots to Photos", isOn: $autoSave)
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.navigationLink)
            } header: { heading("General") }

            Section {
                NavigationLink {
                    SettingsText(title: "Shots on this phone",
                                 text: "\(storage) used by your shots and their pose references. Manage individual takes in Shots.")
                } label: {
                    LabeledContent("Shots on this phone", value: storage)
                }
                Button("Delete everything", role: .destructive) { confirming = true }
                    .foregroundStyle(Color.poserDelete)
            } header: {
                heading("Your stuff")
            } footer: {
                Text("Your shots and saved poses stay on this phone. There is no account.")
                    .font(.poser(15)).foregroundStyle(Color.poserSecondary)
            }

            Section {
                NavigationLink("How Poser works") {
                    SettingsText(title: "How Poser works",
                                 text: "Pick a pose or scan a place for ideas. Line up the photo with the pose you chose, then take as many shots as you like. In Shots, pick a best take for each pose and share it as a photo or a sticker.")
                }
                if let feedback = URL(string: "https://github.com/Neal-Kotval/Poser/issues/new") {
                    Link(destination: feedback) {
                        HStack {
                            Text("Send feedback").foregroundStyle(Color.poserInk)
                            Spacer()
                            Image(systemName: "arrow.up.right").foregroundStyle(Color.poserSecondary)
                        }
                    }
                }
                NavigationLink("Privacy policy") {
                    SettingsText(title: "Privacy policy",
                                 text: "Poser keeps your shots, saved poses, profile and recent searches on this phone. It uses the camera to help you line up a pose, and processes photos on your device. Photo Library access is used when you choose a photo or save one to Photos. When you share, you choose where your image goes. You can remove Poser’s local data in Settings.")
                }
            } header: { heading("Help") }

            VStack(spacing: 0) {
                Image("nap").resizable().scaledToFit().frame(width: 92, height: 80)
                    .accessibilityHidden(true)
                Text("Poser \(version)").font(.poser(13)).foregroundStyle(Color.poserSecondary)
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            .padding(.vertical, 8)
        }
        .font(.poser(17))
        .tint(.poserBlue)
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.poserPage)
        .foregroundStyle(Color.poserInk)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.large)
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
            .textCase(nil).accessibilityAddTraits(.isHeader)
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
    }
}
