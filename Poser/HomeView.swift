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
        var handsOver = false
        var camera: CameraModel?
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
    @AppStorage("poser.sawWelcome") private var sawWelcome = false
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
    @Environment(\.scenePhase) private var scenePhase
    @Namespace private var cameraTransition
    @FocusState private var searchFocused: Bool
    @State private var visibleCards: Set<UUID> = []
    @State private var launch: Launch?
    @State private var permission: Launch?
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
    @State private var choosingPhotos = false
    @State private var importing: Task<Void, Never>?
    @State private var showingReview = false
    @State private var review: Review?
    @State private var afterReview: Launch?
    @State private var demoConfigured = false
    @State private var frames = ScreenFrames()
    @State private var flights: [Flight] = []
    @State private var landed = false
    @State private var crowdShown = false
    @State private var welcomeShown = false
    @State private var pigeonShown = false
    @State private var pigeonLeft = false
    @State private var pigeonLands = false
    @State private var pickShown = false
    @State private var permissionShown = false
    @State private var touchdown = 0
    @State private var handedOver = false
    @State private var cameraWarm = false
    @State private var cameraShown = false
    @State private var opening = false

    private static let arguments = ProcessInfo.processInfo.arguments
    private static let bypassIntro = ["-PoserDemoProfile", "-PoserTab", "-PoserOpenHome", "-PoserTryPose"]
        .contains { arguments.contains($0) }
    private static let places: [(id: String, title: String, art: String?)] = [
        ("saved", "Saved", nil),
        ("cafe", "Café", "cup"),
        ("street", "Street", "taxi"),
        ("stairs", "Steps", "steps"),
        ("grass", "Grass", "flower"),
        ("water", "Water", "boat")
    ]
    // Everyone here has a cutout sharp enough to fill the space it gets.
    private static let introAssets = ["55169164188410803", "765260161723314754", "607071224804150761",
                                      "1000573242233044334", "1102115340070255580", "15903404931206841"]
        .compactMap { ReferenceCatalog.byPin[$0] }
    private static let introHeights: [CGFloat] = [248, 260, 260, 238, 224, 212]
    private static let crowd: [(asset: ReferenceAsset, x: CGFloat, y: CGFloat, height: CGFloat)] =
        [("1102115340070255580", -22, 74, 300), ("607071224804150761", 98, 58, 316),
         ("1000573242233044334", 196, 60, 316), ("1092826665843190237", 298, 84, 300),
         ("55169164188410803", -12, 274, 340), ("15903404931206841", 218, 272, 340),
         ("765260161723314754", 131, 240, 372)]
        .compactMap { pin, x, y, height in ReferenceCatalog.byPin[pin].map { ($0, x, y, height) } }
    private static let cafeAssets = ["252764597833674037", "91760911153194531",
                                     "55169164188410803", "866450415834600416"]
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
            if let permission { permissionRationale(permission).transition(.opacity) }
            FlightLayer(flights: flights, landed: landed)
            if pigeonLeft, let spot = frames["pigeon"] { leavingPigeon(from: spot) }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: touchdown)
        .foregroundStyle(Color.poserInk)
        .background(Color.poserPage.ignoresSafeArea())
        .fullScreenCover(item: $launch, onDismiss: didCloseCamera) { next in
            if next.handsOver, let pose = next.pose {
                ZStack {
                    // Starts behind the photo, so the picture is already live when the photo drops away.
                    if cameraWarm || handedOver {
                        camera(next, waiting: !handedOver)
                            .opacity(cameraShown ? 1 : 0)
                            .allowsHitTesting(handedOver)
                            .accessibilityHidden(!handedOver)
                    }
                    if !handedOver {
                        HandoverView(pose: pose) {
                            cameraWarm = true
                        } onLeave: {
                            cameraWarm = true
                            cameraShown = true
                        } onReady: {
                            didHandOver = true
                            if next.fromIntro { finishIntro() }
                            handedOver = true
                        } onClose: {
                            withoutSlide { launch = nil }
                        }
                    }
                }
                .presentationBackground(.clear)
                .preferredColorScheme(.dark)
            } else if let source = next.source, !reduceMotion {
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
            .modifier(ZoomFrom(id: reduceMotion ? nil : link.id, namespace: cameraTransition))
        }
        .fullScreenCover(isPresented: $showingProfile) {
            ProfileSheet {
                showingProfile = false
                showPoses()
            }
        }
        .fullScreenCover(item: $peeledShot) { shot in
            PeelView(shot: shot)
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
            // A photo stuck downloading must not block the next import.
            importing?.cancel()
            importing = Task { await importPhotos(photos) }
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
        .task {
            // The first camera opened after a launch should not have to wait for the newest imports.
            try? await Task.sleep(for: .seconds(2))
            for item in inspiration.items.prefix(3) {
                guard !Task.isCancelled, let image = inspiration.poseImage(for: item) else { continue }
                _ = await PoseReadings.read(PoseChoice(id: item.id, image: image)).value
            }
            for item in inspiration.items {
                guard !Task.isCancelled, let image = inspiration.image(for: item) else { continue }
                _ = await StickerRenderer.sticker(from: image)
            }
        }
    }

    private var errorIsPresented: Binding<Bool> {
        Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    }

    private var tabs: some View {
        ZStack {
            poses
                .opacity(destination == .poses ? 1 : 0)
                // Only fades. While a page is scaled, its photos stop running under the tab bar.
                .animation(.easeOut(duration: destination == .poses ? 0.18 : 0.08), value: destination)
                .allowsHitTesting(destination == .poses)
                .accessibilityHidden(destination != .poses)
            if destination == .shots {
                ShotsView(transition: cameraTransition, onOpen: { openedShot = ShotLink(id: $0.id) }, onPeel: { shot in withoutSlide { peeledShot = shot } },
                          onProfile: { showingProfile = true }, onBrowse: showPoses)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18)),
                                            removal: .opacity.animation(.easeOut(duration: 0.08))))
            }
        }
        .allowsHitTesting(!opening)
        .sensoryFeedback(.selection, trigger: destination)
        .sensoryFeedback(.selection, trigger: placeID)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if destination != .poses || !searchFocused {
                VStack(spacing: 10) {
                    if let notice { noticeBar(notice).transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)) }
                    if destination != .poses || !searching { tabBar }
                }
                .animation(.poserRise, value: notice?.id)
            }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            tabButton("Poses", icon: "poses", selected: destination == .poses, action: showPoses)
            tabButton("Scan", icon: "scan", selected: false) {
                let denied = AVCaptureDevice.authorizationStatus(for: .video) == .denied
                let previous = denied ? resumeScan ?? retainedReference(retainedScan)?.image : nil
                begin(Launch(scanImage: previous))
            }
            tabButton("Shots", icon: "shots", selected: destination == .shots) {
                searchFocused = false
                if notice?.actionTitle == "Undo" { notice = nil }
                withAnimation(reduceMotion ? .poserFade : .poserRise) { destination = .shots }
            }
        }
        .frame(maxWidth: 324)
        .frame(maxWidth: .infinity)
        .padding(.bottom, -8)
        .background {
            LinearGradient(stops: [.init(color: Color.poserPage.opacity(0), location: 0), .init(color: Color.poserPage, location: 0.28)],
                           startPoint: .top, endPoint: .bottom)
                .padding(.top, -18)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    private func tabButton(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Icon(name: icon)
                    .scaleEffect(selected && !reduceMotion ? 1.1 : 1)
                    .animation(.poserSlap, value: selected)
                Text(title).font(.poser(11, selected ? .semibold : .medium))
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(selected ? Color.poserLink : Color.poserSecondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.poser)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func showPoses() {
        withAnimation(reduceMotion ? .poserFade : .poserRise) { destination = .poses }
    }

    private var poses: some View {
        VStack(spacing: 0) {
            if searching {
                searchScreen
                    .transition(.opacity)
            } else {
                posesHeader
                placeRail
                ZStack {
                    poseWall
                        .transition(.asymmetric(insertion: (reduceMotion ? .opacity : .offset(y: 28).combined(with: .opacity)),
                                                removal: .opacity.animation(.easeOut(duration: 0.1))))
                }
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
        HStack(spacing: 0) {
            Text("Poses")
                .font(.poser(34, .bold))
                .tracking(-0.7)
                .accessibilityAddTraits(.isHeader)
            if let art = Self.places.first(where: { $0.id == placeID })?.art {
                Image(art)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 58)
                    .rotationEffect(.degrees(-4))
                    .stickerShadow()
                    .id(art)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .scale(scale: 0.5, anchor: .bottom).combined(with: .opacity).animation(.poserSlap),
                                                                      removal: .opacity.animation(.easeOut(duration: 0.08))))
                    .padding(.leading, 20)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 4)
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { searching = true }
            } label: {
                circle("search")
            }
            .buttonStyle(.poser)
            .accessibilityLabel("Search poses")
            .padding(.trailing, 6)
            Button {
                // Left on if another screen covered the picker as it closed, which would make this tap do nothing.
                let stuck = choosingPhotos
                choosingPhotos = false
                Task {
                    if stuck { try? await Task.sleep(for: .milliseconds(50)) }
                    choosingPhotos = true
                }
            } label: {
                circle("plus")
            }
            .buttonStyle(.poser)
            .accessibilityLabel("Import photos")
            .photosPicker(isPresented: $choosingPhotos, selection: $pickedPhotos, maxSelectionCount: 10,
                          selectionBehavior: .ordered, matching: .images)
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 62)
        .padding(.top, 12)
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
                            withAnimation(reduceMotion ? .poserFade : .poserRise) { placeID = place.id }
                        } label: {
                            Text(place.title)
                                .font(.poser(17, selected ? .semibold : .medium))
                                .fixedSize()
                                .foregroundStyle(selected ? Color.poserLink : Color.poserSecondary)
                                .padding(.vertical, 4)
                                .overlay(alignment: .bottom) {
                                    if selected {
                                        Capsule().fill(Color.poserLink)
                                            .matchedGeometryEffect(id: "underline", in: cameraTransition)
                                            .frame(height: 2)
                                            .padding(.horizontal, 4.5)
                                    }
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.poser)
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
                + ReferenceCatalog.everything.filter { bookmarks.isLiked($0.assetName) }.map { PoseTile(entry: .reference($0)) }
        }
        let tags = Self.places.first(where: { $0.id == placeID }).flatMap { ReferenceCatalog.placeSettings[$0.title] } ?? ["cafe"]
        let featured = placeID == "cafe" ? Self.cafeAssets : []
        let featuredIDs = Set(featured.map(\.id))
        let here = ReferenceCatalog.items.filter { tags.contains($0.setting ?? "") && !featuredIDs.contains($0.id) }
        let rest = here.filter(\.isSharp) + here.filter { !$0.isSharp }
        return (featured + rest).map { PoseTile(entry: .reference($0)) }
    }

    private var poseWall: some View {
        ScrollView {
            if wallTiles.isEmpty {
                VStack(spacing: 9) {
                    Text("No saved poses yet").font(.poser(22, .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Press and hold a pose to save it,\nor add one of your photos.")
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
                wall(wallTiles, saved: isSaved)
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

    private func wall(_ tiles: [PoseTile], saved: Bool = false, top: CGFloat = 65) -> some View {
        let singleColumn = textSize.isAccessibilitySize
        let step = singleColumn ? 1 : 4
        let starts = Array(stride(from: 0, to: tiles.count, by: step))
        let heights: [CGFloat] = saved ? [226, 262, 230, 194] : [230, 190, 212, 250]
        let gap: CGFloat = saved ? 52 : 67
        return LazyVStack(spacing: gap) {
            ForEach(starts, id: \.self) { start in
                Group {
                    if singleColumn {
                        poseCard(tiles[start], height: 210)
                    } else {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(0..<2, id: \.self) { column in
                                VStack(spacing: gap) {
                                    ForEach([column, column + 2], id: \.self) { slot in
                                        if start + slot < tiles.count { poseCard(tiles[start + slot], height: heights[slot]) }
                                    }
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
                .id(tiles[start].id.uuidString)
                .onAppear { warm(tiles.dropFirst(start + step).prefix(4)) }
            }
        }
        .scrollTargetLayout()
        .padding(.horizontal, 20)
        .padding(.top, top)
        .padding(.bottom, 24)
    }

    private func warm(_ tiles: ArraySlice<PoseTile>) {
        let assets = tiles.compactMap { tile -> ReferenceAsset? in
            if case .reference(let asset) = tile.entry { asset } else { nil }
        }
        Task.detached(priority: .utility) {
            for asset in assets { _ = (asset.sticker, asset.feedImage) }
        }
    }

    private func tileImage(_ tile: PoseTile, full: Bool = false) -> UIImage? {
        switch tile.entry {
        case .reference(let asset): full ? asset.image ?? asset.preview : asset.preview ?? asset.image
        case .imported(let item): full ? inspiration.poseImage(for: item) : inspiration.image(for: item)
        }
    }

    private func asset(_ tile: PoseTile) -> ReferenceAsset? {
        if case .reference(let asset) = tile.entry { asset } else { nil }
    }

    private func poseCard(_ tile: PoseTile, height: CGFloat) -> some View {
        Color.clear
            .aspectRatio(168 / height, contentMode: .fit)
            .overlay {
                if let image = tileImage(tile) {
                    Button {
                        guard let full = tileImage(tile, full: true) else { return }
                        if isSaved { notice = nil }
                        addRecent(query)
                        searchFocused = false
                        begin(Launch(pose: PoseChoice(id: tile.id, image: full), source: tile.id))
                    } label: {
                        PopoutCard(image: image, asset: asset(tile))
                            .contentShape(.interaction, RoundedRectangle(cornerRadius: 20))
                    }
                    .buttonStyle(.poser)
                    .accessibilityLabel("Try \(tile.title)")
                    .contextMenu {
                        Button(isSaved(tile) ? "Remove from Saved" : "Save pose",
                               systemImage: isSaved(tile) ? "bookmark.slash" : "bookmark") { toggleSaved(tile) }
                    }
                    .background {
                        // The camera grows from and shrinks back into this copy, so it lands on the same picture.
                        // It also stays put under a held card, which iOS fades for a moment.
                        PopoutCard(image: image, asset: asset(tile))
                            .background(Color.poserTile)
                            .clipShape(RoundedRectangle(cornerRadius: 20))
                            .matchedTransitionSource(id: tile.id, in: cameraTransition) { $0.clipShape(RoundedRectangle(cornerRadius: 20)) }
                    }
                    .scrollTransition(.interactive) { [reduceMotion] card, phase in
                        card.scaleEffect(phase == .bottomTrailing && !reduceMotion ? 0.94 : 1)
                    }
                    .onScrollVisibilityChange(threshold: 0.25) { visible in
                        if visible { visibleCards.insert(tile.id) } else { visibleCards.remove(tile.id) }
                    }
                }
            }
    }

    private func isSaved(_ tile: PoseTile) -> Bool {
        guard case .reference(let asset) = tile.entry else { return true }
        return bookmarks.isLiked(asset.assetName)
    }

    private func toggleSaved(_ tile: PoseTile) {
        let motion: Animation = reduceMotion ? .poserFade : .poserRise
        switch tile.entry {
        case .reference(let asset):
            let removing = bookmarks.isLiked(asset.assetName)
            withAnimation(motion) { bookmarks.toggle(asset.assetName) }
            notice = removing
                ? Notice(title: "Removed from Saved", actionTitle: "Undo") { bookmarks.setSaved(asset.assetName, true) }
                : Notice(title: "Saved", actionTitle: "View") {
                    searching = false
                    query = ""
                    poseAnchor = nil
                    withAnimation(motion) { placeID = "saved" }
                }
        case .imported(let item):
            do {
                let undo = try inspiration.removeForUndo(item)
                notice = Notice(title: "Removed from Saved", actionTitle: "Undo", action: undo)
            } catch { self.error = error.localizedDescription }
        }
    }

    private var pendingBar: some View {
        let count = inspiration.pending.count
        return HStack(spacing: 10) {
            if let first = inspiration.pending.last, let image = inspiration.image(for: first) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                    .accessibilityHidden(true)
            }
            Text(count == 1 ? "1 photo needs a look" : "\(count) photos need a look")
                .font(.poser(16, .medium))
            Spacer(minLength: 4)
            Button("Review") {
                openNextReview()
            }
            .font(.poser(16, .semibold))
            .foregroundStyle(Color.poserLink)
            .frame(minWidth: 44, minHeight: 44)
            .disabled(importBusy)
        }
        .padding(.leading, 8)
        .padding(.trailing, 18)
        .frame(minHeight: 60)
        .background(Color.poserSheet, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.22), radius: 11, y: 6)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private func noticeBar(_ item: Notice) -> some View {
        HStack {
            Text(item.title).font(.poser(15, .medium))
            Spacer(minLength: 12)
            Button(item.actionTitle) {
                notice = nil
                do { try item.action() } catch { self.error = error.localizedDescription }
            }
            .font(.poser(15, .semibold))
            .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.leading, 22)
        .padding(.trailing, 14)
        .frame(minHeight: 52)
        .foregroundStyle(.white)
        .background(Color.poserToast, in: RoundedRectangle(cornerRadius: 26))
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
                    Icon(name: "search")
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
                        .buttonStyle(.poser)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.leading, 14)
                .padding(.trailing, query.isEmpty ? 14 : 0)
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
            .padding(.top, 20)
            .padding(.bottom, 10)

            ScrollView {
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    searchBrowse
                } else {
                    let results = ReferenceSearch.poses(matching: query)
                    if results.isEmpty {
                        VStack(spacing: 8) {
                            Text("No poses found").font(.poser(22, .semibold))
                                .accessibilityAddTraits(.isHeader)
                            Text("Try a place or a pose, like café or sitting.").font(.poser(17)).foregroundStyle(Color.poserSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(32)
                    } else {
                        wall(results.map { PoseTile(entry: .reference($0)) }, top: 48)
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
                        .font(.poser(15))
                        .foregroundStyle(Color.poserSecondary)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .accessibilityLabel("Clear recent searches")
                }
                VStack(spacing: 0) {
                    ForEach(recent, id: \.self) { entry in
                        Button { submitSearch(entry) } label: {
                            HStack(spacing: 12) {
                                Icon(name: "clock", size: 18).foregroundStyle(Color.poserSecondary)
                                Text(entry).font(.poser(17, .medium))
                                Spacer()
                            }
                            .frame(minHeight: 49)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.poser)
                        Color.poserLine.frame(height: 1)
                    }
                }
                .padding(.top, -12)
                .padding(.bottom, 16)
            }
            Text("Browse by pose").font(.poser(20, .semibold)).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 11, alignment: .top), count: textSize.isAccessibilitySize ? 2 : 3), spacing: 18) {
                ForEach(ReferenceSearch.poseCategories) { category in
                    Button { submitSearch(category.title) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Image("pose-" + category.title.lowercased().replacingOccurrences(of: " ", with: "-"))
                                .resizable().interpolation(.high).scaledToFit()
                                .background(Color.poserTile)
                                .clipShape(RoundedRectangle(cornerRadius: 18))
                                .accessibilityHidden(true)
                            Text(category.title)
                                .font(.poser(15, .medium))
                                .foregroundStyle(Color.poserInk)
                                .multilineTextAlignment(.leading)
                                .padding(.leading, 2)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.poser)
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
        Icon(name: symbol)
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
        Button(action: action) { actionLabel(title) }.buttonStyle(.poser)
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
        .buttonStyle(.poser)
    }

    private func heading(_ title: String, size: CGFloat = 34) -> some View {
        Text(title)
            .font(.poser(size, .bold))
            .tracking(-size * 0.02)
            .accessibilityAddTraits(.isHeader)
    }

    private var welcome: some View {
        GeometryReader { geometry in
            let top = geometry.safeAreaInsets.top
            let scale = min(geometry.size.width / 390, (geometry.size.height + top) / 752)
            ScrollView {
                VStack(spacing: 10) {
                    welcomeCollage(scale: scale)
                        .frame(maxWidth: .infinity)
                    heading("Copy a pose you like")
                        .rises(welcomeShown)
                    Text("Pick a pose, then hand your phone\nto a friend. Poser guides them.")
                        .font(.poser(17))
                        .lineSpacing(3)
                        .foregroundStyle(Color.poserSecondary)
                        .padding(.horizontal, 20)
                        .rises(welcomeShown)
                }
                .multilineTextAlignment(.center)
                .padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .ignoresSafeArea(edges: .top)
        }
        .safeAreaInset(edge: .bottom) {
            primary("Pick a pose") { leaveWelcome() }
                .rises(welcomeShown)
                .padding(.horizontal, 20)
                .padding(.bottom, 4)
                .background(Color.poserPage)
        }
        .task(id: scenePhase == .active) { if scenePhase == .active { await enterWelcome() } }
    }

    private func enterWelcome() async {
        guard !sawWelcome, !crowdShown, !reduceMotion else {
            crowdShown = true
            welcomeShown = true
            pigeonShown = true
            return
        }
        // The app is still growing out of its icon for the first moment, so wait until it can be seen.
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        crowdShown = true
        withAnimation(.poserRise.delay(0.35)) { welcomeShown = true }
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        pigeonLands = true
        pigeonShown = true
        try? await Task.sleep(for: .milliseconds(740))
        guard !Task.isCancelled else { return }
        touchdown += 1
        sawWelcome = true
    }

    private func leaveWelcome() {
        guard intro == .welcome else { return }
        sawWelcome = true
        guard !reduceMotion else {
            withAnimation(.poserFade) { intro = .pick }
            return
        }
        let screen = UIScreen.main.bounds
        let leaving = Self.crowd.compactMap { person -> Flight? in
            guard let sticker = person.asset.sticker, let from = frames["crowd-\(person.asset.assetName)"] else { return nil }
            let side: CGFloat = from.midX < screen.midX ? -1 : 1
            return Flight(id: person.asset.assetName, image: sticker.image, from: from,
                          to: from.offsetBy(dx: side * screen.width, dy: -60), fades: true)
        }
        landed = false
        flights = leaving
        pigeonLeft = pigeonShown
        intro = .pick
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            for index in flights.indices {
                guard let spot = frames["pick-\(flights[index].id)"] else { continue }
                flights[index].to = spot
                flights[index].fades = false
            }
            landed = true
            try? await Task.sleep(for: .milliseconds(180))
            pickShown = true
            try? await Task.sleep(for: .milliseconds(850))
            flights = []
            pigeonLeft = false
        }
    }

    private func leavingPigeon(from spot: CGRect) -> some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin
            PigeonView(.land, height: spot.height, repeats: false, leaves: true)
                .opacity(landed ? 0 : 1)
                .animation(.easeIn(duration: 0.2).delay(0.45), value: landed)
                .offset(x: spot.minX - origin.x - (landed ? 130 : 0), y: spot.minY - origin.y - (landed ? 380 : 0))
                .animation(.easeIn(duration: 0.7), value: landed)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func isFlying(_ asset: ReferenceAsset) -> Bool { flights.contains { $0.id == asset.assetName } }

    private func welcomeCollage(scale: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(Self.crowd.enumerated()), id: \.element.asset.id) { index, person in
                if let sticker = person.asset.sticker {
                    Image(uiImage: sticker.image).resizable().interpolation(.high).scaledToFit()
                        .stickerShadow()
                        .frame(height: person.height * scale)
                        .opacity(crowdShown ? 1 : 0)
                        .animation(sawWelcome || reduceMotion ? nil : .linear(duration: 0.001).delay(Double(index) * 0.06), value: crowdShown)
                        .scaleEffect(crowdShown ? 1 : 1.16)
                        .rotationEffect(.degrees(crowdShown ? 0 : index.isMultiple(of: 2) ? -4 : 4))
                        .animation(sawWelcome || reduceMotion ? nil : .poserSlap.delay(Double(index) * 0.06), value: crowdShown)
                        .tracked("crowd-\(person.asset.assetName)", in: frames)
                        .offset(x: person.x * scale, y: person.y * scale)
                }
            }
            if pigeonShown {
                Group {
                    if pigeonLands {
                        PigeonView(.land, .idle, height: 152 * scale)
                    } else {
                        PigeonView(.idle, height: 152 * scale)
                    }
                }
                .tracked("pigeon", in: frames)
                .offset(x: 120 * scale, y: 482 * scale)
            }
        }
        .frame(width: 390 * scale, height: 632 * scale, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private var pickIntro: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / 390, max(0.7, (geometry.size.height - 124) / 572))
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        heading("Pick one to try").rises(pickShown)
                        Spacer()
                        Button("Skip") { finishIntro() }
                            .font(.poser(17, .semibold))
                            .foregroundStyle(Color.poserLink)
                            .frame(minWidth: 44, minHeight: 44)
                            .rises(pickShown)
                    }
                    Text("Tap a pose. You can swap it later.")
                        .font(.poser(17)).foregroundStyle(Color.poserSecondary)
                        .rises(pickShown)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                              count: textSize.isAccessibilitySize ? 2 : 3), spacing: 10) {
                        ForEach(Array(Self.introAssets.enumerated()), id: \.element.id) { index, asset in
                            if let sticker = asset.sticker?.image {
                                let height = Self.introHeights[index % Self.introHeights.count] * scale
                                Button {
                                    touchdown += 1
                                    begin(Launch(pose: PoseChoice(id: asset.id, image: asset.image ?? sticker), fromIntro: true))
                                } label: {
                                    Color.clear.frame(height: 276 * scale)
                                        .overlay {
                                            Image(uiImage: sticker).resizable().interpolation(.high).stickerShadow()
                                                .frame(width: height * sticker.size.width / sticker.size.height, height: height)
                                                .scaleEffect(pickShown ? 1 : 1.16)
                                                .opacity(pickShown && !isFlying(asset) ? 1 : 0)
                                                .animation(isFlying(asset) || !pickShown || reduceMotion ? nil : .poserSlap.delay(0.25), value: pickShown)
                                                .tracked("pick-\(asset.assetName)", in: frames)
                                        }
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.poser)
                                .accessibilityLabel(asset.title)
                            }
                        }
                    }
                    .padding(.top, 16)
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if importBusy { ProgressView("Reading photo…").font(.poser(15)) }
                PhotosPicker(selection: $pickedPhotos, maxSelectionCount: 1, matching: .images) {
                    actionLabel("Use my own photo", quiet: true)
                }
                .buttonStyle(.poser)
                .disabled(importBusy)
                .rises(pickShown)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 4)
            .background(Color.poserPage)
        }
        .animation(reduceMotion ? nil : .poserRise, value: pickShown)
        .onAppear { if flights.isEmpty { pickShown = true } }
    }

    private func permissionRationale(_ next: Launch) -> some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 12) {
                    if let image = next.pose?.image {
                        StickerView(image: image, asset: next.pose.flatMap { ReferenceCatalog.asset(id: $0.id) })
                            .frame(height: min(geometry.size.height * 0.62, 440))
                            .frame(maxWidth: .infinity)
                            .rises(permissionShown)
                            .overlay(alignment: .bottomTrailing) {
                                if permissionShown {
                                    PigeonView(.land, .snap, .idle, height: 124).padding(.trailing, 6).offset(y: 6)
                                }
                            }
                    } else {
                        PigeonView(.snap, .idle, height: 190)
                            .frame(height: min(geometry.size.height * 0.52, 320))
                    }
                    heading("Next, the camera").rises(permissionShown)
                    Text(next.pose == nil
                         ? "Poser uses it to find poses for this place. Nothing you shoot is uploaded."
                         : "Poser uses it to show where to stand and what to move. Nothing you shoot is uploaded.")
                        .font(.poser(17))
                        .foregroundStyle(Color.poserSecondary)
                        .frame(maxWidth: 270)
                        .rises(permissionShown)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(20)
            }
        }
        .safeAreaInset(edge: .bottom) {
            primary("Continue") {
                Task {
                    _ = await AVCaptureDevice.requestAccess(for: .video)
                    proceed(next)
                    try? await Task.sleep(for: .milliseconds(600))
                    permission = nil
                    permissionShown = false
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 4)
            .background(Color.poserPage)
        }
        .background(Color.poserPage.ignoresSafeArea())
    }

    private func showPermission(_ next: Launch) {
        withAnimation(.poserFade) { permission = next }
        withAnimation(reduceMotion ? .poserFade : .poserRise.delay(0.12)) { permissionShown = true }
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
        guard launch == nil, permission == nil else { return }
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
            showPermission(next)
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
            var first = next
            first.handsOver = true
            presentCamera(first)
        } else {
            presentCamera(next)
        }
    }

    private static var cameraAllowed: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        #endif
    }

    private func presentCamera(_ requested: Launch) {
        var next = requested
        if let source = next.source, !visibleCards.contains(source) { next.source = nil }
        if next.fromIntro, !next.handsOver { finishIntro() }
        searchFocused = false
        shootCount = shoots.shots.count
        lastShot = nil
        guard next.handsOver else {
            guard next.scanImage == nil, Self.cameraAllowed else {
                launch = next
                return
            }
            guard !opening else { return }
            opening = true
            let camera = CameraModel()
            next.camera = camera
            Task {
                await camera.warm(next.pose)
                opening = false
                launch = next
            }
            return
        }
        handedOver = false
        cameraWarm = false
        cameraShown = false
        withoutSlide { launch = next }
    }

    private func camera(_ next: Launch, waiting: Bool = false) -> some View {
        ShootView(pose: next.pose, scanImage: next.scanImage, camera: next.camera, waiting: waiting, onBrowse: {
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
        importBusy = true
        defer { if !Task.isCancelled { importBusy = false } }
        let generation = inspiration.clearGeneration
        let quick = photos.count == 1
        let picked = ContinuousClock.now
        var imported: [UUID] = []
        var failed = 0
        for photo in photos.prefix(10) {
            do {
                let (data, image) = try await readPhoto(photo)
                guard !Task.isCancelled else { return }
                let inspection = try? await ImportInspection.inspect(image, includeOutlines: quick)
                guard !Task.isCancelled, generation == inspiration.clearGeneration else { return }
                let needsReview = quick || inspection?.people.count != 1 || inspection?.people.first?.topHalf == true
                let item = try inspiration.add(inspection?.photo ?? image, source: .photoLibrary,
                                               originalData: data, needsReview: needsReview)
                imported.append(item.id)
                if inspection?.people.count == 1 {
                    let photo = inspection?.photo ?? image
                    Task { _ = await StickerRenderer.sticker(from: photo) }
                    PoseReadings.read(PoseChoice(id: item.id, image: inspection?.photo ?? image))
                }
                if quick {
                    // Opening while the picker is still closing leaves the screen without its safe area, or not opening at all.
                    try? await Task.sleep(until: picked + .milliseconds(800), clock: .continuous)
                    while choosingPhotos, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
                    guard !Task.isCancelled else { return }
                    review = Review(item: item, inspect: inspection, photo: inspection?.photo ?? image, quick: true)
                    showingReview = true
                }
            } catch {
                if Task.isCancelled { return }
                failed += 1
            }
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
            Task { _ = await StickerRenderer.sticker(from: image) }
            PoseReadings.read(PoseChoice(id: saved.id, image: image))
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
                    Button(action: closeReview) { circle("close") }
                        .buttonStyle(.poser)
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

        @State private var selected: Int?

        private var people: [ImportInspection.Person] { review.inspect?.people ?? [] }
        private var person: ImportInspection.Person? {
            people.count == 1 ? people.first : people.first { $0.id == selected }
        }

        var body: some View {
            GeometryReader { geometry in
                // Opened right after the photo picker, this screen can be told it has no safe area.
                let top = max(geometry.safeAreaInsets.top, UIWindow.topInset)
                ScrollView {
                    VStack(spacing: 22) {
                        photo
                            .frame(height: max(185, geometry.size.height + geometry.safeAreaInsets.top
                                + geometry.safeAreaInsets.bottom - (detail == nil && review.quick ? 204 : 264)))
                        VStack(spacing: 6) {
                            Text(title)
                                .font(.poser(22, .semibold))
                                .accessibilityAddTraits(.isHeader)
                            if let detail {
                                Text(detail)
                                    .font(.poser(17))
                                    .foregroundStyle(Color.poserSecondary)
                            }
                        }
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                        VStack(spacing: 10) {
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
                .ignoresSafeArea(edges: .top)
                .overlay(alignment: .topLeading) {
                    Button(action: onClose) {
                        Icon(name: "close")
                            .foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .background(.black.opacity(0.5), in: Circle())
                    }
                    .buttonStyle(.poser)
                    .accessibilityLabel("Close photo review")
                    .padding(.leading, 16)
                    .padding(.top, top + 9)
                }
            }
        }

        private var title: String {
            if review.inspect == nil { return "Couldn’t check this photo" }
            if people.isEmpty { return "Couldn’t find a person" }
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
                let across = geometry.size.width / max(1, size.width), down = geometry.size.height / max(1, size.height)
                let scale = people.count > 1 ? min(across, down) : max(across, down)
                let width = size.width * scale
                let height = size.height * scale
                let focus = people.first?.box ?? CGRect(x: 0.5, y: 0.6, width: 0, height: 0)
                let x = people.count > 1 ? 0 : min(max(0, width - geometry.size.width) / 2, max(-max(0, width - geometry.size.width) / 2, width * (0.5 - focus.midX)))
                let y = people.count > 1 ? 0 : min(max(0, height - geometry.size.height) / 2, max(-max(0, height - geometry.size.height) / 2, height * (0.5 - focus.midY)))
                ZStack {
                    Color.poserTile
                    ZStack {
                        Image(uiImage: review.photo)
                            .resizable().frame(width: width, height: height)
                            .accessibilityLabel("Imported photo")
                        if review.inspect?.outlines.isEmpty == false { Color.black.opacity(0.42) }
                        ForEach(people) { person in
                            if let outline = review.inspect?.outlines[person.id] {
                                Image(uiImage: outline).resizable()
                                    .frame(width: width, height: height)
                                    .accessibilityHidden(true)
                            }
                        }
                        if people.count > 1 {
                            ForEach(people) { person in
                                let targetWidth = max(44, person.box.width * width)
                                let targetHeight = max(44, person.box.height * height)
                                Button { selected = person.id } label: {
                                    ZStack(alignment: .bottomTrailing) {
                                        if review.inspect?.outlines[person.id] == nil {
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
                                .buttonStyle(.poser)
                                .accessibilityLabel("Person \(person.id + 1)")
                                .accessibilityAddTraits(selected == person.id ? [.isSelected] : [])
                                .position(x: person.box.midX * width, y: person.box.midY * height)
                            }
                        }
                    }
                    .frame(width: width, height: height)
                    .offset(x: x, y: y)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 32, bottomTrailingRadius: 32))
        }

        private func replacementButton(primary: Bool) -> some View {
            PhotosPicker(selection: $replacement, maxSelectionCount: 1, matching: .images) {
                ReviewButtonStyle.Label(title: "Choose another photo", primary: primary)
            }
            .buttonStyle(.poser)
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

private struct ZoomFrom: ViewModifier {
    let id: UUID?
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if let id { content.navigationTransition(.zoom(sourceID: id, in: namespace)) } else { content }
    }
}

private extension UIWindow {
    static var topInset: CGFloat {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.safeAreaInsets.top }.max() ?? 0
    }
}
