import AVFoundation
import PhotosUI
import LinkPresentation
import SwiftUI
import UniformTypeIdentifiers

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

enum PoseWall {
    /// Which tiles share a row: up to four in two columns, or a wide one alone. Tiles left without a neighbor go after the wide one.
    static func rows(_ wide: [Bool]) -> [[Int]] {
        var rows: [[Int]] = [], waiting: [Int] = []
        for index in wide.indices {
            if wide[index] {
                let paired = waiting.count / 2 * 2
                if paired > 0 { rows.append(Array(waiting.prefix(paired))) }
                waiting.removeFirst(paired)
                rows.append([index])
            } else {
                waiting.append(index)
                if waiting.count == 4 {
                    rows.append(waiting)
                    waiting = []
                }
            }
        }
        return waiting.isEmpty ? rows : rows + [waiting]
    }

    /// One from each list in turn, until they have all run out.
    static func deal<T>(_ lists: [[T]]) -> [T] {
        (0..<(lists.map(\.count).max() ?? 0)).flatMap { index in lists.compactMap { index < $0.count ? $0[index] : nil } }
    }
}

struct HomeView: View {
    private enum Destination: String {
        case poses, shots
    }

    private enum Intro: String {
        case welcome, login, places, poses, account, complete
    }

    private struct Launch: Identifiable {
        let id = UUID()
        var pose: PoseChoice?
        var scanImage: UIImage?
        var board: BoardShoot?
        var source: UUID?
        var handsOver = false
        var camera: CameraModel?
    }

    private struct PoseTile: Identifiable {
        enum Entry {
            case reference(ReferenceAsset)
            case imported(InspirationItem)
            case shared(SharedPose)
        }

        let entry: Entry

        var id: UUID {
            switch entry {
            case .reference(let asset): asset.id
            case .imported(let item): item.id
            case .shared(let pose): pose.id
            }
        }

        var isDuo: Bool {
            switch entry {
            case .reference(let asset): asset.isDuo
            case .imported(let item): item.isDuo
            case .shared(let pose): pose.duo != nil
            }
        }

        var isWide: Bool {
            switch entry {
            case .reference(let asset): ReferenceCatalog.wide.contains(asset.assetName)
            case .imported(let item): item.isWide == true
            case .shared(let pose): pose.duo == .wide
            }
        }

        var title: String {
            switch entry {
            case .reference(let asset): asset.title
            case .imported(let item): item.title
            case .shared(let pose): pose.title
            }
        }

        /// What it is bookmarked under. Photos someone imported are always in Saved.
        var savedName: String? {
            switch entry {
            case .reference(let asset): asset.assetName
            case .imported: nil
            case .shared(let pose): pose.id.uuidString
            }
        }

        var boardName: String { savedName ?? id.uuidString }
    }

    private enum BoardSheet: Identifiable {
        case add([PoseTile])
        /// A new board, with the poses to start it with.
        case new([PoseTile])
        case edit(PoseBoard)

        var id: String {
            switch self {
            case .add: "add"
            case .new: "new"
            case .edit: "edit"
            }
        }
    }

    private struct Review: Identifiable {
        enum Stage: Equatable {
            case loading, reading, read
            /// With the link it came from, if it can be tried again.
            case failed(URL?)
        }

        var id = UUID()
        /// Nil until the photo has been read, and for a library photo.
        var item: InspirationItem?
        /// The library's own entry for each person, in the same order. A library photo only asks who to copy.
        var library: [ReferenceAsset] = []
        var inspect: ImportInspection?
        var photo: UIImage?
        let quick: Bool
        /// Someone is in the photo, but reading their body gave nothing to copy.
        var noModel = false
        var stage = Stage.read
    }

    /// Several photos on their way into Saved.
    private struct ImportProgress {
        let total: Int
        var done = 0
        /// Already in Saved, but not looked at yet.
        var waiting: [UUID] = []
    }

    private struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let actionTitle: String
        var sticker: PoseTile?
        /// Whether it waits to be swiped away, because what it undoes can't be done again.
        var stays = false
        let action: () throws -> Void

        /// Only about the page it showed up on.
        var isLink: Bool { actionTitle != "Undo" }
    }

    private struct ShotLink: Identifiable {
        let id: UUID
    }

    @StateObject private var shoots = Belongings.shared.shoots
    @StateObject private var inspiration = Belongings.shared.inspiration
    @StateObject private var profile = Belongings.shared.profile
    @StateObject private var bookmarks = Belongings.shared.bookmarks
    @StateObject private var accounts = Belongings.shared.accounts
    @StateObject private var sharing = Belongings.shared.sharing
    @StateObject private var friends = Belongings.shared.friends

    @AppStorage("poser.onboarding") private var intro: Intro = .welcome
    @AppStorage("poser.sawWelcome") private var sawWelcome = false
    /// When the camera was last open with a pose, in seconds since 1970.
    @AppStorage("poser.lastShoot") private var lastShoot = 0.0
    @AppStorage("poser.places") private var pickedPlaces = ""
    @AppStorage(SoloDuoSwitch.key) private var choseDuo = false
    @AppStorage("poser.metPink") private var metPink = false
    @AppStorage("poser.suggested") private var suggested = ""
    @AppStorage("poser.recentSearches") private var recentData = Data()
    @SceneStorage("poser.tab") private var destination: Destination = .poses
    /// Empty until they switch places, so a new launch opens on the first place they picked.
    @SceneStorage("poser.place") private var openPlace = ""
    @SceneStorage("poser.board") private var keptBoard = ""
    @State private var openedBoard: String?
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
    @Namespace private var searchMorph
    @FocusState private var searchFocused: Bool
    @State private var pinkLands = false
    @State private var visibleCards: Set<UUID> = []
    @State private var launch: Launch?
    @State private var permission: Launch?
    @State private var resumeScan: UIImage?
    @State private var shootCount = 0
    @State private var lastShot: UUID?
    @State private var openedShot: ShotLink?
    @State private var peeledShot: CompletedShot?
    @State private var showingProfile = false
    @State private var reported: SharedPose?
    @State private var sharer: Sharer?
    @State private var showingShared = false
    @State private var showingFriends = false
    @State private var notice: Notice?
    @State private var deletionNotice: UUID?
    @State private var error: String?
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var replacementPhotos: [PhotosPickerItem] = []
    /// Sent from another app's share menu, waiting for the screen to be free.
    @State private var sharedPhotos: [URL] = []
    @State private var cameraInterruptions = 0
    @State private var importBusy = false
    @State private var hold = CardHold()
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var boardSheet: BoardSheet?
    /// A copy of the board that poses are being picked for. Nothing is kept until "Done".
    @State private var draft: PoseBoard?
    @State private var draftStart: [String] = []
    /// Empty for the suggestions.
    @State private var draftPlace = ""
    @State private var confirmLeave = false
    /// Where the pose just picked was, seen from its place on the pile.
    @State private var pickStart = CGSize.zero
    /// The shots there were before the camera opened. New ones wait for it to close, so the card can be seen turning into the photo.
    @State private var settled: Set<UUID>?
    @Namespace private var boardCards
    @State private var shownCover: UUID?
    @State private var choosingPhotos = false
    @State private var importing: Task<Void, Never>?
    @State private var progress: ImportProgress?
    @State private var showingReview = false
    @State private var review: Review?
    /// Stays on the page while it slides away.
    @State private var closedReview: Review?
    /// The page the hand over rises on top of, so Saved doesn't show for a moment in between.
    @State private var backdrop: UIImage?
    @State private var afterReview: Launch?
    @State private var demoConfigured = false
    @State private var frames = ScreenFrames()
    @State private var flights: [Flight] = []
    @State private var landed = false
    @State private var crowdShown = false
    @State private var welcomeShown = false
    @State private var welcomeText: CGFloat = 120
    @State private var perch = Perch()
    @State private var stepShown = false
    @State private var pickedPoses: [String] = []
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
        ("grass", "Nature", "flower"),
        ("water", "Water", "boat")
    ]
    // Everyone here has a cutout sharp enough to fill the space it gets.
    private static let introAssets = ["e8a6fd9d-aca0-4f99-8126-69688a3ba681", "eda677e5-2d68-4c64-adaf-800c7c83556f",
                                      "5968a713-22bd-4d3b-8b40-08ba5b5be128", "369adbba-eea2-4f2e-947d-02dbe8fe6651",
                                      "50d5b10a-df5e-4fb6-bd88-88b615f962e8", "cd496714-2d25-41fe-904d-ec74190dd42b"]
        .compactMap { ReferenceCatalog.byPin[$0] }
    private static let crowd: [(asset: ReferenceAsset, x: CGFloat, y: CGFloat, height: CGFloat)] =
        [("17bd2783-3bf5-4411-a195-b7d04f64fc83", -39, 70, 290),
         ("5968a713-22bd-4d3b-8b40-08ba5b5be128", 84, 52, 325),
         ("cd496714-2d25-41fe-904d-ec74190dd42b", 179, 60, 300),
         ("369adbba-eea2-4f2e-947d-02dbe8fe6651", 273, 62, 325),
         ("e8a6fd9d-aca0-4f99-8126-69688a3ba681", -16, 276, 328),
         ("50d5b10a-df5e-4fb6-bd88-88b615f962e8", 222, 280, 330),
         ("eda677e5-2d68-4c64-adaf-800c7c83556f", 129, 240, 372)]
        .compactMap { pin, x, y, height in ReferenceCatalog.byPin[pin].map { ($0, x, y, height) } }
    /// The first person stands in for the place on the places question, so they need a clean full-body cutout.
    private static let introPoses: [String: [ReferenceAsset]] = [
        "cafe": ["5a1cbfac-9393-418a-9121-2e5c3d443d12", "85cc29a6-19bc-45fd-88d8-75be4fd3e9aa",
                 "17f593c6-c7dc-4474-9e66-45c165ceaa31", "04405309-6a85-4b0b-b40c-20a222579b1b",
                 "6a28fded-2af3-445c-9750-b4460386b917", "f913f0dc-e7a0-4906-97b7-1cebe3288fd6",
                 "b8dfe2da-16f7-4eaa-95d1-80bd81a8c8aa", "17bd2783-3bf5-4411-a195-b7d04f64fc83",
                 "1124de9e-4757-4548-8a8a-038798b9333d"],
        "street": ["00103f7f-f206-4de0-8cf1-0a827135c69f", "e320ca81-ac8d-4189-8532-f8f59b51b8cf",
                   "50d5b10a-df5e-4fb6-bd88-88b615f962e8", "eda677e5-2d68-4c64-adaf-800c7c83556f",
                   "21e6ae69-41f4-4554-8797-b5e3ad30c924", "c5151aba-ee15-4297-af8b-85146af1f9fb",
                   "4cf36109-cbca-422e-b03f-cc74e92fec10", "514627d0-54da-4c9b-9ef5-02d47069a0e4",
                   "3666"],
        "grass": ["801f1360-4a22-4004-b4aa-8edebcf911c2", "49637c4c-98d2-4011-b62e-e83e9cb152e7",
                  "419d1008-044c-4371-9305-293dd2e84ac5", "3961",
                  "9bfc5e1c-5c6f-4fc2-b50f-3b19e831c89a", "18c63b29-7e40-46fd-b195-7389c2987475",
                  "87ee36bb-4a42-4257-bac7-e7b5ec6d637c", "c7aad297-83bf-447a-bab4-4face9decdc8",
                  "4d1f0217-7bf8-40b0-b0dc-867fbe304c54"],
        "water": ["4f7f2d96-0af1-41a4-bfe1-b07677438147", "1417",
                  "2c5dd5fe-9171-4dea-9217-6c187892611f", "7c5dcccd-2331-4955-93ca-b27f8bd9cee7",
                  "9df22815-045f-444f-9e4c-0f671420ac40", "0ea44fc8-e240-48df-8996-ffb460d25eb4",
                  "d3076974-b478-47fe-a26d-52baca34757c", "e237e3ee-85bb-43fe-8b44-afb8340f9aef",
                  "1b199477-cd65-4bc9-9576-37578bd1337e"]
    ].mapValues { $0.compactMap { ReferenceCatalog.byPin[$0] } }
    private static let cafeAssets = ["85cc29a6-19bc-45fd-88d8-75be4fd3e9aa", "5a1cbfac-9393-418a-9121-2e5c3d443d12",
                                     "6a28fded-2af3-445c-9750-b4460386b917", "17bd2783-3bf5-4411-a195-b7d04f64fc83"]
        .compactMap { ReferenceCatalog.byPin[$0] }

    /// Whoever is holding the phone changes from one shoot to the next, so the hand over comes back after an hour away from the camera.
    static func startsNewShoot(after last: Double, now: Date = .now) -> Bool {
        !(0..<3600).contains(now.timeIntervalSince1970 - last)
    }

    /// The shared pose a notice was about.
    @State private var newsAbout: UUID?

    private var isOnboarding: Bool { intro != .complete && !Self.bypassIntro }
    private var placeID: String {
        get {
            let id = openPlace == "stairs" ? "street" : openPlace
            return id.isEmpty || id == "all" && !isDuo ? favoritePlaces.first ?? "cafe" : id
        }
        nonmutating set { openPlace = newValue }
    }
    /// The board open in Saved, or empty for everything. The scene keeps it, but changes a moment late and without animation.
    private var openBoard: String {
        get { openedBoard ?? keptBoard }
        nonmutating set {
            openedBoard = newValue
            keptBoard = newValue
        }
    }
    private var isSaved: Bool { placeID == "saved" }
    private var board: PoseBoard? { isSaved ? bookmarks.boards.first { $0.id.uuidString == openBoard } : nil }
    /// A board and its picker take the whole page, without the tabs.
    private var fillsPage: Bool { destination == .poses && (draft != nil || !searching && board != nil) }
    private var offersDuo: Bool { SoloDuoSwitch.isOffered(with: inspiration.items) }
    private var isDuo: Bool { offersDuo && choseDuo }
    private var recent: [String] { (try? JSONDecoder().decode([String].self, from: recentData)) ?? [] }
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 14, alignment: .top), count: textSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        ZStack {
            Group {
                if isOnboarding {
                    switch intro {
                    case .places: placesIntro
                    case .poses: posesIntro
                    case .login where accounts.offered: loginIntro
                    case .account where accounts.offered: accountIntro
                    default: welcome
                    }
                } else {
                    tabs
                }
            }
            .accessibilityHidden(permission != nil)
            .allowsHitTesting(permission == nil)
            if let permission { permissionRationale(permission).transition(.opacity) }
            FlightLayer(flights: flights, landed: landed)
            RoamingPigeon(perch: perch)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: touchdown)
        .foregroundStyle(Color.poserInk)
        .background(Color.poserPage.ignoresSafeArea())
        .overlay {
            if let backdrop {
                Image(uiImage: backdrop).resizable().ignoresSafeArea().accessibilityHidden(true)
            }
        }
        .fullScreenCover(item: $launch, onDismiss: didCloseCamera) { next in
            if next.handsOver, let pose = next.pose, let model = next.camera {
                ZStack {
                    // Starts behind the photo, so the picture is already live when the photo drops away.
                    if cameraWarm || handedOver {
                        camera(next, waiting: !handedOver)
                            .opacity(cameraShown ? 1 : 0)
                            .allowsHitTesting(handedOver)
                            .accessibilityHidden(!handedOver)
                    }
                    if !handedOver {
                        HandoverView(pose: pose, camera: model) {
                            backdrop = nil
                            cameraWarm = true
                        } onLeave: {
                            backdrop = nil
                            cameraWarm = true
                            cameraShown = true
                        } onReady: {
                            lastShoot = Date.now.timeIntervalSince1970
                            handedOver = true
                        } onClose: {
                            withoutSlide { launch = nil }
                            withAnimation(.poserFade) { backdrop = nil }
                        }
                    }
                }
                .presentationBackground(.clear)
                .preferredColorScheme(.dark)
            } else if let source = next.source, !reduceMotion {
                camera(next)
                    // The zoom adds its own pinch and swipe to close, which take over zooming and brightness.
                    .interactiveDismissDisabled()
                    .navigationTransition(.zoom(sourceID: source, in: cameraTransition))
            } else {
                camera(next)
            }
        }
        .fullScreenCover(item: $openedShot, onDismiss: { shownCover = nil; openQueuedLaunch() }) { link in
            ShotReviewView(shotID: link.id, onShoot: { pose in
                openedShot = nil
                afterReview = Launch(pose: pose)
            }, onShow: { shownCover = $0 }, onClose: { openedShot = nil })
            .modifier(ZoomFrom(id: reduceMotion ? nil : shownCover ?? link.id, namespace: cameraTransition))
        }
        .fullScreenCover(isPresented: $showingProfile, onDismiss: openQueuedLaunch) {
            ProfileSheet {
                showingProfile = false
                showPoses()
            } onShoot: { pose in
                afterReview = Launch(pose: pose)
                showingProfile = false
            } onSignOut: {
                restartIntro()
                showingProfile = false
            }
        }
        .fullScreenCover(item: $peeledShot) { shot in
            PeelView(shot: shot)
        }
        .fullScreenCover(isPresented: $showingReview, onDismiss: {
            closedReview = nil
            openQueuedLaunch()
        }) {
            reviewScreen
                .alert("Couldn’t finish", isPresented: errorIsPresented) { Button("OK") { error = nil } } message: {
                    Text(error ?? "")
                }
        }
        .sheet(item: $reported) { ReportSheet(sharer: $0.sharer, pose: $0.id) }
        .fullScreenCover(item: $sharer, onDismiss: openQueuedLaunch) { person in
            SharerPage(sharer: person) { pose in
                afterReview = Launch(pose: pose)
                sharer = nil
            }
        }
        .fullScreenCover(isPresented: $showingShared, onDismiss: { newsAbout = nil }) { SharedPoses(symbol: "close", opened: newsAbout) { showingShared = false } }
        .fullScreenCover(isPresented: $showingFriends) { FriendsPage(symbol: "close") { showingFriends = false } }
        .onChange(of: friends.news) { _, news in
            guard let news, sharing.on else { return }
            friends.news = nil
            notice = Notice(title: news, actionTitle: "View") { showingFriends = true }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard phase == .active else { return }
            sharing.arrive()
            findShared()
        }
        .onChange(of: sharing.decided) { _, pose in
            guard let pose else { return }
            sharing.decided = nil
            notice = Notice(title: pose.status.news, actionTitle: "View") {
                newsAbout = pose.id
                showingShared = true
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
            let picked = ContinuousClock.now
            let reads = photos.map { photo in { try await readPhoto(photo) } }
            importing = Task {
                guard reads.count == 1 else { return await importPhotos(reads) }
                // Opening while the picker is still closing leaves the screen without its safe area, or not opening at all.
                await openPhoto(at: picked + .milliseconds(800), reads[0])
            }
        }
        .onOpenURL { url in if url.scheme == SharedPhotos.link.scheme { findShared() } }
        .onChange(of: canImportShared) { _, can in if can { importShared() } }
        .onChange(of: replacementPhotos) { _, photos in
            guard let photo = photos.first, let review else { return }
            replacementPhotos = []
            importing = Task { await openPhoto(replacing: review) { try await readPhoto(photo) } }
        }
        .environmentObject(shoots)
        .environmentObject(inspiration)
        .environmentObject(profile)
        .environmentObject(bookmarks)
        .environmentObject(accounts)
        .environmentObject(sharing)
        .environmentObject(friends)
        .task(configureDemo)
        .task {
            // The first camera opened after a launch should not have to wait for the newest imports.
            try? await Task.sleep(for: .seconds(2))
            for item in inspiration.items.prefix(3) {
                guard !Task.isCancelled, let image = inspiration.poseImage(for: item) else { continue }
                _ = await PoseReadings.read(PoseChoice(id: item.id, image: image, pair: item.pair)).value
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
                          onDelete: deleteTakes, onProfile: { showingProfile = true }, onBrowse: showPoses)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18)),
                                            removal: .opacity.animation(.easeOut(duration: 0.08))))
            }
        }
        .allowsHitTesting(!opening)
        .closesHold($hold)
        .onAppear(perform: WindowTouches.watch)
        // Takes can be deleted on these pages too, and then this "Undo" would bring back the wrong ones.
        .onChange(of: openedShot != nil || launch != nil || showingProfile) { _, covered in
            if covered, let notice, notice.id == deletionNotice { self.notice = nil }
        }
        .onChange(of: notice?.id) { old, _ in
            if let old, old == deletionNotice { shoots.finishDeletion() }
        }
        .sensoryFeedback(.selection, trigger: destination)
        .sensoryFeedback(.selection, trigger: placeID)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if destination != .poses || !searchFocused {
                VStack(spacing: 10) {
                    if let progress, !fillsPage {
                        progressBar(progress).transition(.bar(reduceMotion))
                    } else if let notice, !fillsPage {
                        noticeBar(notice).transition(.bar(reduceMotion))
                    }
                    if destination != .poses || !searching && !fillsPage { tabBar }
                }
                .animation(reduceMotion ? .poserFade : .poserRise, value: notice?.id)
                .animation(reduceMotion ? .poserFade : .poserRise, value: progress == nil)
            }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            tabButton("Poses", icon: "pose", selected: destination == .poses, action: showPoses)
            tabButton("Scan", icon: "scan", selected: false) {
                let denied = AVCaptureDevice.authorizationStatus(for: .video) == .denied
                let previous = denied ? resumeScan ?? retainedReference(retainedScan)?.image : nil
                begin(Launch(scanImage: previous))
            }
            tabButton("Shots", icon: "shots", selected: destination == .shots) {
                searchFocused = false
                dropLink()
                withAnimation(reduceMotion ? .poserFade : .poserRise) { destination = .shots }
            }
        }
        .frame(maxWidth: 324)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .padding(.bottom, -8)
        .background {
            Color.poserPage
                .overlay(alignment: .top) { Color.poserLine.frame(height: 1) }
                .ignoresSafeArea(edges: .bottom)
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
        ZStack {
            if let draft {
                picker(draft).transition(pageRise)
            } else if !searching, let board {
                boardPage(board).transition(pageRise)
            } else {
                browser.transition(pageRise)
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
        .sensoryFeedback(.selection, trigger: draft?.poses)
        .onChange(of: placeID) { select(false) }
        .onChange(of: destination) { select(false) }
        .sheet(item: $boardSheet, content: boardSheet)
    }

    private var browser: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if searching {
                    searchField.transition(headerSwap)
                } else {
                    posesHeader.transition(headerSwap)
                }
            }
            if !searching { placeRail.transition(.opacity.animation(.easeOut(duration: 0.1))) }
            ZStack {
                if searching {
                    searchContent.transition(pageRise)
                } else {
                    poseWall.transition(pageRise)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting {
                if !selection.isEmpty {
                    selectionActions
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                    .transition(.bar(reduceMotion))
                }
            } else if isSaved, !searching, notice == nil, progress == nil, !inspiration.pending.isEmpty {
                pendingBar
            } else if !searching, let pose = retainedReference(retainedPose) {
                TextAction("Try the pose you picked", wide: true) { begin(Launch(pose: pose)) }
                    .background(Color.poserPage)
            }
        }
    }

    @ViewBuilder private var selectionActions: some View {
        let picked = wallTiles.filter { selection.contains($0.id) }
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            FilledAction("Add to board", quiet: true) { chooseBoard(for: picked) }
            FilledAction(picked.count == 1 ? "Remove 1 pose" : "Remove \(picked.count) poses", fill: .poserDeleteFill) { remove(picked) }
        }
    }

    // MARK: Boards

    private func tile(named name: String) -> PoseTile? {
        if let asset = ReferenceCatalog.byName[name] { return PoseTile(entry: .reference(asset)) }
        guard let id = UUID(uuidString: name) else { return nil }
        if let item = inspiration.items.first(where: { $0.id == id }) { return PoseTile(entry: .imported(item)) }
        return sharing.pose(id).map { PoseTile(entry: .shared($0)) }
    }

    private func tiles(on board: PoseBoard) -> [PoseTile] { board.poses.compactMap(tile(named:)).filter(isSaved) }

    private func faces(_ tiles: [PoseTile]) -> [BoardCover.Face] {
        tiles.prefix(3).compactMap { tile in tileImage(tile).map { BoardCover.Face(id: tile.id, image: $0, asset: asset(tile)) } }
    }

    private func takes(of tile: PoseTile, on board: PoseBoard) -> ShotPose? {
        guard let pose = shoots.takes(of: tile.id, on: board.id), let settled else { return shoots.takes(of: tile.id, on: board.id) }
        let takes = pose.takes.filter { settled.contains($0.id) }
        return takes.isEmpty ? nil : ShotPose(id: pose.id, takes: takes)
    }

    /// What ties a card to its next place on the board. With Reduce Motion nothing does, so it fades there instead of travelling.
    private func spot(_ tile: PoseTile, at index: Int = 0, shot: Bool = false) -> String {
        reduceMotion ? "\(tile.id)-\(index)-\(shot)" : "\(tile.id)"
    }

    private func shotCount(_ tiles: [PoseTile], on board: PoseBoard) -> Int {
        tiles.count { takes(of: $0, on: board) != nil }
    }

    private func shoot(from board: PoseBoard) -> BoardShoot {
        let tiles = tiles(on: board), left = tiles.filter { shoots.takes(of: $0.id, on: board.id) == nil }
        return BoardShoot(id: board.id, name: board.name, poses: tiles.map(\.id),
                          isDuo: left.isEmpty || left.contains { $0.isDuo == isDuo } ? nil : !isDuo)
    }

    private func cover(_ board: PoseBoard, picked: Bool = false, greets: Bool = false) -> BoardCover {
        let tiles = tiles(on: board)
        return BoardCover(name: board.name, summary: BoardShoot.summary(poses: tiles.count, shot: shotCount(tiles, on: board)),
                          faces: faces(tiles), picked: picked, greets: greets)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.poser(20, .semibold)).accessibilityAddTraits(.isHeader)
    }

    private func shelfHeading(_ title: String, @ViewBuilder action: () -> some View) -> some View {
        HStack {
            heading(title)
            Spacer()
            action()
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 20)
    }

    private var boardShelf: some View {
        VStack(alignment: .leading, spacing: 0) {
            shelfHeading("Boards") {
                if !bookmarks.boards.isEmpty {
                    TextAction("New board") { boardSheet = .new([]) }
                }
            }
            .padding(.top, 8)
            if bookmarks.boards.isEmpty {
                Button { boardSheet = .new([]) } label: { FirstBoardRow() }
                    .buttonStyle(.poser)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .transition(.opacity)
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(bookmarks.boards) { board in
                            Button { show(board: board) } label: { cover(board) }
                                .buttonStyle(.poser)
                                // As wide as the photos below, so the edges line up.
                                .containerRelativeFrame(.horizontal) { width, _ in (width - 54) / 2 }
                                .contextMenu { boardMenu(board) }
                                .transition(.pop(reduceMotion))
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .padding(.top, 8)
            }
            if !wallTiles.isEmpty {
                shelfHeading("All saved") { TextAction("Select") { select(true) }.opacity(selecting ? 0 : 1) }
                    .padding(.top, 16)
            }
        }
        .opacity(selecting ? 0.4 : 1)
        .disabled(selecting)
    }

    @ViewBuilder private func boardMenu(_ board: PoseBoard) -> some View {
        Button("Add poses", image: .iconPlus) { fill(board) }
        Button("Edit board", image: .iconSettings) { boardSheet = .edit(board) }
        Button("Delete board", image: .iconTrash, role: .destructive) { delete(board) }.tint(.poserDelete)
    }

    private func boardPage(_ board: PoseBoard) -> some View {
        let tiles = tiles(on: board)
        let left = tiles.filter { takes(of: $0, on: board) == nil }
        let done = tiles.compactMap { tile in takes(of: tile, on: board).map { (tile: tile, takes: $0) } }
        return VStack(spacing: 0) {
            HStack {
                Button { show(board: nil) } label: { circle("back") }
                    .buttonStyle(.poser)
                    .accessibilityLabel("Back to Saved")
                Spacer()
                Menu { boardMenu(board) } label: { circle("more") }
                    .buttonStyle(.poser)
                    .accessibilityLabel("Board options")
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(board.name).font(.poser(34, .bold)).tracking(-0.7).accessibilityAddTraits(.isHeader)
                        if !tiles.isEmpty {
                            Text(BoardShoot.summary(poses: tiles.count, shot: done.count)).font(.poser(17)).foregroundStyle(Color.poserSecondary)
                                .contentTransition(reduceMotion ? .opacity : .numericText())
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    if tiles.isEmpty { emptyBoard(board) }
                    if !left.isEmpty { Dealt { wall(left, saved: true, top: 60, dealt: $0) } }
                    if !done.isEmpty {
                        if !left.isEmpty { heading("Shot").padding(.horizontal, 20).padding(.top, 12) }
                        LazyVGrid(columns: columns, spacing: 22) {
                            ForEach(done, id: \.tile.id) { item in
                                shotCard(item.tile, item.takes, on: board)
                                    .matchedGeometryEffect(id: spot(item.tile, shot: true), in: boardCards, isSource: true)
                                    .transition(.opacity)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, left.isEmpty ? 22 : 14)
                        .padding(.bottom, 28)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                if let notice { noticeBar(notice).transition(.bar(reduceMotion)) }
                if !tiles.isEmpty {
                    Group {
                        if left.isEmpty { FilledAction("Add poses", quiet: true) { fill(board) } }
                        else { FilledAction("Find one that fits here") { begin(Launch()) } }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .padding(.vertical, 8)
            .background(Color.poserPage.ignoresSafeArea())
            .animation(reduceMotion ? .poserFade : .poserRise, value: notice?.id)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { drag in
            if drag.startLocation.x < 28, drag.translation.width > 90, drag.translation.width > abs(drag.translation.height) * 2 { show(board: nil) }
        })
        .accessibilityAction(.escape) { show(board: nil) }
    }

    private func shotCard(_ tile: PoseTile, _ pose: ShotPose, on board: PoseBoard) -> some View {
        let shot = pose.best, shape = RoundedRectangle(cornerRadius: 20)
        return Button { openedShot = ShotLink(id: shot.id) } label: {
            Color.clear.aspectRatio(0.84, contentMode: .fit)
                .overlay { ShotPicture(shot: shot).clipShape(shape) }
                .overlay(alignment: .bottomTrailing) {
                    if let image = tileImage(tile) {
                        StickerView(image: image, asset: asset(tile)).frame(width: 76, height: 84, alignment: .bottomTrailing)
                            .arrives(after: 0.3)
                            .offset(x: 4, y: 8)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.poser)
        .accessibilityLabel("\(tile.title), \(takeLabel(pose.takes.count))")
        .contextMenu {
            Button("Shoot again", image: .iconAgain) { choice(tile).map { begin(Launch(pose: $0)) } }
            Button("Remove from \(board.name)", image: .iconClose) { take(tile, off: board) }
        }
        .background {
            ShotPicture(shot: shot).clipShape(shape)
                .matchedTransitionSource(id: shot.id, in: cameraTransition) { $0.clipShape(shape) }
        }
    }

    private func emptyBoard(_ board: PoseBoard) -> some View {
        VStack(spacing: 9) {
            PigeonView(.peck, height: 112).padding(.bottom, 19)
            Text("No poses here yet").font(.poser(22, .semibold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
            Text("Pick the ones you want to try.").font(.poser(17)).foregroundStyle(Color.poserSecondary)
            FilledAction("Find poses") { fill(board) }.padding(.top, 15)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 72)
    }

    @ViewBuilder private func boardSheet(_ sheet: BoardSheet) -> some View {
        let places = Self.places.compactMap { place in place.art.map { (id: place.id, title: place.title, art: $0) } }
        switch sheet {
        case .add(let tiles):
            let names = tiles.map(\.boardName)
            ScrollView {
                VStack(spacing: 26) {
                    heading("Add to a board")
                    LazyVGrid(columns: columns, spacing: 24) {
                        ForEach(bookmarks.boards) { board in
                            let has = names.allSatisfy(board.poses.contains)
                            Button { add(tiles, to: board) } label: { cover(board, picked: has, greets: true) }
                                .buttonStyle(.poser)
                                .disabled(has)
                                .accessibilityAddTraits(has ? .isSelected : [])
                        }
                        Button { boardSheet = .new(tiles) } label: { NewBoardCover() }.buttonStyle(.poser)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 32)
                .padding(.bottom, 20)
            }
            .foregroundStyle(Color.poserInk)
            .presentationBackground(Color.poserSheet)
            .presentationCornerRadius(36)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        case .new(let tiles):
            BoardForm(title: "New board", action: tiles.isEmpty ? "Find poses" : "Create", places: tiles.isEmpty ? places : []) { name, picked in
                let new = PoseBoard(name: name, places: picked)
                if tiles.isEmpty {
                    boardSheet = nil
                    fill(new)
                } else { add(tiles, to: new) }
            }
        case .edit(let board):
            BoardForm(title: "Edit board", action: "Save", name: board.name, picked: board.places ?? [], places: places) { name, picked in
                boardSheet = nil
                var boards = bookmarks.boards
                guard let index = boards.firstIndex(where: { $0.id == board.id }) else { return }
                boards[index].name = name
                boards[index].places = picked
                notice = nil
                bookmarks.setBoards(boards)
            }
        }
    }

    private func chooseBoard(for tiles: [PoseTile]) {
        boardSheet = bookmarks.boards.isEmpty ? .new(tiles) : .add(tiles)
    }

    private func show(board: PoseBoard?) {
        poseAnchor = nil
        dropLink()
        select(false)
        withAnimation(reduceMotion ? .poserFade : .poserRise) { openBoard = board?.id.uuidString ?? "" }
    }

    /// Anything put on a board is saved too.
    private func save(_ tiles: [PoseTile]) {
        for name in tiles.compactMap(\.savedName) where !bookmarks.isLiked(name) { bookmarks.setSaved(name, true) }
    }

    private func add(_ tiles: [PoseTile], to board: PoseBoard) {
        let before = bookmarks.boards
        boardSheet = nil
        withAnimation(reduceMotion ? .poserFade : .poserRise) {
            save(tiles)
            if !before.contains(where: { $0.id == board.id }) { bookmarks.setBoards([board] + before) }
            bookmarks.add(tiles.map(\.boardName), to: board.id)
        }
        select(false)
        notice = Notice(title: "Added to \(board.name)", actionTitle: "Undo", sticker: tiles.first) {
            withAnimation(reduceMotion ? .poserFade : .poserRise) { bookmarks.setBoards(before) }
        }
    }

    private func take(_ tile: PoseTile, off board: PoseBoard) {
        changeBoards("Removed from \(board.name)") { boards in
            guard let index = boards.firstIndex(where: { $0.id == board.id }) else { return }
            boards[index].poses.removeAll { $0 == tile.boardName }
        }
    }

    private func delete(_ board: PoseBoard) {
        changeBoards("\(board.name) deleted") { $0.removeAll { $0.id == board.id } }
    }

    private func changeBoards(_ title: String, _ change: (inout [PoseBoard]) -> Void) {
        let before = bookmarks.boards
        var after = before
        change(&after)
        withAnimation(reduceMotion ? .poserFade : .poserRise) { bookmarks.setBoards(after) }
        notice = Notice(title: title, actionTitle: "Undo", stays: true) {
            withAnimation(reduceMotion ? .poserFade : .poserRise) { bookmarks.setBoards(before) }
        }
    }

    private func fill(_ board: PoseBoard) {
        var copy = board
        copy.poses = tiles(on: board).map(\.boardName)
        notice = nil
        draftStart = copy.poses
        draftPlace = ""
        pickStart = .zero
        withAnimation(reduceMotion ? .poserFade : .poserRise) { draft = copy }
    }

    private func pick(_ tile: PoseTile) {
        if let card = frames["card-\(tile.boardName)"], let pile = frames["pickPile"], let count = draft?.poses.count {
            let spot = pile.minX + CGFloat(min(count, 2)) * 32 + 23
            pickStart = CGSize(width: card.midX - spot, height: card.midY - pile.maxY + 33)
        }
        withAnimation(reduceMotion ? .poserFade : .poserRise) {
            if draft?.poses.contains(tile.boardName) == true { draft?.poses.removeAll { $0 == tile.boardName } }
            else { draft?.poses.append(tile.boardName) }
        }
    }

    private func finishPicking() {
        guard let draft else { return }
        save(draft.poses.compactMap(tile(named:)))
        bookmarks.setBoards([draft] + bookmarks.boards.filter { $0.id != draft.id })
        poseAnchor = nil
        withAnimation(reduceMotion ? .poserFade : .poserRise) {
            openBoard = draft.id.uuidString
            self.draft = nil
        }
    }

    private func leavePicking() {
        withAnimation(reduceMotion ? .poserFade : .poserRise) { draft = nil }
    }

    /// Mostly the kind of pose they were looking at, with one of the other kind after every three.
    private func pickerTiles(_ draft: PoseBoard) -> [PoseTile] {
        func mixed(_ place: String) -> [PoseTile] {
            var others = offersDuo ? tiles(at: place, isDuo: !isDuo)[...] : [], result: [PoseTile] = []
            for (index, tile) in tiles(at: place, isDuo: isDuo).enumerated() {
                result.append(tile)
                if index % 3 == 2, let other = others.popFirst() { result.append(other) }
            }
            return result + others
        }
        if draftPlace == "saved" { return savedTiles }
        if !draftPlace.isEmpty { return mixed(draftPlace) }
        let all = Self.places.filter { $0.art != nil }.map(\.id)
        let places = [draft.places ?? [], favoritePlaces, all].first { !$0.isEmpty } ?? all
        return PoseWall.deal(places.map(mixed))
    }

    private func picker(_ draft: PoseBoard) -> some View {
        let tiles = pickerTiles(draft), picks = draft.poses.compactMap(tile(named:))
        let others = Self.places.filter { $0.art != nil }
        let mine = others.filter { draft.places?.contains($0.id) == true }
        let places = mine + others.filter { place in !mine.contains { $0.id == place.id } } + Self.places.filter { $0.id == "saved" }
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { if draft.poses == draftStart { leavePicking() } else { confirmLeave = true } } label: { circle("close") }
                    .buttonStyle(.poser)
                    .accessibilityLabel("Close without saving")
                Text("Poses for \(draft.name)").font(.poser(22, .semibold)).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            rail([("", "For you")] + places.map { ($0.id, $0.title) }, picked: draftPlace, line: "pickerLine") { place in
                withAnimation(reduceMotion ? .poserFade : .poserRise) { draftPlace = place }
            }
            .padding(.top, 6)
            ZStack {
                ScrollView {
                    if tiles.isEmpty {
                        VStack(spacing: 9) {
                            PigeonView(.peck, height: 112).padding(.bottom, 19)
                            Text("No saved poses yet").font(.poser(22, .semibold)).tracking(-0.4)
                            Text("The ones you bookmark show up here.").font(.poser(17)).foregroundStyle(Color.poserSecondary)
                        }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 20)
                        .padding(.top, 96)
                    } else {
                        wall(tiles)
                    }
                }
                .id(draftPlace)
                .transition(pageRise)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 12) {
                HStack(alignment: .bottom, spacing: -14) {
                    ForEach(faces(Array(picks.suffix(3)))) { face in
                        StickerView(image: face.image, asset: face.asset).frame(width: 46, height: 66, alignment: .bottom)
                            .modifier(FliesIn(from: pickStart))
                            .transition(.asymmetric(insertion: reduceMotion ? .opacity : .identity,
                                                    removal: .mark(reduceMotion).animation(.easeOut(duration: 0.15))))
                    }
                }
                .frame(minHeight: 66)
                .tracked("pickPile", in: frames)
                .padding(.top, -20)
                Text(picks.isEmpty ? "Tap the ones you like" : BoardShoot.summary(poses: picks.count, shot: 0))
                    .font(.poser(17, .medium))
                    .contentTransition(reduceMotion ? .opacity : .numericText())
                Spacer(minLength: 0)
                FilledAction("Done", action: finishPicking).frame(width: 112)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background {
                Color.poserPage
                    .overlay(alignment: .top) { Color.poserLine.frame(height: 1) }
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        .alert("Leave without saving?", isPresented: $confirmLeave) {
            Button("Keep picking", role: .cancel) { }
            Button("Leave", role: .destructive, action: leavePicking)
        } message: {
            Text("Your changes to this board won’t be kept.")
        }
        .accessibilityAction(.escape) { if draft.poses == draftStart { leavePicking() } else { confirmLeave = true } }
    }

    private func select(_ on: Bool) {
        guard selecting != on else { return }
        withAnimation(.poserFade) {
            selecting = on
            selection = []
        }
    }

    private var pageRise: AnyTransition { .page(reduceMotion) }

    /// The old text is gone before the stretching field reaches it.
    private var headerSwap: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18)), removal: .opacity.animation(.easeOut(duration: 0.08)))
    }

    private var posesHeader: some View {
        HStack(spacing: 0) {
            if offersDuo, !selecting {
                SoloDuoSwitch(isDuo: isDuo, onChange: show(duo:)).transition(headerSwap).zIndex(1)
            } else {
                Text(selecting ? "\(selection.count) selected" : "Poses")
                    .font(.poser(34, .bold))
                    .tracking(-0.7)
                    .lineLimit(1).minimumScaleFactor(0.4)
                    .accessibilityAddTraits(.isHeader)
                    .transition(headerSwap)
                    .zIndex(1)
            }
            if isDuo {
                // Big letters need the room.
                if !isSaved, !textSize.isAccessibilitySize {
                    PigeonPair(look: .stand, height: 52, lands: pinkLands)
                        .hops(6, when: placeID)
                        .onDisappear { pinkLands = false }
                        .transition(.pop(reduceMotion))
                        .padding(.leading, 12)
                }
            } else if let art = Self.places.first(where: { $0.id == placeID })?.art {
                Image(art)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 58)
                    .rotationEffect(.degrees(-4))
                    .stickerShadow()
                    .id(art)
                    .transition(.pop(reduceMotion))
                    .padding(.leading, 20)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 4)
            if selecting { TextAction("Cancel") { select(false) }.lineLimit(1).minimumScaleFactor(0.4) }
            if !selecting { headerButtons }
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 62)
        .padding(.top, 12)
    }

    private var headerButtons: some View {
        HStack(spacing: 0) {
            Button {
                openSearch()
            } label: {
                Icon(name: "search")
                    .foregroundStyle(Color.poserInk)
                    .matchedGeometryEffect(id: "searchIcon", in: searchMorph, properties: .position)
                    .frame(width: 46, height: 46)
                    .background { searchShape }
                    .contentShape(Circle())
            }
            .buttonStyle(.poser)
            .accessibilityLabel("Search poses")
            .padding(.trailing, 6)
            Button(action: addPhotos) {
                circle("plus")
            }
            .buttonStyle(.poser)
            .accessibilityLabel("Import photos")
            .photosPicker(isPresented: $choosingPhotos, selection: $pickedPhotos, maxSelectionCount: 10,
                          selectionBehavior: .ordered, matching: .images)
        }
    }

    private func addPhotos() {
        // Left on if another screen covered the picker as it closed, which would make this tap do nothing.
        let stuck = choosingPhotos
        choosingPhotos = false
        Task {
            if stuck { try? await Task.sleep(for: .milliseconds(50)) }
            choosingPhotos = true
        }
    }

    private func show(duo: Bool) {
        poseAnchor = nil
        dropLink()
        pinkLands = duo && !metPink
        if duo { metPink = true }
        withAnimation(reduceMotion ? .poserFade : .poserRise) { choseDuo = duo }
    }

    private var placeRail: some View {
        rail(railPlaces.map { ($0.id, $0.title) }, picked: placeID, line: "underline") { place in
            poseAnchor = nil
            dropLink()
            withAnimation(reduceMotion ? .poserFade : .poserRise) { placeID = place }
        }
    }

    private func rail(_ places: [(id: String, title: String)], picked: String, line: String, onPick: @escaping (String) -> Void) -> some View {
        ScrollViewReader { rail in
            ScrollView(.horizontal) {
                HStack(spacing: 22) {
                    ForEach(places, id: \.id) { place in
                        let selected = place.id == picked
                        Button {
                            if !selected { onPick(place.id) }
                        } label: {
                            Text(place.title)
                                .font(.poser(17, selected ? .semibold : .medium))
                                .fixedSize()
                                .foregroundStyle(selected ? Color.poserLink : Color.poserSecondary)
                                .padding(.vertical, 4)
                                .overlay(alignment: .bottom) {
                                    if selected {
                                        Capsule().fill(Color.poserLink)
                                            .matchedGeometryEffect(id: line, in: cameraTransition)
                                            .frame(height: 2)
                                            .padding(.horizontal, 4.5)
                                    }
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.poser)
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                        .tracked("place-\(place.id)", in: frames)
                        .id(place.id)
                    }
                }
                .padding(.horizontal, 20)
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.leading)
            .onChange(of: picked, initial: true) { _, place in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { rail.scrollTo(place, anchor: .center) }
            }
        }
    }

    private var favoritePlaces: [String] {
        var seen = Set<String>()
        return pickedPlaces.split(separator: ",").map { $0 == "stairs" ? "street" : String($0) }
            .filter { id in Self.places.contains { $0.id == id && $0.art != nil } && seen.insert(id).inserted }
    }

    private var railPlaces: [(id: String, title: String, art: String?)] {
        let favorites = favoritePlaces.compactMap { id in Self.places.first { $0.id == id } }
        return Self.places.filter { $0.id == "saved" } + (placeID == "all" ? [("all", "All", nil)] : []) + favorites
            + Self.places.filter { $0.id != "saved" && !favoritePlaces.contains($0.id) }
    }

    private var savedTiles: [PoseTile] {
        inspiration.items(including: progress?.waiting ?? []).map { PoseTile(entry: .imported($0)) }
            + sharing.poses.filter { bookmarks.isLiked($0.id.uuidString) }.map { PoseTile(entry: .shared($0)) }
            + ReferenceCatalog.everything.filter { bookmarks.isLiked($0.assetName) }.map { PoseTile(entry: .reference($0)) }
    }

    private var wallTiles: [PoseTile] {
        isSaved ? savedTiles.filter { $0.isDuo == isDuo } : tiles(at: placeID, isDuo: isDuo)
    }

    private func tiles(at placeID: String, isDuo: Bool) -> [PoseTile] {
        let shared = sharing.poses.filter { ($0.duo != nil) == isDuo && (placeID == "all" || $0.place == placeID) }.map { PoseTile(entry: .shared($0)) }
        if placeID == "all" { return shared + ReferenceCatalog.feedItems.filter(\.isDuo).map { PoseTile(entry: .reference($0)) } }
        let tags = Self.places.first(where: { $0.id == placeID }).flatMap { ReferenceCatalog.placeSettings[$0.title] } ?? ["cafe"]
        if isDuo { return shared + ReferenceCatalog.items.filter { $0.isDuo && tags.contains($0.setting ?? "") }.map { PoseTile(entry: .reference($0)) } }
        let similar = suggested.split(separator: ",").compactMap { ReferenceCatalog.byPin[String($0)] }
            .filter { tags.contains($0.setting ?? "") }
        let featured = similar + (placeID == "cafe" ? Self.cafeAssets : []).filter { asset in !similar.contains { $0.id == asset.id } }
        let featuredIDs = Set(featured.map(\.id))
        let here = ReferenceCatalog.items.filter { !$0.isDuo && tags.contains($0.setting ?? "") && !featuredIDs.contains($0.id) }
        let rest = here.filter(\.isSharp) + here.filter { !$0.isSharp }
        return shared + ReferenceCatalog.spacingPersonalPhotos(featured + rest).map { PoseTile(entry: .reference($0)) }
    }

    private var poseWall: some View {
        // Around the scroll view alone, or the new wall would not rise.
        ZStack {
            ScrollView {
                VStack(spacing: 0) {
                    if isSaved { boardShelf }
                    if wallTiles.isEmpty {
                        if isSaved { emptySaved } else { emptyPlace }
                    } else {
                        wall(wallTiles, saved: isSaved, top: isSaved ? 44 : 65)
                    }
                }
            }
            .scrollPosition(id: $poseAnchor, anchor: .top)
            .id("\(placeID)\(isDuo)")
            .transition(pageRise)
        }
        // The switch is kept in UserDefaults, which drops the animation it was changed with.
        .animation(reduceMotion ? .poserFade : .poserRise, value: isDuo)
    }

    private var emptySaved: some View {
        VStack(spacing: 9) {
            Group {
                if isDuo { PigeonPair(look: .peck, height: 112) } else { PigeonView(.peck, height: 112) }
            }
            .padding(.bottom, 19)
            Text(isDuo ? "No saved duo poses yet" : "No saved poses yet").font(.poser(22, .semibold)).tracking(-0.4)
                .accessibilityAddTraits(.isHeader)
            Text("Tap the bookmark on a pose to save it,\nor add one of your photos.")
                .font(.poser(17)).foregroundStyle(Color.poserSecondary)
            FilledAction("Browse poses") {
                poseAnchor = nil
                withAnimation(reduceMotion ? .poserFade : .poserRise) { placeID = favoritePlaces.first ?? "cafe" }
            }
            .padding(.top, 15)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 48)
        .padding(.bottom, 24)
    }

    private var emptyPlace: some View {
        let place = ["cafe": "at a café", "street": "on the street", "grass": "in nature", "water": "by the water"][placeID]
        return VStack(spacing: 9) {
            PigeonPair(look: .peck, height: 112).padding(.bottom, 19)
            Text("No duo poses \(place.map { "\($0) " } ?? "")yet").font(.poser(22, .semibold)).tracking(-0.4)
                .accessibilityAddTraits(.isHeader)
            Text(ReferenceCatalog.hasDuo ? "Add a photo of two people,\nor look at the other places." : "Add a photo of two people\nto copy it together.")
                .font(.poser(17)).foregroundStyle(Color.poserSecondary)
            FilledAction("Add a photo", action: addPhotos).padding(.top, 15)
            if ReferenceCatalog.hasDuo {
                TextAction("See all duo poses", wide: true) {
                    poseAnchor = nil
                    withAnimation(reduceMotion ? .poserFade : .poserRise) { placeID = "all" }
                }
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 96)
        .padding(.bottom, 24)
    }

    /// On a board, `dealt` says when its cards may come in. They keep track of their poses there, so a card moves up when one before it leaves.
    private func wall(_ tiles: [PoseTile], saved: Bool = false, top: CGFloat = 65, dealt: Bool? = nil) -> some View {
        let singleColumn = textSize.isAccessibilitySize
        let rows = singleColumn ? tiles.indices.map { [$0] } : PoseWall.rows(tiles.map(\.isWide))
        /// A pair is about as wide as two cards, and this keeps it as tall as one.
        let wideHeight: CGFloat = 99
        let heights: [CGFloat] = saved ? [226, 262, 230, 194] : [230, 190, 212, 250]
        let gap: CGFloat = saved ? 52 : 67
        @ViewBuilder func card(_ index: Int, height: CGFloat) -> some View {
            let tile = tiles[index]
            if let dealt {
                let here = dealt || reduceMotion || index > 5
                poseCard(tile, height: height, saved: saved)
                    .matchedGeometryEffect(id: spot(tile, at: index), in: boardCards, isSource: true)
                    .offset(y: here ? 0 : 70)
                    .opacity(here ? 1 : 0)
                    .animation(.poserFly.delay(Double(index) * 0.05), value: dealt)
                    .id(tile.id)
                    .transition(.opacity)
            } else {
                poseCard(tile, height: height, saved: saved)
            }
        }
        return LazyVStack(spacing: gap) {
            ForEach(rows, id: \.self) { row in
                Group {
                    if row.count == 1, tiles[row[0]].isWide {
                        card(row[0], height: wideHeight)
                    } else if singleColumn {
                        card(row[0], height: 210)
                    } else {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(0..<2, id: \.self) { column in
                                VStack(spacing: gap) {
                                    ForEach([column, column + 2], id: \.self) { slot in
                                        // Two above a wide one end at the same height.
                                        let even = row.count == 2 && row != rows.last
                                        if slot < row.count { card(row[slot], height: even ? 212 : heights[slot]) }
                                    }
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
                .id(tiles[row[0]].id.uuidString)
                .onAppear { warm(tiles.dropFirst(row[row.count - 1] + 1).prefix(4)) }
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
        case .shared(let pose): sharing.image(for: pose.id)
        }
    }

    private func choice(_ tile: PoseTile) -> PoseChoice? {
        switch tile.entry {
        case .shared(let pose): sharing.choice(for: pose)
        case .imported(let item): tileImage(tile, full: true).map { PoseChoice(id: item.id, image: $0, pair: item.pair) }
        case .reference(let asset): tileImage(tile, full: true).map { PoseChoice(id: asset.id, image: $0) }
        }
    }

    private func asset(_ tile: PoseTile) -> ReferenceAsset? {
        if case .reference(let asset) = tile.entry { asset } else { nil }
    }

    private func poseCard(_ tile: PoseTile, height: CGFloat, saved: Bool) -> some View {
        let picked = draft.map { $0.poses.contains(tile.boardName) } ?? selection.contains(tile.id)
        let picking = selecting || draft != nil
        let waiting = progress?.waiting.contains(tile.id) == true
        return Color.clear
            .aspectRatio(168 / height, contentMode: .fit)
            .overlay {
                if let image = tileImage(tile) {
                    Button {
                        hold.release()
                        if draft != nil {
                            pick(tile)
                            return
                        }
                        if selecting {
                            withAnimation(reduceMotion ? .poserFade : .poserRise) {
                                if selection.remove(tile.id) == nil { selection.insert(tile.id) }
                            }
                            return
                        }
                        guard let choice = choice(tile) else { return }
                        if isSaved { notice = nil }
                        addRecent(query)
                        searchFocused = false
                        if let asset = asset(tile), asset.sharedPhoto == nil, asset.people.count > 1 {
                            choosePerson(in: choice.image, from: asset.people)
                            return
                        }
                        begin(Launch(pose: choice, source: tile.id))
                    } label: {
                        PopoutCard(image: image, asset: asset(tile), plain: waiting)
                            .contentShape(.interaction, RoundedRectangle(cornerRadius: 20))
                    }
                    // No shrink on press: iOS can measure the card mid-press, then cut the top off the person's outline as it lands.
                    .buttonStyle(PoserPressStyle(depth: 1, onPress: { if !picking { hold.press(tile.id) } }))
                    .accessibilityLabel(picking ? tile.title : "Try \(tile.title)")
                    .accessibilityAddTraits(picked ? .isSelected : [])
                    // Before the menu, so it lifts and lands as part of the card.
                    .overlay(alignment: .topTrailing) { if !saved, draft == nil { bookmark(tile) } }
                    .contextMenu {
                        if !picking {
                            if let board, !searching {
                                Button("Remove from \(board.name)", image: .iconClose) { take(tile, off: board) }
                            } else {
                                Button(isSaved(tile) ? "Remove from Saved" : "Save pose",
                                       image: isSaved(tile) ? .iconBookmarkOff : .iconBookmark) { toggleSaved(tile) }
                                Button("Add to board", image: .iconPlus) { chooseBoard(for: [tile]) }
                            }
                            if case .shared(let pose) = tile.entry, !sharing.isMine(pose) {
                                if let username = pose.username {
                                    Button("More from @\(username)", image: .iconPoses) { sharer = pose.sharer }
                                }
                                Button("Report", image: .iconFlag, role: .destructive) { reported = pose }.tint(.poserDelete)
                            }
                        }
                    }
                    .background {
                        // The camera grows from and shrinks back into this copy, so it lands on the same picture.
                        // It hides under a held card, which iOS fades for a moment, or its edges would show through.
                        PopoutCard(image: image, asset: asset(tile), plain: waiting)
                            .background(Color.poserTile)
                            .clipShape(RoundedRectangle(cornerRadius: 20))
                            .opacity(hold.id == tile.id ? 0 : 1)
                            .matchedTransitionSource(id: tile.id, in: cameraTransition) { $0.clipShape(RoundedRectangle(cornerRadius: 20)) }
                    }
                    .overlay(alignment: .topTrailing) {
                        Group {
                            if picked { PickedMark().transition(.mark(reduceMotion)) }
                            else if draft != nil { AddMark().transition(.mark(reduceMotion)) }
                        }
                        .padding(10).allowsHitTesting(false)
                    }
                    .background { if draft != nil { Color.clear.tracked("card-\(tile.boardName)", in: frames) } }
                    .allowsHitTesting(!waiting)
                    .overlay(alignment: .bottomTrailing) {
                        if tile.id == progress?.waiting.first {
                            PigeonView(.check, height: 96).scaleEffect(x: -1).offset(x: -4, y: 5).transition(.pop(reduceMotion))
                        }
                    }
                    .scaleEffect(picked && !reduceMotion ? 0.92 : 1)
                    .scrollTransition(.interactive) { [reduceMotion] card, phase in
                        card.scaleEffect(phase == .bottomTrailing && !reduceMotion ? 0.94 : 1)
                    }
                    .onScrollVisibilityChange(threshold: 0.25) { visible in
                        if visible { visibleCards.insert(tile.id) } else { visibleCards.remove(tile.id) }
                    }
                } else if case .shared(let pose) = tile.entry {
                    SharedPosePlaceholder(id: pose.id)
                }
            }
    }

    private func bookmark(_ tile: PoseTile) -> some View {
        let saved = isSaved(tile)
        return Button { toggleSaved(tile) } label: {
            Icon(name: saved ? "bookmark-on" : "bookmark", size: 20)
                .background { if !saved { Icon(name: "bookmark-on", size: 20).foregroundStyle(.black.opacity(0.4)) } }
                .markOnPhoto()
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.poser)
        .sensoryFeedback(.selection, trigger: saved)
        .accessibilityLabel(saved ? "Remove \(tile.title) from Saved" : "Save \(tile.title)")
    }

    private func isSaved(_ tile: PoseTile) -> Bool {
        tile.savedName.map(bookmarks.isLiked) ?? true
    }

    private func toggleSaved(_ tile: PoseTile) {
        guard let name = tile.savedName, !bookmarks.isLiked(name) else { return remove([tile]) }
        let motion: Animation = reduceMotion ? .poserFade : .poserRise
        withAnimation(motion) { bookmarks.setSaved(name, true) }
        notice = Notice(title: "Saved", actionTitle: "Add to board") { chooseBoard(for: [tile]) }
    }

    private func remove(_ tiles: [PoseTile]) {
        var names: [String] = []
        var photos: Set<UUID> = []
        for tile in tiles {
            if let name = tile.savedName { names.append(name) } else { photos.insert(tile.id) }
        }
        do {
            try withAnimation(reduceMotion ? .poserFade : .poserRise) {
                let restorePhotos = try inspiration.removeForUndo(ids: photos)
                for name in names { bookmarks.setSaved(name, false) }
                selecting = false
                selection = []
                notice = Notice(title: tiles.count == 1 ? "Removed from Saved" : "\(tiles.count) poses removed", actionTitle: "Undo", stays: true) {
                    try restorePhotos()
                    for name in names { bookmarks.setSaved(name, true) }
                }
            }
        } catch { self.error = error.message(or: "Nothing was removed. Try again.") }
    }

    private func deleteTakes(_ ids: Set<UUID>) -> Bool {
        do {
            try withAnimation(reduceMotion ? .poserFade : .poserRise) { try shoots.delete(ids) }
            let undo = Notice(title: "\(takeLabel(ids.count)) deleted", actionTitle: "Undo", stays: true) {
                try withAnimation(reduceMotion ? .poserFade : .poserRise) { try shoots.undoDeletion() }
            }
            deletionNotice = undo.id
            notice = undo
            return true
        } catch {
            self.error = error.message(or: "Nothing was deleted. Try again.")
            return false
        }
    }

    private var pendingBar: some View {
        let count = inspiration.pending.count
        return HStack(spacing: 10) {
            if let first = inspiration.pending.last, let image = inspiration.image(for: first) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 36, height: 36)
                    .clipShape(Circle())
                    .accessibilityHidden(true)
            }
            Text(count == 1 ? "1 photo needs a look" : "\(count) photos need a look")
                .font(.poser(15, .medium))
            Spacer(minLength: 4)
            TextAction("Review", size: 15, color: .white, action: openNextReview)
                .disabled(importBusy)
        }
        .padding(.leading, 8)
        .padding(.trailing, 14)
        .frame(minHeight: 52)
        .foregroundStyle(.white)
        .background(Color.poserToast, in: RoundedRectangle(cornerRadius: 26))
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private func progressBar(_ progress: ImportProgress) -> some View {
        Text("Finding the pose in \(min(progress.done + 1, progress.total)) of \(progress.total)")
            .font(.poser(15, .medium))
            .contentTransition(reduceMotion ? .opacity : .numericText())
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .padding(.leading, 22)
            .foregroundStyle(.white)
            .background(Color.poserToast, in: RoundedRectangle(cornerRadius: 26))
            .padding(.horizontal, 20)
    }

    private func noticeBar(_ item: Notice) -> some View {
        HStack {
            if let tile = item.sticker, let image = tileImage(tile) {
                StickerView(image: image, asset: asset(tile)).frame(width: 34, height: 50).arrives(after: 0.18).padding(.top, -14)
            }
            Text(item.title).font(.poser(15, .medium))
            Spacer(minLength: 12)
            TextAction(item.actionTitle, size: 15, color: .white) {
                notice = nil
                do { try item.action() } catch {
                    notice = item
                    self.error = error.message(or: "That couldn’t be undone. Try again.")
                }
            }
        }
        .padding(.leading, 22)
        .padding(.trailing, 14)
        .frame(minHeight: 52)
        .foregroundStyle(.white)
        .background(Color.poserToast, in: RoundedRectangle(cornerRadius: 26))
        .accessibilityElement(children: .contain)
        .swipeAway { if notice?.id == item.id { notice = nil } }
        .id(item.id)
        .padding(.horizontal, 20)
        .task(id: item.id) {
            if item.stays { return }
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled, notice?.id == item.id { notice = nil }
        }
    }

    /// The round search button stretches into the field, and shrinks back on Cancel.
    private var searchShape: some View {
        Capsule().fill(Color.poserTile)
            .matchedGeometryEffect(id: reduceMotion ? "searchShape-\(searching)" : "searchShape", in: searchMorph)
    }

    private func dropLink() {
        if notice?.isLink == true { notice = nil }
    }

    private func openSearch() {
        dropLink()
        // Decoding these on the tap itself would hold up the results.
        Task.detached(priority: .utility) {
            ReferenceSearch.warmSearch()
            for asset in ReferenceSearch.poseCategories.flatMap({ $0.references.prefix(6) }) { _ = asset.sticker }
        }
        Task { await inspiration.fillMissingLabels() }
        Task { await sharing.fillMissingLabels() }
        withAnimation(reduceMotion ? .poserFade : .poserRise) { searching = true }
        // Loading the keyboard blocks everything for a moment, so the field stretches first.
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            if searching { searchFocused = true }
        }
    }

    private func closeSearch() {
        searchFocused = false
        withAnimation(reduceMotion ? .poserFade : .poserRise) {
            searching = false
            query = ""
            searchAnchor = nil
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Icon(name: "search")
                    .foregroundStyle(Color.poserSecondary)
                    .matchedGeometryEffect(id: reduceMotion ? "searchIcon-field" : "searchIcon", in: searchMorph, properties: .position)
                    .accessibilityHidden(true)
                TextField(isDuo ? "Search duo poses" : "Search poses", text: $query)
                    .font(.poser(17))
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .onSubmit { submitSearch(query) }
                    .frame(minHeight: 46)
                if !query.isEmpty {
                    Button {
                        query = ""
                        searchAnchor = nil
                    } label: {
                        Icon(name: "close", size: 18)
                            .foregroundStyle(Color.poserSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.poser)
                    .accessibilityLabel("Clear search")
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, query.isEmpty ? 14 : 0)
            .background { searchShape }
            .contentShape(Capsule())
            .onTapGesture { searchFocused = true }
            .animation(.poserFade, value: query.isEmpty)
            TextAction("Cancel", action: closeSearch)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 10)
    }

    private var searchContent: some View {
        let browsing = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let results = browsing ? [] : ReferenceSearch.search(query, imported: inspiration.items, shared: sharing.poses, sharedLabels: sharing.labels).map { match -> PoseTile in
            switch match {
            case .reference(let asset): PoseTile(entry: .reference(asset))
            case .imported(let item): PoseTile(entry: .imported(item))
            case .shared(let pose): PoseTile(entry: .shared(pose))
            }
        }.filter { $0.isDuo == isDuo }
        return ZStack(alignment: .top) {
            if browsing {
                ScrollView { searchBrowse }
                    .transition(pageRise)
            } else if results.isEmpty {
                ScrollView {
                    VStack(spacing: 8) {
                        Text(isDuo ? "No duo poses found" : "No poses found").font(.poser(22, .semibold))
                            .accessibilityAddTraits(.isHeader)
                        Text("Try a place, pose, or mood, like café, sitting, or sunset.").font(.poser(17)).foregroundStyle(Color.poserSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(32)
                }
                .transition(pageRise)
            } else {
                ScrollView {
                    // Typing on only fades when the poses really change.
                    ZStack(alignment: .top) {
                        wall(results, top: 48)
                            .id(results.map(\.id))
                            .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.1))))
                    }
                    .animation(.poserFade, value: results.map(\.id))
                }
                .scrollPosition(id: $searchAnchor, anchor: .top)
                .transition(pageRise)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? .poserFade : .poserRise, value: browsing)
        .animation(reduceMotion ? .poserFade : .poserRise, value: results.isEmpty)
        .onChange(of: query) { searchAnchor = nil }
        .scrollDismissesKeyboard(.interactively)
    }

    private var searchBrowse: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !recent.isEmpty {
                HStack {
                    Text("Recent").font(.poser(20, .semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    TextAction("Clear", size: 15, color: .poserSecondary) { recentData = Data() }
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
                .transition(.opacity)
            }
            Text("Browse by pose").font(.poser(20, .semibold)).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 11, alignment: .top), count: textSize.isAccessibilitySize ? 2 : 3), spacing: 18) {
                ForEach(ReferenceSearch.poseCategories) { category in
                    Button { submitSearch(category.title) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Image("pose-" + category.title.lowercased().replacingOccurrences(of: " ", with: "-"))
                                .resizable().interpolation(.high).scaledToFit()
                                .background(Color.poserTile)
                                .clipShape(RoundedRectangle(cornerRadius: 20))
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
        .animation(reduceMotion ? .poserFade : .poserRise, value: recent.isEmpty)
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

    private func heading(_ title: String, size: CGFloat = 34) -> some View {
        Text(title)
            .font(.poser(size, .bold))
            .tracking(-size * 0.02)
            .accessibilityAddTraits(.isHeader)
    }

    private var welcome: some View {
        GeometryReader { geometry in
            let top = geometry.safeAreaInsets.top
            let scale = min(geometry.size.width / 390, max(0.45, (geometry.size.height + top - welcomeText) / 632))
            ScrollView {
                VStack(spacing: 10) {
                    welcomeCollage(scale: scale)
                        .frame(maxWidth: .infinity)
                    VStack(spacing: 10) {
                        // The pigeon lands on the low letters, which finishes the logo.
                        PoserLogo(height: 70 * scale, pigeon: false)
                            .padding(.top, -18 * scale - 16)
                            .padding(.bottom, 8)
                        heading("Copy a pose you like", size: 24)
                        Text("Pick a pose, then hand your phone\(textSize.isAccessibilitySize ? " " : "\n")to a friend. Poser guides them.")
                            .font(.poser(17))
                            .lineSpacing(3)
                            .foregroundStyle(Color.poserSecondary)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 4)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height + 10 } action: { welcomeText = $0 }
                    .rises(welcomeShown)
                }
                .multilineTextAlignment(.center)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollEdgeEffectHidden(true, for: .top)
            .ignoresSafeArea(edges: .top)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                if accounts.offered, accounts.hidden != .nothing {
                    // Someone logged out here, so they are probably coming back.
                    FilledAction("Log in") { leaveWelcome(to: .login) }
                    TextAction("Get started", wide: true) { leaveWelcome(to: .places) }
                } else {
                    FilledAction("Get started") { leaveWelcome(to: .places) }
                    if accounts.offered, accounts.account == nil {
                        TextAction("I have an account", wide: true) { leaveWelcome(to: .login) }
                    }
                }
            }
                .rises(welcomeShown)
                .modifier(StickerBar())
        }
        .task(id: scenePhase == .active) { if scenePhase == .active { await enterWelcome() } }
    }

    private func enterWelcome() async {
        guard !sawWelcome, !crowdShown, !reduceMotion else {
            crowdShown = true
            welcomeShown = true
            perch.land(.idle)
            return
        }
        // The app is still growing out of its icon for the first moment, so wait until it can be seen.
        try? await Task.sleep(for: .milliseconds(450))
        await StickerEdge.finish()
        guard !Task.isCancelled else { return }
        crowdShown = true
        withAnimation(.poserRise.delay(0.35)) { welcomeShown = true }
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        perch.land(.land, .idle)
        try? await Task.sleep(for: .milliseconds(740))
        guard !Task.isCancelled else { return }
        touchdown += 1
        sawWelcome = true
    }

    private func leaveWelcome(to next: Intro) {
        guard intro == .welcome else { return }
        sawWelcome = true
        advance(to: next, with: Self.crowd.map(\.asset))
    }

    /// People already on screen fly to their spot on the next one, or off the side when they have none.
    private func advance(to next: Intro, with people: [ReferenceAsset]) {
        stepShown = false
        perch.fly(to: next.rawValue, animated: !reduceMotion)
        guard !reduceMotion else {
            withAnimation(.poserFade) { intro = next }
            return
        }
        let screen = UIScreen.main.bounds
        landed = false
        flights = people.compactMap { asset in
            guard let sticker = asset.sticker,
                  let from = next == .account ? pickSpot(asset) : frames["crowd-\(asset.assetName)"],
                  from.intersects(screen) else { return nil }
            return Flight(id: asset.assetName, image: sticker.image, from: from,
                          to: from.offsetBy(dx: (from.midX < screen.midX ? -1 : 1) * screen.width, dy: -60), fades: true)
        }
        intro = next
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            for index in flights.indices {
                let person = people.first { $0.assetName == flights[index].id }
                let spot = switch next {
                case .poses: pickSpot(person)
                case .login, .account: accountPeople.contains { $0.assetName == flights[index].id } ? frames["crowd-\(flights[index].id)"] : nil
                default: CGRect?.none
                }
                guard let spot else { continue }
                flights[index].to = spot
                flights[index].fades = false
            }
            landed = true
            try? await Task.sleep(for: .milliseconds(180))
            stepShown = true
            try? await Task.sleep(for: .milliseconds(850))
            flights = []
        }
    }

    private func isFlying(_ asset: ReferenceAsset) -> Bool { flights.contains { $0.id == asset.assetName } }

    private func welcomeCollage(scale: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(Self.crowd.enumerated()), id: \.element.asset.id) { index, person in
                if let sticker = person.asset.sticker {
                    StickerArt(image: sticker.image).scaledToFit()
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
            PerchSpot(page: Intro.welcome.rawValue, height: 136 * scale, perch: perch)
                .offset(x: 148 * scale, y: 498 * scale)
        }
        .frame(width: 390 * scale, height: 632 * scale, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func introHeader(_ title: String, _ text: String, skip: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                heading(title)
                Spacer()
                TextAction("Skip", action: skip)
            }
            Text(text)
                .font(.poser(17)).foregroundStyle(Color.poserSecondary)
                .contentTransition(.opacity)
        }
        .rises(stepShown)
    }

    private func introButton(_ title: String, shown: Bool, action: @escaping () -> Void) -> some View {
        FilledAction(title, action: action)
            .rises(shown)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
            .animation(reduceMotion ? .poserFade : .poserRise, value: shown)
            .modifier(StickerBar())
    }

    private var pickMark: some View {
        PickedMark()
            .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
    }

    private var placesIntro: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / 390, max(0.7, geometry.size.height / 660))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    introHeader("Where do you take photos?", "Pick as many as you like.") { leavePlaces(skipping: true) }
                    placeCrowd(width: geometry.size.width - 40, height: 236 * scale)
                        .padding(.top, 12)
                    let art = Self.places.filter { $0.art != nil }
                    let perRow = 2
                    VStack(spacing: 20) {
                        ForEach(Array(stride(from: 0, to: art.count, by: perRow)), id: \.self) { start in
                            HStack(spacing: 10) {
                                ForEach(art[start..<min(start + perRow, art.count)], id: \.id) { place in
                                    let index = art.firstIndex { $0.id == place.id } ?? 0
                                    placeButton(place.id, place.title, place.art ?? "", height: 84 * scale)
                                        .opacity(stepShown ? 1 : 0)
                                        .offset(y: stepShown || reduceMotion ? 0 : -44)
                                        .rotationEffect(.degrees(stepShown || reduceMotion ? 0 : index.isMultiple(of: 2) ? -12 : 12))
                                        .animation(reduceMotion ? nil : .poserHop.delay(0.1 + Double(index) * 0.09), value: stepShown)
                                        .frame(maxWidth: (geometry.size.width - 60) / CGFloat(perRow))
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.top, 26)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom) {
            introButton("Next", shown: !favoritePlaces.isEmpty) { leavePlaces(skipping: false) }
        }
        .animation(reduceMotion ? nil : .poserRise, value: stepShown)
        .onAppear {
            perch.fly(to: intro.rawValue, animated: false)
            if flights.isEmpty { stepShown = true }
        }
    }

    private func placeButton(_ id: String, _ title: String, _ art: String, height: CGFloat) -> some View {
        let picked = favoritePlaces.contains(id)
        return Button {
            touchdown += 1
            withAnimation(reduceMotion ? .poserFade : .poserHop) {
                pickedPlaces = (picked ? favoritePlaces.filter { $0 != id } : favoritePlaces + [id]).joined(separator: ",")
            }
        } label: {
            VStack(spacing: 8) {
                Image(art).resizable().scaledToFit()
                    .stickerShadow()
                    .frame(height: height)
                    .overlay(alignment: .bottomTrailing) { if picked { pickMark } }
                    .scaleEffect(picked && !reduceMotion ? 1.07 : 1, anchor: .bottom)
                    .rotationEffect(.degrees(picked && !reduceMotion ? -5 : 0))
                    .hops(16, when: picked)
                    .tracked("object-\(id)", in: frames)
                Text(title)
                    .font(.poser(17, picked ? .semibold : .medium))
                    .foregroundStyle(picked ? Color.poserLink : Color.poserSecondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.poser)
        .accessibilityLabel(title)
        .accessibilityAddTraits(picked ? [.isSelected] : [])
    }

    /// Someone from each picked place jumps out from behind its object, and the others make room for them.
    private func placeCrowd(width: CGFloat, height: CGFloat) -> some View {
        // In the order of the buttons, so nobody crosses over. The order they were tapped in decides where Poses opens.
        let people = Self.places.filter { favoritePlaces.contains($0.id) }.compactMap { place -> (place: String, asset: ReferenceAsset, image: UIImage, size: CGSize)? in
            guard let asset = Self.introPoses[place.id]?.first, let sticker = asset.sticker else { return nil }
            let aspect = sticker.image.size.width / sticker.image.size.height
            let tall = height * (aspect > 0.55 ? 0.84 : 1)
            return (place.id, asset, sticker.image, CGSize(width: tall * aspect, height: tall))
        }
        let pigeon = height * (people.isEmpty ? 0.46 : 0.38)
        let total = people.reduce(pigeon * 0.75) { $0 + $1.size.width }
        let gaps = CGFloat(max(people.count - 1, 0))
        let spacing = gaps == 0 ? 0 : min(-6, (width - total) / gaps)
        let left = (width - total - spacing * gaps) / 2
        return HStack(alignment: .bottom, spacing: 0) {
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(Array(people.enumerated()), id: \.element.asset.id) { index, person in
                    let middle = people[..<index].reduce(left + person.size.width / 2) { $0 + $1.size.width + spacing }
                    StickerArt(image: person.image, width: person.size.width)
                        .stickerShadow()
                        .frame(width: person.size.width, height: person.size.height)
                        .tracked("crowd-\(person.asset.assetName)", in: frames)
                        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(JumpFrom(start: jumpStart(person.place, to: middle))))
                }
            }
            PerchSpot(page: Intro.places.rawValue, height: pigeon, perch: perch, hopping: true)
        }
        .frame(width: width, height: height, alignment: .bottom)
        .tracked("crowd", in: frames)
        .accessibilityHidden(true)
    }

    private func jumpStart(_ place: String, to middle: CGFloat) -> CGSize {
        guard let crowd = frames["crowd"], let object = frames["object-\(place)"] else { return CGSize(width: 0, height: 60) }
        return CGSize(width: object.midX - crowd.minX - middle, height: object.maxY - crowd.maxY)
    }

    private func leavePlaces(skipping: Bool) {
        guard intro == .places else { return }
        let people = favoritePlaces.compactMap { Self.introPoses[$0]?.first }
        if skipping { pickedPlaces = "" }
        advance(to: .poses, with: people)
    }

    /// A row or more of poses for each picked place, or one row for every place.
    private var introChoices: [(id: String, title: String, art: String, poses: [ReferenceAsset])] {
        let ids = favoritePlaces.isEmpty ? Self.places.map(\.id) : favoritePlaces
        let count = switch favoritePlaces.count { case 1: 9; case 2: 6; default: 3 }
        return ids.compactMap { id in
            guard let place = Self.places.first(where: { $0.id == id }), let art = place.art, let poses = Self.introPoses[id] else { return nil }
            return (id, place.title, art, Array(poses.prefix(count)))
        }
    }

    private var posesIntro: some View {
        let columns = textSize.isAccessibilitySize ? 2 : 3
        return ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                introHeader("Tap poses you’d try", "They go in Saved.") { leavePoses([]) }
                ForEach(introChoices, id: \.id) { place in
                    VStack(alignment: .leading, spacing: 30) {
                        HStack(spacing: 10) {
                            Text(place.title).font(.poser(20, .semibold))
                                .accessibilityAddTraits(.isHeader)
                            Image(place.art).resizable().scaledToFit()
                                .frame(height: 34)
                                .rotationEffect(.degrees(-4))
                                .stickerShadow()
                                .accessibilityHidden(true)
                        }
                        .rises(stepShown)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .bottomTrailing) {
                            if place.id == introChoices.first?.id {
                                PerchSpot(page: Intro.poses.rawValue, height: 72, perch: perch).padding(.trailing, 10)
                            }
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 38) {
                            ForEach(place.poses) { poseChoice($0) }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 84)
        }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 60 } action: { _, scrolled in
            guard intro == .poses else { return }
            perch.fly(to: scrolled ? "low" : Intro.poses.rawValue, animated: !reduceMotion)
        }
        .overlay(alignment: .bottomTrailing) {
            PerchSpot(page: "low", height: 72, perch: perch).padding(.trailing, 30)
        }
        .safeAreaInset(edge: .bottom) {
            if !pickedPoses.isEmpty {
                introButton(pickedPoses.count == 1 ? "Save 1 pose" : "Save \(pickedPoses.count) poses", shown: true) {
                    leavePoses(introChoices.flatMap(\.poses).filter { pickedPoses.contains($0.assetName) })
                }
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .poserRise, value: stepShown)
        .onAppear {
            perch.fly(to: intro.rawValue, animated: false)
            if flights.isEmpty { stepShown = true }
        }
    }

    private func poseChoice(_ asset: ReferenceAsset) -> some View {
        let picked = pickedPoses.contains(asset.assetName)
        return Button {
            touchdown += 1
            withAnimation(reduceMotion ? .poserFade : .poserSlap) {
                if picked { pickedPoses.removeAll { $0 == asset.assetName } } else { pickedPoses.append(asset.assetName) }
            }
            if !picked { perch.snap() }
        } label: {
            Color.clear.aspectRatio(0.78, contentMode: .fit)
                .overlay {
                    if let image = asset.preview ?? asset.image { PopoutCard(image: image, asset: asset) }
                }
                .tracked("pick-\(asset.assetName)", in: frames)
                .overlay(alignment: .bottomTrailing) { if picked { pickMark.padding(6) } }
                .scaleEffect(picked && !reduceMotion ? 1.05 : 1)
                .rotationEffect(.degrees(picked && !reduceMotion ? -3 : 0))
                // Someone flying in lands on their own photo, so it waits for them.
                .opacity(stepShown ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.3).delay(isFlying(asset) ? 0.4 : 0.2), value: stepShown)
                .contentShape(Rectangle())
        }
        .buttonStyle(.poser)
        .accessibilityLabel(asset.title)
        .accessibilityAddTraits(picked ? [.isSelected] : [])
    }

    /// Where the person stands on their card.
    private func pickSpot(_ asset: ReferenceAsset?) -> CGRect? {
        guard let asset, let sticker = asset.sticker, let card = frames["pick-\(asset.assetName)"] else { return nil }
        let (scale, x, y) = PopoutCard.placement(sticker, in: card.size)
        return CGRect(x: card.minX + x + sticker.frame.minX * scale, y: card.minY + y + sticker.frame.minY * scale,
                      width: sticker.frame.width * scale, height: sticker.frame.height * scale)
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
            FilledAction("Continue") {
                Task {
                    _ = await AVCaptureDevice.requestAccess(for: .video)
                    proceed(next)
                    try? await Task.sleep(for: .milliseconds(600))
                    permission = nil
                    permissionShown = false
                }
            }
            .modifier(StickerBar())
        }
        .background(Color.poserPage.ignoresSafeArea())
    }

    private func showPermission(_ next: Launch) {
        withAnimation(.poserFade) { permission = next }
        withAnimation(reduceMotion ? .poserFade : .poserRise.delay(0.12)) { permissionShown = true }
    }

    /// Shots, saved poses and the profile stay.
    private func restartIntro() {
        pickedPlaces = ""
        suggested = ""
        openPlace = ""
        pickedPoses = []
        sawWelcome = false
        lastShoot = 0
        crowdShown = false
        welcomeShown = false
        stepShown = false
        flights = []
        perch = Perch()
        notice = nil
        intro = .welcome
    }

    private func leavePoses(_ picks: [ReferenceAsset]) {
        guard intro == .poses else { return }
        for pose in picks { bookmarks.setSaved(pose.assetName, true) }
        suggested = ReferenceCatalog.similar(to: picks).map { $0.pin }.joined(separator: ",")
        pickedPoses = picks.map(\.assetName)
        if accounts.offered, accounts.account == nil {
            advance(to: .account, with: accountPeople)
        } else {
            finishIntro(picks, from: pickSpot)
        }
    }

    /// The first few poses they picked, or people from their places when they skipped.
    private var accountPeople: [ReferenceAsset] {
        let picks = Self.introPoses.values.joined().filter { pickedPoses.contains($0.assetName) }
            .sorted { pickedPoses.firstIndex(of: $0.assetName) ?? 0 < pickedPoses.firstIndex(of: $1.assetName) ?? 0 }
        let local = favoritePlaces.compactMap { Self.introPoses[$0]?.first }
        return Array((!picks.isEmpty ? picks : !local.isEmpty ? local : Self.introAssets).filter { $0.sticker != nil }.prefix(3))
    }

    private var loginIntro: some View {
        AccountFlow(loggingIn: true, leaveTitle: "Cancel", shown: stepShown, page: Intro.login.rawValue, perch: perch) {
            stepShown = false
            perch.fly(to: Intro.welcome.rawValue, animated: !reduceMotion)
            withAnimation(.poserFade) { intro = .welcome }
        } onDone: { isNew in
            if isNew { advance(to: .places, with: []) } else { finishIntro([]) }
        } art: { accountCrowd(on: .login) }
            .modifier(IntroEntrance(shown: $stepShown, flying: !flights.isEmpty))
    }

    private var accountIntro: some View {
        AccountFlow(shown: stepShown, page: Intro.account.rawValue, perch: perch) {
            finishIntro(savedPicks) { frames["crowd-\($0.assetName)"] }
        } onDone: { _ in
            finishIntro(savedPicks)
        } art: { accountCrowd(on: .account) }
            .modifier(IntroEntrance(shown: $stepShown, flying: !flights.isEmpty))
    }

    private var savedPicks: [ReferenceAsset] { Self.introPoses.values.joined().filter { pickedPoses.contains($0.assetName) && bookmarks.isLiked($0.assetName) } }

    private func accountCrowd(on page: Intro) -> some View {
        let height: CGFloat = 270
        let people = accountPeople
        let width: CGFloat = switch people.count { case 1: 190; case 2: 140; default: 100 }
        return HStack(alignment: .bottom, spacing: -14) {
            ForEach(people) { asset in
                if let sticker = asset.sticker {
                    let fit = sticker.image.size.fitted(in: CGRect(x: 0, y: 0, width: width, height: height))
                    StickerArt(image: sticker.image, width: fit.width).stickerShadow()
                        .frame(width: fit.width, height: fit.height)
                        .tracked("crowd-\(asset.assetName)", in: frames)
                        .opacity(isFlying(asset) ? 0 : 1)
                }
            }
            PerchSpot(page: page.rawValue, height: 104, perch: perch)
        }
        .frame(height: height, alignment: .bottom)
        .opacity(stepShown ? 1 : 0)
        .accessibilityHidden(true)
    }

    private func finishIntro(_ picks: [ReferenceAsset], from spot: (ReferenceAsset) -> CGRect? = { _ in nil }) {
        guard intro != .complete else { return }
        openPlace = ""
        destination = .poses
        searching = false
        perch.leave(animated: !reduceMotion)
        if !picks.isEmpty {
            notice = Notice(title: picks.count == 1 ? "1 pose in Saved" : "\(picks.count) poses in Saved", actionTitle: "View") {
                placeID = "saved"
            }
        }
        guard !reduceMotion else {
            withAnimation(.poserFade) { intro = .complete }
            return
        }
        let screen = UIScreen.main.bounds
        landed = false
        flights = picks.compactMap { asset in
            guard let sticker = asset.sticker, let from = spot(asset), from.intersects(screen) else { return nil }
            return Flight(id: asset.assetName, image: sticker.image, from: from, to: from, fades: true)
        }
        intro = .complete
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            if let saved = frames["place-saved"] {
                for index in flights.indices {
                    let size = flights[index].from.size
                    flights[index].to = CGRect(x: saved.midX - size.width * 0.06, y: saved.midY - size.height * 0.06,
                                               width: size.width * 0.12, height: size.height * 0.12)
                }
            }
            landed = true
            try? await Task.sleep(for: .milliseconds(1000))
            flights = []
        }
    }

    private func retainedReference(_ id: String?) -> PoseChoice? {
        guard let id, let uuid = UUID(uuidString: id) else { return nil }
        if let pose = sharing.pose(uuid) { return sharing.choice(for: pose) }
        let item = (inspiration.items + inspiration.pending).first { $0.id == uuid }
        let image = ReferenceCatalog.asset(id: uuid).flatMap { $0.image ?? $0.preview }
            ?? item.flatMap { inspiration.image(for: $0) }
        return image.map { PoseChoice(id: uuid, image: $0, pair: item?.pair) }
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
        if authorized, handsOver, next.pose != nil {
            var first = next
            first.handsOver = true
            presentCamera(first)
        } else {
            presentCamera(next)
        }
    }

    private var handsOver: Bool { Self.startsNewShoot(after: lastShoot) && !Self.bypassIntro }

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
        if destination == .poses, !searching, let board {
            next.board = shoot(from: board)
            settled = Set(shoots.shots.map(\.id))
        }
        searchFocused = false
        shootCount = shoots.shots.count
        lastShot = nil
        handedOver = !next.handsOver && next.pose != nil && Self.cameraAllowed
        if handedOver { lastShoot = Date.now.timeIntervalSince1970 }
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
        cameraWarm = false
        cameraShown = false
        next.camera = CameraModel()
        if let pose = next.pose { PoseReadings.read(pose) }
        withoutSlide { launch = next }
    }

    private func camera(_ next: Launch, waiting: Bool = false) -> some View {
        ShootView(pose: next.pose, scanImage: next.scanImage, board: next.board, camera: next.camera, waiting: waiting, interruptions: cameraInterruptions, onBrowse: {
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
        settle()
        let count = shoots.shots.count - shootCount
        // Counted from closing, so a long shoot doesn't end with another hand over. Backing out of the hand over doesn't count.
        if handedOver || count > 0 { lastShoot = Date.now.timeIntervalSince1970 }
        guard count > 0, let lastShot else { return }
        notice = Notice(title: count == 1 ? "1 take in Shots" : "\(count) takes in Shots", actionTitle: "View") {
            openedShot = ShotLink(id: lastShot)
        }
        self.lastShot = nil
    }

    /// Lets the poses that were just shot move down the board, once the camera has shrunk back into its card.
    private func settle() {
        guard settled != nil else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard launch == nil, !opening else { return }
            withAnimation(reduceMotion ? .poserFade : .poserHop) { settled = nil }
        }
    }

    private func openQueuedLaunch() {
        guard let next = afterReview else { return }
        afterReview = nil
        if !Self.startsNewShoot(after: lastShoot), AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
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

    private var canImportShared: Bool {
        !sharedPhotos.isEmpty && !importBusy && !isOnboarding && !choosingPhotos && !showingReview && !showingProfile && !showingShared && !showingFriends
            && launch == nil && permission == nil && openedShot == nil && peeledShot == nil && reported == nil && sharer == nil
    }

    /// Screens where something could be half written stay open, and the import starts once they close.
    private func makeRoomForImport() {
        choosingPhotos = false
        openedShot = nil
        sharer = nil
        showingShared = false
        showingFriends = false
        if showingReview { closeReview() }
        if let launch {
            if launch.handsOver, !handedOver { withoutSlide { self.launch = nil } } else { cameraInterruptions += 1 }
        }
    }

    private func findShared() {
        guard !importBusy, let folder = SharedPhotos.folder else { return }
        sharedPhotos = SharedPhotos.waiting(in: folder)
        if !sharedPhotos.isEmpty { makeRoomForImport() }
    }

    private func importShared() {
        let files = sharedPhotos
        sharedPhotos = []
        // Now and not when the task starts, or opening Poser could find the same photos twice.
        importBusy = true
        showPoses()
        let reads = files.map { file in { try await Self.readFile(file) } }
        importing = Task { if reads.count == 1 { await openPhoto(reads[0]) } else { await importPhotos(reads) } }
    }

    /// The file is a copy made for Poser, so it goes once it has been read.
    private static func readFile(_ file: URL) async throws -> (Data, UIImage) {
        try await Task.detached(priority: .userInitiated) {
            defer { try? FileManager.default.removeItem(at: file) }
            let data = try Data(contentsOf: file)
            if let page = SharedPhotos.page(in: data) { return try await readLink(page) }
            guard let image = UIImage(data: data) else { throw InspirationStoreError.imageEncodingFailed }
            return (data, image)
        }.value
    }

    private static func readLink(_ page: URL) async throws -> (Data, UIImage) {
        guard let photo = await photo(at: page), let image = UIImage(data: photo) else { throw LinkFailed(page: page) }
        return (photo, image)
    }

    private struct LinkFailed: Error {
        let page: URL
    }

    /// The picture on the link's preview card, the same one Messages shows.
    @MainActor private static func photo(at link: URL) async -> Data? {
        var photo: Data?
        if UTType(filenameExtension: link.pathExtension)?.conforms(to: .image) == true {
            photo = try? await URLSession.shared.data(for: URLRequest(url: link, timeoutInterval: 15)).0
        } else {
            let provider = LPMetadataProvider()
            provider.timeout = 15
            // A deleted post leads to the site's front page, which has a picture too.
            guard let page = try? await provider.startFetchingMetadata(for: link), let url = page.url, url.pathComponents.count > 1,
                  SharedPhotos.appHidingPhotos(url) == nil, let picture = page.imageProvider else { return nil }
            photo = await withCheckedContinuation { done in
                _ = picture.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in done.resume(returning: data) }
            }
        }
        // Anything smaller is a thumbnail, too blurry to read a pose from.
        guard let photo, let size = UIImage(data: photo)?.size, max(size.width, size.height) >= 500 else { return nil }
        return photo
    }

    /// Opens on the photo right away and finds the pose there.
    private func openPhoto(replacing previous: Review? = nil, at earliest: ContinuousClock.Instant = .now,
                           _ load: @escaping () async throws -> (Data, UIImage)) async {
        importBusy = true
        progress = nil
        defer { if !Task.isCancelled { importBusy = false } }
        let generation = inspiration.clearGeneration
        let loading = Task {
            let (data, image) = try await load()
            return (data, image, await ImportInspection.crop(data))
        }
        if previous == nil {
            try? await Task.sleep(until: earliest, clock: .continuous)
            while UIWindow.isCovered, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
            guard !Task.isCancelled else { return }
        }
        let opened = Review(id: previous?.id ?? UUID(), item: previous?.item, quick: previous?.quick ?? true, stage: .loading)
        review = opened
        showingReview = true
        var left: Bool { Task.isCancelled || generation != inspiration.clearGeneration || review?.id != opened.id }
        do {
            let (data, image, crop) = try await loading.value
            guard !left else { return }
            review?.photo = crop ?? image
            review?.stage = .reading
            let found = try? await ImportInspection.inspect(image, crop: crop, includeStickers: true)
            guard !left else { return }
            let photo = found?.photo ?? image
            let item = try inspiration.add(photo, source: .photoLibrary, originalData: data, needsReview: true,
                                           replacing: previous?.item, sceneLabels: found?.sceneLabels)
            if found?.people.count == 1 { readAhead(item, photo) }
            placeID = "saved"
            poseAnchor = nil
            review?.item = item
            review?.inspect = found
            review?.photo = photo
            review?.stage = .read
        } catch {
            guard !left else { return }
            review?.stage = .failed((error as? LinkFailed)?.page)
        }
    }

    /// They show up in Saved at once, and are looked at there one by one.
    private func importPhotos(_ photos: [() async throws -> (Data, UIImage)]) async {
        importBusy = true
        defer {
            if !Task.isCancelled {
                importBusy = false
                progress = nil
            }
        }
        let generation = inspiration.clearGeneration
        let motion: Animation = reduceMotion ? .poserFade : .poserRise
        var left: Bool { Task.isCancelled || generation != inspiration.clearGeneration }
        var added: [(item: InspirationItem, image: UIImage, crop: UIImage?)] = []
        var failed = 0
        var failedLink = false
        progress = ImportProgress(total: photos.count)
        choseDuo = false
        placeID = "saved"
        poseAnchor = nil
        // Backwards, so the first one picked ends up on top.
        for read in photos.reversed() {
            do {
                let (data, image) = try await read()
                let crop = await ImportInspection.crop(data)
                guard !left else { return }
                try withAnimation(motion) {
                    let item = try inspiration.add(crop ?? image, source: .photoLibrary, originalData: data, needsReview: true)
                    added.insert((item, image, crop), at: 0)
                    progress?.waiting.insert(item.id, at: 0)
                }
            } catch {
                guard !left else { return }
                failed += 1
                progress?.done += 1
                if error is LinkFailed { failedLink = true }
            }
        }
        for index in added.indices {
            let (item, image, crop) = added[index]
            let found = try? await ImportInspection.inspect(image, crop: crop, includeStickers: false)
            guard !left else { return }
            // Nobody was in the crop, so the whole screenshot is what gets reviewed.
            if crop != nil, found?.usedCrop != true, let data = inspiration.originalData(for: item),
               let whole = try? inspiration.add(image, source: .photoLibrary, originalData: data, needsReview: true, replacing: item) {
                added[index].item = whole
            }
            let clear = found?.people.count == 1 && found?.people.first?.topHalf == false
            if clear, let photo = inspiration.image(for: item) {
                // Cut out first, so the person pops out the moment the pigeon moves on.
                _ = await StickerRenderer.sticker(from: photo)
                guard !left else { return }
                readAhead(item, photo)
            }
            withAnimation(motion) {
                _ = try? inspiration.setNeedsReview(!clear, for: added[index].item, sceneLabels: found?.sceneLabels)
                progress?.waiting.removeFirst()
                progress?.done += 1
            }
        }
        let ids = Set(added.map(\.item.id)), count = inspiration.items.filter { ids.contains($0.id) }.count
        if count > 0 {
            notice = Notice(title: count == 1 ? "1 pose added" : "\(count) poses added", actionTitle: "Undo") { try inspiration.remove(ids: ids) }
        }
        if failed > 0 {
            error = failedLink ? "That link’s photo didn’t load. Take a screenshot of the post and share that instead."
                : failed == 1 ? "One photo couldn’t be imported. Try choosing it again."
                : "\(failed) photos couldn’t be imported. Try choosing them again."
        }
    }

    /// So using the pose doesn't have to wait. One that can't be copied goes back to the photos that need a look.
    private func readAhead(_ item: InspirationItem, _ photo: UIImage) {
        Task { _ = await StickerRenderer.sticker(from: photo) }
        Task {
            guard await !hasModel(PoseChoice(id: item.id, image: photo)) else { return }
            _ = try? inspiration.setNeedsReview(true, for: item)
        }
    }

    private func readPhoto(_ item: PhotosPickerItem) async throws -> (Data, UIImage) {
        guard let data = try await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else { throw InspirationStoreError.imageEncodingFailed }
        return (data, image)
    }

    private func openNextReview() {
        guard let item = inspiration.pending.last else { return closeReview() }
        showingReview = true
        guard let photo = inspiration.image(for: item) else {
            review = Review(item: item, quick: false)
            return
        }
        let next = Review(item: item, photo: photo, quick: false, stage: .reading)
        review = next
        importBusy = true
        importing = Task {
            let found = try? await ImportInspection.inspect(photo, includeStickers: true)
            guard !Task.isCancelled else { return }
            importBusy = false
            guard review?.id == next.id else { return }
            review?.inspect = found
            review?.photo = found?.photo ?? photo
            review?.stage = .read
        }
    }

    private func hasModel(_ pose: PoseChoice) async -> Bool {
        let read = await PoseReadings.read(pose).value
        return read?.shotSpec.body != nil && (!pose.isDuo || read?.partner?.body != nil)
    }

    private func finishPhoto(_ review: Review, people: [ImportInspection.Person]) async {
        guard let person = people.first, let photo = review.photo else { return }
        guard let original = review.item else {
            afterReview = Launch(pose: PoseChoice(id: review.library[person.id].id, image: photo))
            closeReview()
            return
        }
        guard !importBusy, let result = review.inspect else { return }
        importBusy = true
        defer { importBusy = false }
        do {
            let pair = people.count == 2 ? result.pair(of: Set(people.map(\.id))) : nil
            var image = result.image(for: person), item = original
            if let pair {
                let kept = await result.together(people.map(\.id))
                // Whoever else is in the photo would only get in the way later.
                let isCrowded = result.people.count > 2 && kept != nil
                image = isCrowded ? kept?.photo ?? result.photo : result.photo
                item = try inspiration.add(image, source: .photoLibrary, originalData: inspiration.originalData(for: original),
                                           needsReview: true, replacing: original, subjectIsolated: isCrowded, pair: pair)
                if let sticker = kept?.sticker {
                    let photo = image
                    await Task.detached(priority: .userInitiated) { ImportedStickers.save(sticker, for: photo) }.value
                }
            } else if result.people.count > 1 {
                item = try inspiration.add(image, source: .photoLibrary, originalData: inspiration.originalData(for: original),
                                           needsReview: true, replacing: original, subjectIsolated: true)
            }
            let choice = PoseChoice(id: item.id, image: image, pair: pair)
            let found = await hasModel(choice)
            // Closed while it was being read, so it stays with the photos that need a look.
            guard self.review?.id == review.id else { return }
            guard found else {
                self.review = Review(item: item, inspect: result, photo: image, quick: review.quick, noModel: true)
                return
            }
            guard try inspiration.setNeedsReview(false, for: item) != nil else { return }
            choseDuo = pair != nil
            Task { _ = await StickerRenderer.sticker(from: image) }
            if review.quick {
                // The camera grows out of the new card in Saved.
                afterReview = Launch(pose: choice, source: item.id)
                if handsOver, Self.cameraAllowed {
                    backdrop = UIWindow.picture
                    // On its own, or it still slides along with the button's change.
                    Task { withoutSlide { closeReview() } }
                } else { closeReview() }
            } else { openNextReview() }
        } catch { self.error = error.message(or: "This pose couldn’t be saved. Try again.") }
    }

    /// Someone saved from a shared photo opens right away, because they were already picked.
    private func choosePerson(in photo: UIImage, from people: [ReferenceAsset]) {
        review = Review(item: nil, library: people, inspect: .library(people, in: photo), photo: photo, quick: true)
        showingReview = true
    }

    private func scanPhoto(_ review: Review) {
        resumeScan = review.photo
        retainedScan = review.item?.id.uuidString
        afterReview = Launch(scanImage: review.photo)
        closeReview()
    }

    private func closeReview() {
        if review?.stage == .loading || review?.stage == .reading {
            importing?.cancel()
            importBusy = false
        }
        showingReview = false
        closedReview = review
        review = nil
    }

    @ViewBuilder private var reviewScreen: some View {
        if let review = review ?? closedReview {
            PhotoImportScreen(review: review, importBusy: importBusy, replacement: $replacementPhotos,
                              onClose: closeReview, onAccept: { people in Task { await finishPhoto(review, people: people) } },
                              onScan: { scanPhoto(review) }, onRetry: { link in
                importing = Task { await openPhoto(replacing: review) { try await Self.readLink(link) } }
            }, onSkip: {
                do {
                    if let item = review.item { try inspiration.remove(item) }
                    if review.quick { closeReview() } else { openNextReview() }
                } catch { self.error = error.message(or: "This photo couldn’t be skipped. Try again.") }
            })
            .id(review.id)
            .foregroundStyle(Color.poserInk)
        }
    }

    private struct PhotoImportScreen: View {
        let review: Review
        let importBusy: Bool
        @Binding var replacement: [PhotosPickerItem]
        let onClose: () -> Void
        let onAccept: ([ImportInspection.Person]) -> Void
        let onScan: () -> Void
        let onRetry: (URL) -> Void
        let onSkip: () -> Void

        /// Who they tapped. Nil until then, so the suggestion shows.
        @State private var picked: Set<Int>?
        /// The two who are picked, cut out as one.
        @State private var pairing: (ids: [Int], sticker: Sticker)?
        @State private var textHeight: CGFloat = 27
        @State private var waitHeight: CGFloat = 27
        @State private var buttonsHeight: CGFloat = 108
        @State private var choosing = false
        /// When the pigeon started looking. Nil for a photo that was read before it got here.
        @State private var began: ContinuousClock.Instant?
        @State private var revealed = false
        @State private var looking = false
        /// Where on the page the pigeon looks, from 0 to 1.
        @State private var gaze = Self.middle
        @State private var onFace = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private static let middle = CGPoint(x: 0.51, y: 0.58)

        /// The photo's window on the page, and the whole photo inside it.
        private struct Layout {
            var box: CGRect
            var photo: CGRect
            /// A wide group photo is too short to fill the screen, so it sits in the middle instead.
            var isWide = false
            /// Turned into a card like the ones in Saved.
            var isCard = false
            var gap: CGFloat = 22
            var below: CGFloat = 22
            var isInset: Bool { isWide || isCard }
        }

        /// The answer is on the page, not just known.
        private var isShown: Bool { revealed || began == nil && review.stage == .read }
        private var people: [ImportInspection.Person] { review.noModel ? [] : review.inspect?.people ?? [] }
        /// A library photo already knows who can be copied together.
        private var allowsPairs: Bool { review.library.isEmpty && people.count > 1 }
        private var chosen: [ImportInspection.Person] {
            let biggest = people.max { $0.box.width * $0.box.height < $1.box.width * $1.box.height }.map { Set([$0.id]) } ?? []
            let ids = picked ?? (allowsPairs ? review.inspect?.suggested ?? [] : biggest)
            return people.filter { ids.contains($0.id) }
        }
        /// The only one who is picked.
        private var person: ImportInspection.Person? { chosen.count == 1 ? chosen.first : nil }
        private var isPair: Bool { chosen.count == 2 }
        private var together: Sticker? { isPair && pairing?.ids == chosen.map(\.id) ? pairing?.sticker : nil }
        /// Someone whose cutout failed can only be copied together with the other one.
        private var canSplit: Bool { chosen.allSatisfy { review.inspect?.stickers[$0.id] != nil } }
        /// The one person in someone's own photo, all of them in view.
        private var found: Sticker? {
            guard review.library.isEmpty, people.count == 1, let person, !person.topHalf else { return nil }
            return review.inspect?.stickers[person.id]
        }

        private func canJoin(_ id: Int) -> Bool {
            allowsPairs && chosen.contains { $0.id != id && review.inspect?.pair(of: [$0.id, id]) != nil }
        }

        private func tap(_ id: Int) {
            guard !importBusy, people.count > 1 else { return }
            if chosen.contains(where: { $0.id == id }) {
                if isPair, canSplit { picked = [id] }
            } else if let other = chosen.last(where: { review.inspect?.pair(of: [$0.id, id]) != nil }), allowsPairs {
                picked = [other.id, id]
            } else {
                picked = [id]
            }
        }

        var body: some View {
            GeometryReader { geometry in
                // Opened right after the photo picker, this screen can be told it has no safe area.
                let top = max(geometry.safeAreaInsets.top, UIWindow.topInset)
                let screen = CGSize(width: geometry.size.width,
                                    height: geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom)
                let end = result(on: screen, top: top)
                let layout = isShown ? end : waiting(on: screen)
                ScrollView {
                    VStack(spacing: 0) {
                        picture(layout, end: end)
                            .padding(.top, layout.box.minY)
                            // The pigeon and the head stand in front of the words.
                            .zIndex(1)
                        words
                            .padding(.top, layout.gap)
                            .padding(.bottom, layout.below)
                        buttons
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { buttonsHeight = $0 }
                            .padding(.bottom, 24)
                            .offset(y: isShown || reduceMotion ? 0 : 40)
                            .opacity(isShown ? 1 : 0)
                            .animation(reduceMotion ? .poserFade : .poserRise.delay(0.2), value: isShown)
                            .geometryGroup()
                            .allowsHitTesting(isShown)
                            .accessibilityHidden(!isShown)
                    }
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDisabled(!isShown)
                .ignoresSafeArea(edges: .vertical)
                .overlay(alignment: .topLeading) {
                    ReviewCircle("Close photo review", symbol: "close", overPhoto: review.photo != nil && !layout.isInset, action: onClose)
                        .environment(\.pagePaper, layout.isCard ? .blue : .plain)
                        .padding(.leading, 16)
                        .padding(.top, top - geometry.safeAreaInsets.top + 9)
                }
                .background((layout.isCard ? Color.poserField : .poserPage).ignoresSafeArea())
            }
            .photosPicker(isPresented: $choosing, selection: $replacement, maxSelectionCount: 1, matching: .images)
            .sensoryFeedback(.impact(weight: .medium), trigger: revealed) { _, now in now && !people.isEmpty }
            .task(id: review.stage, follow)
        }

        /// The photo as big as it gets, with one line under it.
        private func waiting(on screen: CGSize) -> Layout {
            let size = CGSize(width: screen.width, height: max(185, screen.height - waitHeight - 87))
            return Layout(box: CGRect(origin: .zero, size: size), photo: photoFrame(in: size, around: []), gap: 24)
        }

        private func result(on screen: CGSize, top: CGFloat) -> Layout {
            let room = max(185, screen.height - textHeight - buttonsHeight - 68)
            let free = room - top - 67
            // Big text leaves no room for a card.
            if let found, free > 240 {
                let height = min(free / 1.3, (screen.width - 108) * 4 / 3), size = CGSize(width: height * 3 / 4, height: height)
                let (scale, x, y) = PopoutCard.placement(found, in: size)
                let box = CGRect(origin: CGPoint(x: (screen.width - size.width) / 2, y: top + 67 + (free - height) / 2), size: size)
                let lift = max(0, (room - box.maxY - 18) / 2)
                return Layout(box: box, photo: CGRect(x: x, y: y, width: found.source.width * scale, height: found.source.height * scale),
                              isCard: true, gap: room + 22 - lift - box.maxY, below: 22 + lift)
            }
            let full = photoFrame(in: CGSize(width: screen.width, height: room), around: people)
            let isWide = full.height < room - 1
            let width = isWide ? screen.width - 40 : screen.width
            let above = isWide ? min(top + 67, room - 120) : 0
            let frame = isWide ? photoFrame(in: CGSize(width: width, height: room - above), around: people) : full
            let height = min(room - above, frame.height), spare = room - above - height
            return Layout(box: CGRect(x: (screen.width - width) / 2, y: above + spare / 2, width: width, height: height),
                          photo: frame, isWide: isWide, below: 22 + spare / 2)
        }

        private func follow() async {
            switch review.stage {
            case .loading, .reading:
                revealed = false
                looking = false
                onFace = false
                gaze = Self.middle
                picked = nil
                pairing = nil
                began = review.stage == .reading ? .now : nil
                if review.stage == .reading, !reduceMotion { await look() }
            case .failed:
                reveal()
            case .read:
                guard let began, !revealed else { return }
                // Long enough to see the pigeon look, even when the answer is quick.
                try? await Task.sleep(until: began + .milliseconds(1100), clock: .continuous)
                if looking, !chosen.isEmpty {
                    withAnimation(.poserRise) { onFace = true }
                    try? await Task.sleep(for: .milliseconds(400))
                }
                guard !Task.isCancelled else { return }
                reveal()
            }
        }

        private func reveal() {
            withAnimation(reduceMotion ? nil : .poserFly) { revealed = true }
            AccessibilityNotification.Announcement(title).post()
        }

        /// The moments the pigeon's eye moves in its clip, which takes 3.4 seconds.
        private func look() async {
            let far = CGPoint(x: 0.3, y: 0.46), near = CGPoint(x: 0.72, y: 0.38)
            let start = ContinuousClock.now
            for lap in 0... {
                for (time, spot, seconds) in [(0.4, far, 0.4), (1.2, near, 0.5), (2, Self.middle, 0.45)] {
                    try? await Task.sleep(until: start + .seconds(Double(lap) * 3.4 + time), clock: .continuous)
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeInOut(duration: seconds)) { gaze = spot }
                    if !looking { withAnimation(.poserRise) { looking = true } }
                }
            }
        }

        private var words: some View {
            ZStack(alignment: .top) {
                message
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
                    .scaleEffect(isShown || reduceMotion || found == nil ? 1 : 0.86)
                    .rises(isShown, by: reduceMotion ? 0 : 18)
                    .animation(reduceMotion ? .poserFade : .poserSlap.delay(0.14), value: isShown)
                    .geometryGroup()
                    .accessibilityHidden(!isShown)
                Text(review.stage == .loading ? "Getting your photo" : "Finding the pose")
                    .font(.poser(22, .semibold))
                    .contentTransition(.opacity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { waitHeight = $0 }
                    .opacity(isShown ? 0 : 1)
                    .animation(.easeOut(duration: 0.1), value: isShown)
                    .accessibilityHidden(isShown)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
        }

        private var message: some View {
            VStack(spacing: 6) {
                Text(title)
                    .font(found == nil ? .poser(22, .semibold) : .poser(36, .bold))
                    .tracking(found == nil ? 0 : -1)
                    .contentTransition(.opacity)
                    .accessibilityAddTraits(.isHeader)
                // Keeps its line while switching between people, so nothing moves.
                if let detail = detail ?? (allowsPairs || people.contains(where: \.topHalf) ? " " : nil) {
                    Text(detail)
                        .font(.poser(17))
                        .contentTransition(.opacity)
                        .foregroundStyle(Color.poserSecondary)
                }
            }
            // Only when they tap someone, or the title fades from what it said before the photo was read.
            .animation(picked == nil ? nil : .poserFade, value: chosen.map(\.id))
        }

        private var buttons: some View {
            VStack(spacing: 10) {
                if !chosen.isEmpty {
                    BusyAction(title: review.quick ? "Use this pose" : "Save this pose", busy: importBusy, ready: true) { onAccept(chosen) }
                    if !review.library.isEmpty {
                        EmptyView()
                    } else if review.quick {
                        replacementButton
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 0) {
                                replacementButton.fixedSize()
                                Spacer(minLength: 20)
                                skipButton.fixedSize()
                            }
                            .padding(.horizontal, 12)
                            VStack(spacing: 10) {
                                replacementButton
                                skipButton
                            }
                        }
                    }
                } else {
                    FilledAction("Choose another photo") { choosing = true }
                        .disabled(importBusy)
                    if case .failed(let link) = review.stage {
                        if let link { TextAction("Try again", wide: true) { onRetry(link) } }
                    } else if review.quick {
                        TextAction("Find poses for this place", wide: true, action: onScan)
                            .disabled(importBusy)
                    } else {
                        skipButton
                    }
                }
            }
            .padding(.horizontal, 20)
        }

        private var replacementButton: some View {
            TextAction("Choose another photo", wide: true) { choosing = true }
                .disabled(importBusy)
        }

        private var skipButton: some View {
            TextAction("Skip this one", wide: true, action: onSkip)
                .disabled(importBusy)
        }

        private var title: String {
            if case .failed = review.stage { return "That photo didn’t load" }
            if review.inspect == nil { return "Couldn’t check this photo" }
            if review.noModel { return "Couldn’t make a 3D model" }
            if people.isEmpty { return "Couldn’t spot a pose" }
            if isPair { return people.count == 2 ? "Got both of them" : "Copying these two" }
            if people.count > 1 { return allowsPairs && picked != nil ? "Just this one" : "Tap the person to copy" }
            return person?.topHalf == true ? "Only the top half is showing" : "Got the pose"
        }

        private var detail: String? {
            if case .failed(let link) = review.stage {
                return link == nil ? "Try choosing it again." : "Screenshot the post and share that instead."
            }
            if review.inspect == nil {
                return review.quick ? "Choose another photo or try a place scan." : "Choose another photo, or skip this one."
            }
            if review.noModel { return "This pose is a tricky one. A clearer photo with more of their body should work." }
            if people.isEmpty { return "Poser couldn’t find anyone to copy. Try a photo that shows more of the person." }
            if isPair, people.count > 2 { return "Tap anyone to change who you copy." }
            if isPair { return canSplit ? "Tap one to copy just them." : nil }
            if people.contains(where: { canJoin($0.id) }) { return people.count == 2 ? "Tap the other one to copy both." : "Tap someone else to copy both." }
            if person?.topHalf == true {
                return people.count > 1 ? "Only their head and arms are showing." : "You can still copy the head and arms."
            }
            return nil
        }

        /// Where the whole photo goes so it fills `room`, or as much of it as keeps everyone in view.
        private func photoFrame(in room: CGSize, around people: [ImportInspection.Person]) -> CGRect {
            let size = review.photo?.size ?? room
            let across = room.width / max(1, size.width), down = room.height / max(1, size.height)
            let found = people.dropFirst().reduce(people.first?.box) { $0?.union($1.box) }
            let focus = found?.insetBy(dx: -0.03, dy: -0.03) ?? CGRect(x: 0.5, y: 0.6, width: 0, height: 0)
            let fill = max(across, down)
            let scale = people.count > 1 ? max(across, min(fill, across / focus.width, down / focus.height)) : fill
            let width = size.width * scale, height = size.height * scale
            return CGRect(x: min(0, max(room.width - width, room.width / 2 - focus.midX * width)),
                          y: min(0, max(room.height - height, room.height / 2 - focus.midY * height)), width: width, height: height)
        }

        private func picture(_ layout: Layout, end: Layout) -> some View {
            let box = layout.box.size, frame = layout.photo
            let corners: CGFloat = layout.isInset ? 20 : 0, bottom: CGFloat = layout.isInset ? 20 : 30
            let shape = UnevenRoundedRectangle(topLeadingRadius: corners, bottomLeadingRadius: bottom,
                                               bottomTrailingRadius: bottom, topTrailingRadius: corners)
            // On a card the head comes out over the top.
            let reach = found.flatMap { layout.isCard ? PopoutCard.reach($0, in: box) : nil } ?? CGRect(origin: .zero, size: box)
            return ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    Color.poserBlank
                    if let photo = review.photo {
                        Image(uiImage: photo).resizable()
                            .frame(width: frame.width, height: frame.height)
                            .offset(x: frame.minX, y: frame.minY)
                            .accessibilityLabel(review.library.isEmpty ? "Imported photo" : "Photo")
                            .transition(.opacity)
                        if isShown, !people.isEmpty, !layout.isCard { Color.black.opacity(0.5) }
                    }
                }
                .animation(.poserFade, value: review.photo == nil)
                .frame(width: box.width, height: box.height, alignment: .topLeading)
                .clipShape(shape)
                // The part that is cut off would still catch taps meant for the buttons.
                .allowsHitTesting(false)
                figures(frame, drawn: end.photo.width)
                    .offset(x: frame.minX, y: frame.minY)
                    .frame(width: box.width, height: box.height, alignment: .topLeading)
                    .mask { shape.frame(width: reach.width, height: reach.height).position(x: reach.midX, y: reach.midY) }
                    // Snaps on, or it would look like the white edge is fading in.
                    .animation(.easeOut(duration: 0.08)) { $0.opacity(isShown ? 1 : 0) }
                    .allowsHitTesting(isShown)
                    .accessibilityHidden(!isShown)
                glass(box, frame)
            }
            .frame(width: box.width, height: box.height)
            .rotationEffect(.degrees(layout.isCard ? -2.5 : 0))
            .overlay { pigeon(box, onCard: layout.isCard) }
        }

        /// What the pigeon sees through its magnifying glass.
        @ViewBuilder private func glass(_ box: CGSize, _ frame: CGRect) -> some View {
            if looking, !isShown, let photo = review.photo {
                let zoom: CGFloat = 1.25, size: CGFloat = 104
                let face = chosen.first.map { $0.body?.head ?? CGPoint(x: $0.box.midX, y: $0.box.minY + $0.box.height * 0.1) }
                let spot = onFace ? face.map { CGPoint(x: frame.minX + $0.x * frame.width, y: frame.minY + $0.y * frame.height) } : nil
                let x = spot?.x ?? gaze.x * box.width, y = spot?.y ?? gaze.y * box.height
                Image(uiImage: photo).resizable()
                    .frame(width: frame.width * zoom, height: frame.height * zoom)
                    .offset(x: size / 2 - (x - frame.minX) * zoom, y: size / 2 - (y - frame.minY) * zoom)
                    .frame(width: size, height: size, alignment: .topLeading)
                    .clipShape(Circle())
                    .overlay { Circle().strokeBorder(.white, lineWidth: 3) }
                    .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                    .position(x: x, y: y)
                    .transition(.asymmetric(insertion: .scale(scale: 0.8).combined(with: .opacity), removal: .opacity.animation(.easeOut(duration: 0.07))))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }

        /// Looks for the pose, then waves from the card, or looks lost when there is nothing to copy.
        @ViewBuilder private func pigeon(_ box: CGSize, onCard: Bool) -> some View {
            if !review.library.isEmpty {
                EmptyView()
            } else if review.photo == nil {
                PigeonView(.blank, height: 190)
                    .position(x: box.width / 2, y: box.height + 5 - 95)
                    .transition(.opacity.animation(.easeOut(duration: 0.1)))
            } else if !isShown || onCard || people.isEmpty {
                let pecks = isShown && people.isEmpty && (review.noModel || review.inspect == nil)
                let height: CGFloat = pecks ? 120 : 150
                PigeonView(!isShown ? [.check] : onCard ? [.wave, .wave, .idle] : pecks ? [.peck] : [.look], height: height, turn: isShown ? 1 : 0)
                    // Faces the photo.
                    .scaleEffect(x: -1)
                    .arrives(after: 0.3)
                    .hops(onCard ? 70 : 0, when: isShown)
                    .position(x: onCard ? box.width - 18 : pecks ? box.width / 2 : box.width - 80, y: box.height + (onCard ? 18 : 5) - height / 2)
                    .transition(.opacity.animation(.easeOut(duration: 0.1)))
                    .allowsHitTesting(false)
            }
        }

        private func figures(_ frame: CGRect, drawn: CGFloat) -> some View {
            ZStack(alignment: .topLeading) {
                ForEach(people) { found in
                    let chosen = chosen.contains { $0.id == found.id }
                    let width = found.box.width * frame.width, height = found.box.height * frame.height
                    figure(found, chosen: chosen, covered: chosen && together != nil, frame: frame, drawn: drawn)
                        .frame(width: width, height: height)
                        .accessibilityHidden(true)
                        // The picture inside can be as big as the whole photo, and VoiceOver would outline all of it.
                        .overlay {
                            Color.clear
                                .accessibilityElement()
                                .accessibilityLabel("Person \(found.id + 1)")
                                .accessibilityAddTraits(people.count == 1 ? [] : chosen ? [.isButton, .isSelected] : .isButton)
                                .accessibilityAction { tap(found.id) }
                        }
                        .position(x: found.box.midX * frame.width, y: found.box.midY * frame.height)
                        .zIndex(chosen ? 1 : 0)
                }
                if let together {
                    let scale = frame.width / together.source.width, place = together.frame
                    StickerArt(image: together.image, width: place.width * drawn / together.source.width)
                        .frame(width: place.width * scale, height: place.height * scale)
                        .stickerShadow()
                        .position(x: place.midX * scale, y: place.midY * scale)
                        .id(pairing?.ids)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                        .zIndex(2)
                }
            }
            // Two cutouts next to each other would have a white line where they touch.
            .task(id: chosen.map(\.id)) {
                let ids = chosen.map(\.id)
                guard isPair, pairing?.ids != ids, let made = await review.inspect?.together(ids)?.sticker, !Task.isCancelled else { return }
                withAnimation(.poserFade) { pairing = (ids, made) }
            }
            .frame(width: frame.width, height: frame.height)
            .contentShape(Rectangle())
            .onTapGesture { place in
                let point = CGPoint(x: place.x / frame.width, y: place.y / frame.height)
                // Boxes of people who touch overlap, so the tap goes to whoever it is most in the middle of.
                func miss(_ box: CGRect) -> CGFloat { hypot((point.x - box.midX) / box.width, (point.y - box.midY) / box.height) }
                guard let near = people.min(by: { miss($0.box) < miss($1.box) }), miss(near.box) < 0.8 else { return }
                tap(near.id)
            }
            .animation(reduceMotion ? .poserFade : .poserSlap, value: chosen.map(\.id))
            .sensoryFeedback(.selection, trigger: picked)
        }

        /// The picked person is a sticker. Someone who couldn't be cut out stays lit, fading into the dimmed photo.
        @ViewBuilder private func figure(_ found: ImportInspection.Person, chosen: Bool, covered: Bool, frame: CGRect, drawn: CGFloat) -> some View {
            let width = found.box.width * frame.width
            if let sticker = review.inspect?.stickers[found.id] {
                let scale = frame.width / sticker.source.width, place = sticker.frame
                // Its edge is drawn for the size it ends up at.
                StickerArt(image: sticker.image, width: place.width * drawn / sticker.source.width)
                    .frame(width: place.width * scale, height: place.height * scale)
                    .stickerShadow()
                    .pops(when: isShown)
                    .offset(x: place.midX * scale - found.box.midX * frame.width, y: place.midY * scale - found.box.midY * frame.height)
                    .scaleEffect(chosen || reduceMotion ? 1 : 0.94)
                    .opacity(chosen && !covered ? 1 : 0)
                    // Stays until the shared cutout has faded in over it, and is back before that one fades out.
                    .animation(covered ? .poserFade.delay(0.2) : nil, value: covered)
            } else {
                let height = found.box.height * frame.height, soft = min(width, height) * 0.12
                Image(uiImage: review.photo ?? UIImage()).resizable()
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.width * (0.5 - found.box.midX), y: frame.height * (0.5 - found.box.midY))
                    .frame(width: width + soft * 4, height: height + soft * 4)
                    .mask { RoundedRectangle(cornerRadius: width * 0.4).padding(soft * 1.5).blur(radius: soft) }
                    .opacity(chosen && !covered ? 1 : 0)
                    .animation(covered ? .poserFade.delay(0.2) : nil, value: covered)
            }
        }
    }
}

private struct IntroEntrance: ViewModifier {
    @Binding var shown: Bool
    let flying: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .animation(reduceMotion ? nil : .poserRise, value: shown)
            .onAppear { if !flying { shown = true } }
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
    /// What is on the screen right now.
    static var picture: UIImage? {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        guard let window = windows.first else { return nil }
        return UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
    }

    static var isCovered: Bool {
        UIApplication.shared.connectedScenes.contains { ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController != nil }
    }

    static var topInset: CGFloat {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.safeAreaInsets.top }.max() ?? 0
    }
}
