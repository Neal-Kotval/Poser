import AVFoundation
import PhotosUI
import SwiftUI

enum HomePaging {
    static func allowsSwipe(start: CGPoint, translation: CGSize, excluding frame: CGRect,
                            viewportWidth: CGFloat? = nil) -> Bool {
        guard (frame.isNull || !frame.insetBy(dx: -16, dy: -16).contains(start)),
              abs(translation.width) > abs(translation.height) * 2 else { return false }
        guard let width = viewportWidth else { return true }
        // Only an inward drag from an outside edge can navigate. Interior
        // horizontal scrolling never competes with page navigation.
        if start.x <= 28 { return translation.width > 0 }
        if start.x >= width - 28 { return translation.width < 0 }
        return false
    }

    static func pageStep(translation: CGSize, viewportWidth: CGFloat) -> Int? {
        guard abs(translation.width) >= max(96, viewportWidth * 0.28),
              abs(translation.width) > abs(translation.height) * 2 else { return nil }
        return translation.width < 0 ? 1 : -1
    }
}

enum HomeFeedPaging {
    static let pageSize = 24
    static let loadDelay: Duration = .seconds(1)

    static func nextCount(current: Int, total: Int, pageSize: Int = pageSize) -> Int {
        min(total, max(current, 0) + pageSize)
    }

    static func shouldLoadMore(contentHeight: CGFloat, viewportHeight: CGFloat,
                               remaining: CGFloat, visibleCount: Int, total: Int) -> Bool {
        contentHeight > viewportHeight && remaining < 900 && visibleCount < total
    }
}

struct HomeView: View {
    private enum Destination: String {
        case poses, shots
    }

    private enum Intro: String {
        case welcome, pick, complete
    }

    private struct Launch: Identifiable {
        let id = UUID()
        var pose: PoseChoice?
        var scanImage: UIImage?
        var source: UUID?
        var fromIntro = false
    }

    private struct PoseTile: Identifiable {
        enum Entry {
            case reference(ReferenceAsset)
            case imported(InspirationItem)
        }

        let entry: Entry

        var id: UUID {
            switch entry {
            case .reference(let asset): asset.id
            case .imported(let item): item.id
            }
        }

        var title: String {
            switch entry {
            case .reference(let asset): asset.title
            case .imported(let item): item.title
            }
        }
    }

    private struct Review: Identifiable {
        var id = UUID()
        let item: InspirationItem
        let inspect: ImportInspection?
        let photo: UIImage
        let quick: Bool
    }

    private struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let actionTitle: String
        let action: () throws -> Void
    }

    private struct ShotLink: Identifiable {
        let id: UUID
    }

    @StateObject private var shoots = ShootStore()
    @StateObject private var inspiration = InspirationStore()
    @StateObject private var profile = UserProfileStore()
    @StateObject private var bookmarks = ReferenceLikeStore()

    @AppStorage("poser.onboarding") private var intro: Intro = .welcome
    @AppStorage("poser.didHandOver") private var didHandOver = false
    @AppStorage("poser.recentSearches") private var recentData = Data()
    @SceneStorage("poser.tab") private var destination: Destination = .poses
    @SceneStorage("poser.place") private var placeID = "cafe"
    @SceneStorage("poser.isSearching") private var searching = false
    @SceneStorage("poser.searchQuery") private var query = ""
    @SceneStorage("poser.poseAnchor") private var poseAnchor: String?
    @SceneStorage("poser.searchAnchor") private var searchAnchor: String?
    @SceneStorage("poser.retainedPose") private var retainedPose: String?
    @SceneStorage("poser.retainedScan") private var retainedScan: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @Namespace private var cameraTransition
    @FocusState private var searchFocused: Bool
    @State private var visibleCards: Set<UUID> = []
    @State private var launch: Launch?
    @State private var permission: Launch?
    @State private var handover: Launch?
    @State private var resumeScan: UIImage?
    @State private var shootCount = 0
    @State private var lastShot: UUID?
    @State private var openedShot: ShotLink?
    @State private var peeledShot: CompletedShot?
    @State private var showingProfile = false
    @State private var notice: Notice?
    @State private var error: String?
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var replacementPhotos: [PhotosPickerItem] = []
    @State private var importBusy = false
    @State private var showingReview = false
    @State private var review: Review?
    @State private var afterReview: Launch?
    @State private var demoConfigured = false

    private static let arguments = ProcessInfo.processInfo.arguments
    private static let bypassIntro = ["-PoserDemoProfile", "-PoserTab", "-PoserOpenHome", "-PoserTryPose"]
        .contains { arguments.contains($0) }
    private static let places: [(id: String, title: String, art: String?, settings: Set<String>)] = [
        ("saved", "Saved", nil, []),
        ("cafe", "Café", "cup", ["cafe"]),
        ("street", "Street", "taxi", ["street", "wall", "window"]),
        ("stairs", "Steps", "steps", ["stairs"]),
        ("grass", "Grass", "flower", ["park", "garden", "landscape"]),
        ("water", "Water", "boat", ["beach", "waterfront"])
    ]
    private static let introAssets = ["1128222144176516756", "15129348744793566", "423901383693688612",
                                      "1057712662502407347", "953918764893936185", "867717053234267492"]
        .compactMap { ReferenceCatalog.byPin[$0] }
    private static let cafeAssets = ["1128222144176516756", "1051731319256218806",
                                     "22095854416207081", "1120833426002425867"]
        .compactMap { ReferenceCatalog.byPin[$0] }

    private var isOnboarding: Bool { intro != .complete && !Self.bypassIntro }
    private var isSaved: Bool { placeID == "saved" }
    private var recent: [String] { (try? JSONDecoder().decode([String].self, from: recentData)) ?? [] }
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 14, alignment: .top), count: textSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        ZStack {
            Group {
                if isOnboarding {
                    if intro == .welcome { welcome } else { pickIntro }
                } else {
                    tabs
                }
            }
            .accessibilityHidden(permission != nil)
            .allowsHitTesting(permission == nil)
            if let permission { permissionRationale(permission) }
        }
        .foregroundStyle(Color.poserInk)
        .background(Color.poserPage.ignoresSafeArea())
        .fullScreenCover(item: $handover, onDismiss: openQueuedLaunch) { next in
            handoverScreen(next)
                .preferredColorScheme(.dark)
        }
        .fullScreenCover(item: $launch, onDismiss: didCloseCamera) { next in
            if let source = next.source, !reduceMotion {
                camera(next).navigationTransition(.zoom(sourceID: source, in: cameraTransition))
            } else {
                camera(next)
            }
        }
        .fullScreenCover(item: $openedShot, onDismiss: openQueuedLaunch) { link in
            ShotReviewView(shotID: link.id, fromCamera: false, onShoot: { pose in
                openedShot = nil
                afterReview = Launch(pose: pose)
            }, onClose: { openedShot = nil })
        }
        .sheet(isPresented: $showingProfile) { ProfileSheet() }
        .sheet(item: $peeledShot) { shot in
            if let photo = shoots.photo(for: shot) { ShotSharePreview(photo: photo, peel: true) }
        }
        .fullScreenCover(isPresented: $showingReview, onDismiss: openQueuedLaunch) {
            reviewScreen
                .alert("Couldn’t finish", isPresented: errorIsPresented) { Button("OK") { error = nil } } message: {
                    Text(error ?? "")
                }
        }
        .alert("Couldn’t finish", isPresented: errorIsPresented) { Button("OK") { error = nil } } message: {
            Text(error ?? "")
        }
        .onChange(of: pickedPhotos) { _, photos in
            guard !photos.isEmpty else { return }
            pickedPhotos = []
            Task { await importPhotos(photos) }
        }
        .onChange(of: replacementPhotos) { _, photos in
            guard let photo = photos.first, let review else { return }
            replacementPhotos = []
            Task { await replacePhoto(photo, in: review) }
        }
        .environmentObject(shoots)
        .environmentObject(inspiration)
        .environmentObject(profile)
        .environmentObject(bookmarks)
        .task(configureDemo)
    }

    private var errorIsPresented: Binding<Bool> {
        Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    }

    private var tabs: some View {
        VStack(spacing: 0) {
            ZStack {
                poses
                    .opacity(destination == .poses ? 1 : 0)
                    .allowsHitTesting(destination == .poses)
                    .accessibilityHidden(destination != .poses)
                if destination == .shots {
                    ShotsView(onOpen: { openedShot = ShotLink(id: $0.id) }, onPeel: { peeledShot = $0 },
                              onProfile: { showingProfile = true }, onBrowse: showPoses)
                }
            }
            if destination != .poses || !searchFocused {
                VStack(spacing: 6) {
                    if let notice { noticeBar(notice) }
                    if destination != .poses || !searching { tabBar }
                }
                .background(Color.poserPage)
            }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            tabButton("Poses", icon: "square.grid.2x2", selected: destination == .poses, action: showPoses)
            tabButton("Scan", icon: "viewfinder", selected: false) {
                let denied = AVCaptureDevice.authorizationStatus(for: .video) == .denied
                let previous = denied ? resumeScan ?? retainedReference(retainedScan)?.image : nil
                begin(Launch(scanImage: previous))
            }
            tabButton("Shots", icon: "tray", selected: destination == .shots) {
                searchFocused = false
                if notice?.actionTitle == "Undo" { notice = nil }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { destination = .shots }
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 4)
    }

    private func tabButton(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium))
                Text(title).font(.poser(11, .medium))
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(selected ? Color.poserLink : Color.poserSecondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func showPoses() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { destination = .poses }
    }

    private var poses: some View {
        VStack(spacing: 0) {
            if searching {
                searchScreen
                    .transition(.opacity)
            } else {
                posesHeader
                placeRail
                poseWall
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isSaved, !searching, !inspiration.pending.isEmpty {
                pendingBar
            } else if !searching, let pose = retainedReference(retainedPose) {
                secondary("Try the pose you picked") { begin(Launch(pose: pose)) }
                    .background(Color.poserPage)
            }
        }
    }

    private var posesHeader: some View {
        HStack(spacing: 6) {
            Text("Poses")
                .font(.poser(34, .bold))
                .tracking(-0.7)
                .accessibilityAddTraits(.isHeader)
            if let art = Self.places.first(where: { $0.id == placeID })?.art {
                Image(art)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 66, height: 58)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 4)
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { searching = true }
            } label: {
                circle("magnifyingglass")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search poses")
            PhotosPicker(selection: $pickedPhotos, maxSelectionCount: 10,
                         selectionBehavior: .ordered, matching: .images) {
                circle("plus")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Import photos")
            .disabled(importBusy)
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 62)
    }

    private var placeRail: some View {
        ScrollViewReader { rail in
            ScrollView(.horizontal) {
                HStack(spacing: 22) {
                    ForEach(Self.places, id: \.id) { place in
                        let selected = place.id == placeID
                        Button {
                            guard !selected else { return }
                            poseAnchor = nil
                            placeID = place.id
                        } label: {
                            Text(place.title)
                                .font(.poser(17, .medium))
                                .fixedSize()
                                .foregroundStyle(selected ? Color.poserLink : Color.poserSecondary)
                                .padding(.vertical, 4)
                                .overlay(alignment: .bottom) {
                                    if selected {
                                        Capsule().fill(Color.poserLink).frame(height: 2)
                                            .padding(.horizontal, 2)
                                    }
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                        .id(place.id)
                    }
                }
                .padding(.horizontal, 20)
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.leading)
            .onChange(of: placeID, initial: true) { _, place in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { rail.scrollTo(place, anchor: .center) }
            }
        }
    }

    private var wallTiles: [PoseTile] {
        if isSaved {
            return inspiration.items.map { PoseTile(entry: .imported($0)) }
                + ReferenceCatalog.items.filter { bookmarks.isLiked($0.assetName) }.map { PoseTile(entry: .reference($0)) }
        }
        let tags = Self.places.first(where: { $0.id == placeID })?.settings ?? ["cafe"]
        let featured = placeID == "cafe" ? Self.cafeAssets : []
        let featuredIDs = Set(featured.map(\.id))
        let rest = ReferenceCatalog.items.filter { tags.contains($0.setting ?? "") && !featuredIDs.contains($0.id) }
        return (featured + rest).map { PoseTile(entry: .reference($0)) }
    }

    private var poseWall: some View {
        ScrollView {
            if wallTiles.isEmpty {
                VStack(spacing: 9) {
                    Text("No saved poses yet").font(.poser(22, .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Bookmark a pose or add a photo to find it here.")
                        .font(.poser(17)).foregroundStyle(Color.poserSecondary)
                        .multilineTextAlignment(.center)
                    Button("Browse poses") {
                        poseAnchor = nil
                        placeID = "cafe"
                    }
                    .font(.poser(17, .semibold))
                    .foregroundStyle(Color.poserLink)
                    .frame(minHeight: 44)
                }
                .frame(maxWidth: .infinity)
                .padding(32)
            } else {
                wall(wallTiles)
            }
        }
        .scrollPosition(id: $poseAnchor, anchor: .top)
        .id(placeID)
        .overlay(alignment: .top) {
            if importBusy, !showingReview {
                ProgressView("Reading photos…")
                    .font(.poser(15, .medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
            }
        }
    }

    private func wall(_ tiles: [PoseTile]) -> some View {
        let singleColumn = textSize.isAccessibilitySize
        let step = singleColumn ? 1 : 4
        let starts = Array(stride(from: 0, to: tiles.count, by: step))
        return LazyVStack(spacing: 14) {
            ForEach(starts, id: \.self) { start in
                if singleColumn {
                    poseCard(tiles[start], offset: start).id(tiles[start].id.uuidString)
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(0..<2, id: \.self) { column in
                            VStack(spacing: 14) {
                                ForEach([start + column, start + column + 2], id: \.self) { index in
                                    if index < tiles.count { poseCard(tiles[index], offset: index) }
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .id(tiles[start].id.uuidString)
                }
            }
        }
        .scrollTargetLayout()
        .padding(.horizontal, 20)
        .padding(.top, 30)
        .padding(.bottom, 16)
    }

    private func tileImage(_ tile: PoseTile, full: Bool = false) -> UIImage? {
        switch tile.entry {
        case .reference(let asset): full ? asset.image ?? asset.preview : asset.preview ?? asset.image
        case .imported(let item): full ? inspiration.poseImage(for: item) : inspiration.image(for: item)
        }
    }

    private func poseCard(_ tile: PoseTile, offset: Int) -> some View {
        let aspect: CGFloat = [0.75, 0.87, 0.79, 0.71][offset % 4]
        return Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                if let image = tileImage(tile) {
                    Button {
                        guard let full = tileImage(tile, full: true) else { return }
                        if isSaved { notice = nil }
                        addRecent(query)
                        searchFocused = false
                        begin(Launch(pose: PoseChoice(id: tile.id, image: full), source: tile.id))
                    } label: {
                        PopoutCard(image: image)
                            .contentShape(RoundedRectangle(cornerRadius: 20))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Try \(tile.title)")
                    .matchedTransitionSource(id: tile.id, in: cameraTransition) { $0.clipShape(RoundedRectangle(cornerRadius: 20)) }
                    .overlay(alignment: .topTrailing) { bookmark(tile) }
                    .onScrollVisibilityChange(threshold: 0.25) { visible in
                        if visible { visibleCards.insert(tile.id) } else { visibleCards.remove(tile.id) }
                    }
                }
            }
            .padding(.top, 24)
    }

    private func bookmark(_ tile: PoseTile) -> some View {
        let saved: Bool
        switch tile.entry {
        case .reference(let asset): saved = bookmarks.isLiked(asset.assetName)
        case .imported: saved = true
        }
        return Button {
            switch tile.entry {
            case .reference(let asset):
                bookmarks.toggle(asset.assetName)
                if isSaved && saved {
                    notice = Notice(title: "Removed from Saved", actionTitle: "Undo") {
                        bookmarks.setSaved(asset.assetName, true)
                    }
                } else {
                    notice = nil
                }
            case .imported(let item):
                do {
                    let undo = try inspiration.removeForUndo(item)
                    notice = Notice(title: "Removed from Saved", actionTitle: "Undo", action: undo)
                } catch { self.error = error.localizedDescription }
            }
        } label: {
            Image(systemName: saved ? "bookmark.fill" : "bookmark")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.black.opacity(0.5), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(saved ? "Remove \(tile.title) from Saved" : "Save \(tile.title)")
    }

    private var pendingBar: some View {
        let count = inspiration.pending.count
        return HStack(spacing: 10) {
            if let first = inspiration.pending.last, let image = inspiration.image(for: first) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
            }
            Text(count == 1 ? "1 photo needs a look" : "\(count) photos need a look")
                .font(.poser(15, .semibold))
            Spacer(minLength: 4)
            Button("Review") {
                openNextReview()
            }
            .font(.poser(15, .semibold))
            .foregroundStyle(Color.poserLink)
            .frame(minWidth: 44, minHeight: 44)
            .disabled(importBusy)
        }
        .padding(.leading, 8)
        .padding(.trailing, 14)
        .padding(.vertical, 5)
        .background(Color.poserPage, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.17), radius: 9, y: 3)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private func noticeBar(_ item: Notice) -> some View {
        HStack {
            Text(item.title).font(.poser(15, .semibold))
            Spacer(minLength: 12)
            Button(item.actionTitle) {
                notice = nil
                do { try item.action() } catch { self.error = error.localizedDescription }
            }
            .font(.poser(15, .bold))
            .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 16)
        .foregroundStyle(Color.poserPage)
        .background(Color.poserInk, in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 20)
        .accessibilityElement(children: .contain)
        .task(id: item.id) {
            if item.actionTitle == "Undo" { return }
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled, notice?.id == item.id { notice = nil }
        }
    }

    private var searchScreen: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Color.poserSecondary)
                        .accessibilityHidden(true)
                    TextField("Search poses", text: $query)
                        .font(.poser(17))
                        .focused($searchFocused)
                        .submitLabel(.search)
                        .onSubmit { submitSearch(query) }
                    if !query.isEmpty {
                        Button {
                            query = ""
                            searchAnchor = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Color.poserSecondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.leading, 16)
                .padding(.trailing, query.isEmpty ? 16 : 0)
                .frame(minHeight: 46)
                .background(Color.poserTile, in: Capsule())
                Button("Cancel") {
                    searchFocused = false
                    searching = false
                    query = ""
                    searchAnchor = nil
                }
                .font(.poser(17, .semibold))
                .foregroundStyle(Color.poserLink)
                .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            ScrollView {
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    searchBrowse
                } else {
                    let results = ReferenceSearch.poses(matching: query)
                    if results.isEmpty {
                        VStack(spacing: 8) {
                            Text("No poses found").font(.poser(22, .semibold))
                                .accessibilityAddTraits(.isHeader)
                            Text("Try a different search.").font(.poser(17)).foregroundStyle(Color.poserSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(32)
                    } else {
                        wall(results.map { PoseTile(entry: .reference($0)) })
                    }
                }
            }
            .scrollPosition(id: $searchAnchor, anchor: .top)
            .onChange(of: query) { searchAnchor = nil }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var searchBrowse: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !recent.isEmpty {
                HStack {
                    Text("Recent").font(.poser(20, .semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Clear") { recentData = Data() }
                        .font(.poser(15, .medium))
                        .foregroundStyle(Color.poserSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("Clear recent searches")
                }
                VStack(spacing: 0) {
                    ForEach(recent, id: \.self) { entry in
                        Button { submitSearch(entry) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "clock").foregroundStyle(Color.poserSecondary)
                                Text(entry).font(.poser(17, .medium))
                                Spacer()
                            }
                            .frame(minHeight: 48)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
                .padding(.bottom, 13)
            }
            Text("Browse by pose").font(.poser(20, .semibold)).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(ReferenceSearch.poseCategories) { category in
                    Button { submitSearch(category.title) } label: {
                        GeometryReader { geometry in
                            ZStack(alignment: .topLeading) {
                                if let image = category.references.first?.preview {
                                    StickerView(image: image)
                                        .frame(width: geometry.size.width * 0.62, height: geometry.size.height * 1.07)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                                        .offset(x: 3, y: 20)
                                }
                                Text(category.title)
                                    .font(.poser(17, .semibold))
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: geometry.size.width * (textSize.isAccessibilitySize ? 0.74 : 0.55), alignment: .leading)
                                    .padding(14)
                            }
                        }
                        .frame(minHeight: textSize.isAccessibilitySize ? 160 : 140)
                        .background(Color.poserTile)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .contentShape(RoundedRectangle(cornerRadius: 20))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private func submitSearch(_ value: String) {
        query = value.trimmingCharacters(in: .whitespacesAndNewlines)
        searchFocused = false
        searchAnchor = nil
        addRecent(query)
    }

    private func addRecent(_ value: String) {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let updated = [cleaned] + recent.filter { $0.compare(cleaned, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame }
        if let encoded = try? JSONEncoder().encode(Array(updated.prefix(8))) { recentData = encoded }
    }

    private func circle(_ symbol: String, onPhoto: Bool = false) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(onPhoto ? .white : Color.poserInk)
            .frame(width: 46, height: 46)
            .background(onPhoto ? .black.opacity(0.5) : Color.poserTile, in: Circle())
            .contentShape(Circle())
    }

    private func actionLabel(_ title: String, quiet: Bool = false) -> some View {
        Text(title)
            .font(.poser(17, .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(quiet ? Color.poserInk : Color.white)
            .frame(maxWidth: .infinity, minHeight: 54)
            .padding(.horizontal, 16)
            .padding(.vertical, 3)
            .background(quiet ? Color.poserTile : Color.poserBlue, in: Capsule())
            .contentShape(Capsule())
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { actionLabel(title) }.buttonStyle(.plain)
    }

    private func secondary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.poser(17, .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.poserLink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func heading(_ title: String, size: CGFloat = 34) -> some View {
        Text(title)
            .font(.poser(size, .bold))
            .tracking(-size * 0.02)
            .accessibilityAddTraits(.isHeader)
    }

    private var welcome: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 10) {
                    welcomeCollage(height: min(geometry.size.height * 0.80, 560))
                    heading("Copy a pose you like")
                    Text("Pick one, and Poser helps you line up the same shot.")
                        .font(.poser(17))
                        .foregroundStyle(Color.poserSecondary)
                        .frame(maxWidth: 245)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
        }
        .safeAreaInset(edge: .bottom) {
            primary("Pick a pose") {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { intro = .pick }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .background(Color.poserPage)
        }
    }

    private func welcomeCollage(height: CGFloat) -> some View {
        GeometryReader { geometry in
            let width = min(geometry.size.width, 540)
            let offsets: [(x: CGFloat, y: CGFloat)] = [(0.18, 0.69), (0.78, 0.3), (0.21, 0.29),
                                                        (0.78, 0.69), (0.51, 0.7), (0.47, 0.27)]
            ZStack {
                ForEach([2, 5, 1, 3, 0, 4], id: \.self) { index in
                    if Self.introAssets.indices.contains(index), let image = Self.introAssets[index].preview {
                        StickerView(image: image)
                            .frame(width: width * 0.43, height: height * (index.isMultiple(of: 2) ? 0.61 : 0.55))
                            .position(x: (geometry.size.width - width) / 2 + width * offsets[index].x,
                                      y: height * offsets[index].y)
                    }
                }
                Image("tourist")
                    .resizable().scaledToFit()
                    .frame(width: width * 0.23)
                    .position(x: (geometry.size.width + width) / 2 - 42, y: height - 42)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: height)
        .clipped()
    }

    private var pickIntro: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        heading("Pick one to try")
                        Spacer()
                        Button("Skip") { finishIntro() }
                            .font(.poser(17, .semibold))
                            .foregroundStyle(Color.poserLink)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    Text("Tap a pose. You can swap it later.")
                        .font(.poser(17)).foregroundStyle(Color.poserSecondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6),
                                              count: textSize.isAccessibilitySize ? 2 : 3), spacing: 14) {
                        ForEach(Self.introAssets) { asset in
                            if let image = asset.preview {
                                Button {
                                    begin(Launch(pose: PoseChoice(id: asset.id, image: asset.image ?? image), fromIntro: true))
                                } label: {
                                    StickerView(image: image)
                                        .frame(height: max(136, min(260, geometry.size.height * 0.33)))
                                        .frame(maxWidth: .infinity)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(asset.title)
                            }
                        }
                    }
                    .padding(.top, 18)
                }
                .padding(20)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if importBusy { ProgressView("Reading photo…").font(.poser(15)) }
                PhotosPicker(selection: $pickedPhotos, maxSelectionCount: 1, matching: .images) {
                    actionLabel("Use my own photo", quiet: true)
                }
                .buttonStyle(.plain)
                .disabled(importBusy)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .background(Color.poserPage)
        }
    }

    private func permissionRationale(_ next: Launch) -> some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 12) {
                    if let image = next.pose?.image {
                        StickerView(image: image)
                            .frame(height: min(geometry.size.height * 0.62, 480))
                    } else {
                        Image("camera").resizable().scaledToFit()
                            .frame(width: 160, height: min(geometry.size.height * 0.52, 320))
                            .accessibilityHidden(true)
                    }
                    heading("Next, the camera")
                    Text(next.pose == nil
                         ? "Poser uses it to find poses for this place. Nothing you shoot is uploaded."
                         : "Poser uses it to show where to stand and what to move. Nothing you shoot is uploaded.")
                        .font(.poser(17))
                        .foregroundStyle(Color.poserSecondary)
                        .frame(maxWidth: 270)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(20)
            }
        }
        .safeAreaInset(edge: .top, alignment: .leading) {
            Button {
                permission = nil
            } label: { circle("xmark") }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                .padding(.leading, 20)
        }
        .safeAreaInset(edge: .bottom) {
            primary("Continue") {
                Task {
                    _ = await AVCaptureDevice.requestAccess(for: .video)
                    permission = nil
                    proceed(next)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .background(Color.poserPage)
        }
        .background(Color.poserPage.ignoresSafeArea())
    }

    private func handoverScreen(_ next: Launch) -> some View {
        GeometryReader { geometry in
            VStack(spacing: 14) {
                if let image = next.pose?.image {
                    Color.clear
                        .overlay {
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: geometry.size.width)
                        }
                        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 30, bottomTrailingRadius: 30))
                        .ignoresSafeArea(edges: .top)
                        .overlay(alignment: .topLeading) {
                            Button {
                                handover = nil
                            } label: { circle("xmark", onPhoto: true) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Close")
                                .padding(16)
                        }
                        .accessibilityElement(children: .contain)
                }
                Text("Hand your phone to\nwhoever is shooting")
                    .font(.poser(22, .semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .accessibilityAddTraits(.isHeader)
                primary("Ready") {
                    didHandOver = true
                    afterReview = next
                    handover = nil
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
        }
        .background(Color.poserPage.ignoresSafeArea())
    }

    private func finishIntro() {
        intro = .complete
        destination = .poses
        searching = false
    }

    private func retainedReference(_ id: String?) -> PoseChoice? {
        guard let id, let uuid = UUID(uuidString: id) else { return nil }
        let image = ReferenceCatalog.asset(id: uuid).flatMap { $0.image ?? $0.preview }
            ?? (inspiration.items + inspiration.pending).first(where: { $0.id == uuid })
                .flatMap { inspiration.image(for: $0) }
        return image.map { PoseChoice(id: uuid, image: $0) }
    }

    private func begin(_ next: Launch) {
        guard launch == nil, permission == nil, handover == nil else { return }
        if next.scanImage != nil {
            presentCamera(next)
            return
        }
        if next.pose == nil && next.scanImage == nil {
            retainedScan = nil
            resumeScan = nil
        }
        #if targetEnvironment(simulator)
        proceed(next)
        #else
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            permission = next
        } else {
            proceed(next)
        }
        #endif
    }

    private func proceed(_ next: Launch) {
        #if targetEnvironment(simulator)
        let authorized = true
        #else
        let authorized = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        if !authorized {
            retainedPose = next.pose?.id.uuidString
            resumeScan = next.scanImage
        }
        #endif
        if authorized {
            retainedPose = nil
            retainedScan = nil
            resumeScan = nil
        }
        if authorized, !didHandOver, !Self.bypassIntro, next.pose != nil {
            handover = next
        } else {
            presentCamera(next)
        }
    }

    private func presentCamera(_ requested: Launch) {
        var next = requested
        if let source = next.source, !visibleCards.contains(source) { next.source = nil }
        if next.fromIntro { finishIntro() }
        searchFocused = false
        shootCount = shoots.shots.count
        lastShot = nil
        launch = next
    }

    private func camera(_ next: Launch) -> some View {
        ShootView(pose: next.pose, scanImage: next.scanImage, onBrowse: {
            launch = nil
            if destination != .poses || !searching { showPoses() }
        }, onClose: { shotID in
            lastShot = shotID
            launch = nil
        })
        .environmentObject(shoots)
        .environmentObject(inspiration)
        .environmentObject(profile)
        .environmentObject(bookmarks)
        .preferredColorScheme(.dark)
    }

    private func didCloseCamera() {
        let count = shoots.shots.count - shootCount
        guard count > 0, let lastShot else { return }
        notice = Notice(title: count == 1 ? "1 take in Shots" : "\(count) takes in Shots", actionTitle: "View") {
            openedShot = ShotLink(id: lastShot)
        }
        self.lastShot = nil
    }

    private func openQueuedLaunch() {
        guard let next = afterReview else { return }
        afterReview = nil
        if didHandOver && AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
            presentCamera(next)
        } else {
            begin(next)
        }
    }

    @MainActor
    private func configureDemo() async {
        guard !demoConfigured else { return }
        demoConfigured = true
        let args = Self.arguments
        guard Self.bypassIntro else { return }
        searching = false
        let requested = args.firstIndex(of: "-PoserTab").flatMap { args.dropFirst($0 + 1).first }
        if requested == "shots" || (requested == nil && args.contains("-PoserDemoProfile") && !args.contains("-PoserOpenHome")) {
            destination = .shots
            if args.contains("-PoserOpenFirstShot"), let shot = shoots.shots.first {
                openedShot = ShotLink(id: shot.id)
            }
        } else {
            destination = .poses
            if args.contains("-PoserOpenSaved") {
                placeID = "saved"
                if inspiration.items.isEmpty && bookmarks.likedIDs.isEmpty {
                    for pose in Self.introAssets { bookmarks.setSaved(pose.assetName, true) }
                }
            }
        }
        if requested == "scan" || args.contains("-PoserTryPose") {
            await Task.yield()
            let pose = args.contains("-PoserTryPose") ? Self.introAssets.first.flatMap { asset in
                (asset.image ?? asset.preview).map { PoseChoice(id: asset.id, image: $0) }
            } : nil
            begin(Launch(pose: pose))
        }
    }

    private func importPhotos(_ photos: [PhotosPickerItem]) async {
        guard !importBusy else { return }
        importBusy = true
        defer { importBusy = false }
        let generation = inspiration.clearGeneration
        let quick = photos.count == 1
        var imported: [UUID] = []
        var failed = 0
        for photo in photos.prefix(10) {
            do {
                let (data, image) = try await readPhoto(photo)
                let inspection = try? await ImportInspection.inspect(image, includeOutlines: quick)
                guard generation == inspiration.clearGeneration else { return }
                let needsReview = quick || inspection?.people.count != 1 || inspection?.people.first?.topHalf == true
                let item = try inspiration.add(inspection?.photo ?? image, source: .photoLibrary,
                                               originalData: data, needsReview: needsReview)
                imported.append(item.id)
                if quick {
                    review = Review(item: item, inspect: inspection, photo: inspection?.photo ?? image, quick: true)
                    showingReview = true
                }
            } catch { failed += 1 }
        }
        if !isOnboarding, !imported.isEmpty {
            placeID = "saved"
            poseAnchor = nil
        }
        if !quick, !imported.isEmpty {
            let ids = Set(imported)
            let added = inspiration.items.filter { ids.contains($0.id) }.count
            notice = added == 0 ? nil : Notice(title: added == 1 ? "1 pose added" : "\(added) poses added",
                                               actionTitle: "Undo") { try inspiration.remove(ids: ids) }
        }
        if failed > 0 {
            error = failed == 1 ? "One photo couldn’t be imported. Try choosing it again."
                : "\(failed) photos couldn’t be imported. Try choosing them again."
        }
    }

    private func readPhoto(_ item: PhotosPickerItem) async throws -> (Data, UIImage) {
        guard let data = try await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else { throw InspirationStoreError.imageEncodingFailed }
        return (data, image)
    }

    private func replacePhoto(_ photo: PhotosPickerItem, in previous: Review) async {
        guard !importBusy else { return }
        importBusy = true
        defer { importBusy = false }
        do {
            let (data, image) = try await readPhoto(photo)
            let result = try? await ImportInspection.inspect(image, includeOutlines: true)
            guard inspiration.pending.contains(where: { $0.id == previous.item.id }) else { return }
            let item = try inspiration.add(result?.photo ?? image, source: .photoLibrary, originalData: data,
                                           needsReview: true, replacing: previous.item)
            if showingReview {
                review = Review(item: item, inspect: result, photo: result?.photo ?? image, quick: previous.quick)
            }
        } catch { self.error = error.localizedDescription }
    }

    private func openNextReview() {
        guard let item = inspiration.pending.last else {
            showingReview = false
            review = nil
            return
        }
        guard let photo = inspiration.image(for: item) else {
            let placeholder = UIImage(systemName: "photo") ?? UIImage()
            review = Review(item: item, inspect: nil, photo: placeholder, quick: false)
            showingReview = true
            return
        }
        showingReview = true
        review = nil
        importBusy = true
        Task {
            let result = try? await ImportInspection.inspect(photo, includeOutlines: true)
            importBusy = false
            if showingReview {
                review = Review(item: item, inspect: result, photo: result?.photo ?? photo, quick: false)
            }
        }
    }

    private func finishPhoto(_ review: Review, person: ImportInspection.Person) {
        guard let result = review.inspect else { return }
        do {
            let image = result.image(for: person)
            let saved: InspirationItem?
            if result.people.count > 1 {
                saved = try inspiration.add(image, source: .photoLibrary, originalData: inspiration.originalData(for: review.item),
                                            replacing: review.item, subjectIsolated: true)
            } else {
                saved = try inspiration.accept(review.item)
            }
            guard let saved else { return }
            if review.quick {
                afterReview = Launch(pose: PoseChoice(id: saved.id, image: image), fromIntro: isOnboarding)
                closeReview()
            } else { openNextReview() }
        } catch { self.error = error.localizedDescription }
    }

    private func scanPhoto(_ review: Review) {
        resumeScan = review.photo
        retainedScan = review.item.id.uuidString
        afterReview = Launch(scanImage: review.photo, fromIntro: isOnboarding)
        closeReview()
    }

    private func closeReview() {
        showingReview = false
        review = nil
    }

    private var reviewScreen: some View {
        Group {
            if let review {
                PhotoImportScreen(review: review, importBusy: importBusy, replacement: $replacementPhotos,
                                  onClose: closeReview, onAccept: { finishPhoto(review, person: $0) },
                                  onScan: { scanPhoto(review) }, onSkip: {
                    do {
                        try inspiration.remove(review.item)
                        if review.quick { closeReview() } else { openNextReview() }
                    } catch { self.error = error.localizedDescription }
                })
                .id(review.id)
            } else {
                VStack(alignment: .leading) {
                    Button(action: closeReview) { circle("xmark") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close photo review")
                    ProgressView("Reading photo…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(20)
            }
        }
        .background(Color.poserPage.ignoresSafeArea())
        .foregroundStyle(Color.poserInk)
    }

    private struct PhotoImportScreen: View {
        let review: Review
        let importBusy: Bool
        @Binding var replacement: [PhotosPickerItem]
        let onClose: () -> Void
        let onAccept: (ImportInspection.Person) -> Void
        let onScan: () -> Void
        let onSkip: () -> Void

        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var selected: Int?
        @State private var stickers: [Int: UIImage] = [:]

        private var people: [ImportInspection.Person] { review.inspect?.people ?? [] }
        private var person: ImportInspection.Person? {
            people.count == 1 ? people.first : people.first { $0.id == selected }
        }

        var body: some View {
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 18) {
                        photo
                            .frame(height: max(185, min(geometry.size.height * 0.73, 630)))
                        VStack(spacing: 8) {
                            Text(title)
                                .font(.poser(23, .semibold))
                                .accessibilityAddTraits(.isHeader)
                            if let detail {
                                Text(detail)
                                    .font(.poser(17))
                                    .foregroundStyle(Color.poserSecondary)
                            }
                        }
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                        VStack(spacing: 6) {
                            if people.isEmpty {
                                replacementButton(primary: true)
                                if review.quick {
                                    Button("Find poses for this place", action: onScan)
                                        .buttonStyle(ReviewButtonStyle(primary: false))
                                        .disabled(importBusy)
                                }
                            } else {
                                if let person {
                                    Button(review.quick ? "Use this pose" : "Save this pose") { onAccept(person) }
                                        .buttonStyle(ReviewButtonStyle(primary: true))
                                        .disabled(importBusy)
                                }
                                replacementButton(primary: false)
                            }
                            if !review.quick {
                                Button("Skip this one", action: onSkip)
                                    .buttonStyle(ReviewButtonStyle(primary: false))
                                    .disabled(importBusy)
                            }
                            if importBusy { ProgressView("Reading photo…").font(.poser(15)) }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 12)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .overlay(alignment: .topLeading) {
                    Button(action: onClose) {
                        Image(systemName: "xmark").font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .background(.black.opacity(0.5), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close photo review")
                    .padding(16)
                }
            }
            .task {
                guard let inspection = review.inspect else { return }
                for person in people {
                    guard !Task.isCancelled else { return }
                    if inspection.outlines[person.id] == nil,
                       let sticker = await StickerRenderer.sticker(from: inspection.image(for: person)),
                       !Task.isCancelled {
                        withAnimation(.easeOut(duration: reduceMotion ? 0.25 : 0.16)) {
                            stickers[person.id] = sticker
                        }
                    }
                }
            }
        }

        private var title: String {
            if review.inspect == nil { return "Couldn’t check this photo" }
            if people.isEmpty { return "No one in this photo" }
            if person == nil { return "Tap the person to copy" }
            return person?.topHalf == true ? "Only the top half is showing" : "Got the pose"
        }

        private var detail: String? {
            if review.inspect == nil {
                return review.quick ? "Choose another photo or try a place scan." : "Choose another photo, or skip this one."
            }
            if people.isEmpty {
                return review.quick ? "Try one with a person, or find poses that fit this place." : "Pick a different one, or leave it out."
            }
            if person?.topHalf == true { return "You can still copy the head and arms." }
            return nil
        }

        private var photo: some View {
            GeometryReader { geometry in
                let size = review.photo.size
                let scale = min(geometry.size.width / max(1, size.width), geometry.size.height / max(1, size.height))
                let width = size.width * scale
                let height = size.height * scale
                ZStack {
                    Color.poserTile
                    ZStack {
                        Image(uiImage: review.photo)
                            .resizable().frame(width: width, height: height)
                            .accessibilityLabel("Imported photo")
                        ForEach(people) { person in
                            if let outline = review.inspect?.outlines[person.id] {
                                Image(uiImage: outline).resizable()
                                    .frame(width: width, height: height)
                                    .accessibilityHidden(true)
                            }
                        }
                        if people.count == 1, let person, let sticker = stickers[person.id] {
                            Image(uiImage: sticker)
                                .resizable().scaledToFit()
                                .frame(width: person.box.width * width, height: person.box.height * height)
                                .shadow(color: .black.opacity(0.24), radius: 3, y: 2)
                                .position(x: person.box.midX * width, y: person.box.midY * height)
                                .accessibilityHidden(true)
                        } else if people.count > 1 {
                            ForEach(people) { person in
                                let targetWidth = max(44, person.box.width * width)
                                let targetHeight = max(44, person.box.height * height)
                                Button { selected = person.id } label: {
                                    ZStack(alignment: .bottomTrailing) {
                                        if let sticker = stickers[person.id] {
                                            Image(uiImage: sticker)
                                                .resizable().scaledToFit()
                                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                                .shadow(color: .black.opacity(0.4), radius: 3)
                                        } else if review.inspect?.outlines[person.id] == nil {
                                            RoundedRectangle(cornerRadius: 12)
                                                .strokeBorder(.white, lineWidth: 2)
                                        }
                                        Image(systemName: selected == person.id ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 20, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .frame(width: 32, height: 32)
                                            .background(selected == person.id ? Color.poserBlue : .black.opacity(0.5), in: Circle())
                                    }
                                    .frame(width: targetWidth, height: targetHeight)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Person \(person.id + 1)")
                                .accessibilityAddTraits(selected == person.id ? [.isSelected] : [])
                                .position(x: person.box.midX * width, y: person.box.midY * height)
                            }
                        }
                    }
                    .frame(width: width, height: height)
                }
            }
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 30, bottomTrailingRadius: 30))
        }

        private func replacementButton(primary: Bool) -> some View {
            PhotosPicker(selection: $replacement, maxSelectionCount: 1, matching: .images) {
                ReviewButtonStyle.Label(title: "Choose another photo", primary: primary)
            }
            .buttonStyle(.plain)
            .disabled(importBusy)
        }
    }

    private struct ReviewButtonStyle: ButtonStyle {
        let primary: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .modifier(Chrome(primary: primary))
                .opacity(configuration.isPressed ? 0.78 : 1)
        }

        struct Label: View {
            let title: String
            let primary: Bool

            var body: some View { Text(title).modifier(Chrome(primary: primary)) }
        }

        private struct Chrome: ViewModifier {
            let primary: Bool

            func body(content: Content) -> some View {
                content
                    .font(.poser(17, .semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(primary ? .white : Color.poserLink)
                    .frame(maxWidth: .infinity, minHeight: primary ? 54 : 44)
                    .background(primary ? Color.poserBlue : .clear, in: Capsule())
                    .contentShape(Capsule())
            }
        }
    }
}
