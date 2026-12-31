import ImageIO
import XCTest
@testable import Poser

@MainActor
final class SharingTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private var folder: URL!

    override func setUp() {
        suite = UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func open(_ service: SharingService?, username: String? = "sam", finding kind: ContentFilter.Kind? = nil) async throws -> SharingStore {
        let store = SharingStore(service: service, defaults: defaults, folder: folder, check: { _ in kind })
        store.username = { username }
        store.open("account")
        if service != nil { try await wait { store.on } }
        return store
    }

    private func wait(_ ready: () -> Bool) async throws {
        for _ in 0..<200 where !ready() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(ready())
    }

    private var picture: UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 900, height: 1200)).image { UIColor.orange.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 900, height: 1200)) }
    }

    func testNothingShowsWhileSharingIsOff() async throws {
        let store = try await open(nil)
        XCTAssertFalse(store.on)
        XCTAssertTrue(store.poses.isEmpty)
    }

    func testOnlyAdultsCanShare() {
        XCTAssertEqual(AgeAnswer(from: 18, to: nil), .adult)
        XCTAssertEqual(AgeAnswer(from: nil, to: 17), .under18)
        XCTAssertEqual(AgeAnswer(from: 13, to: 17), .under18)
        XCTAssertEqual(AgeAnswer(from: nil, to: nil), .unknown)
        XCTAssertNil(AgeAnswer.adult.problem)
        XCTAssertNotNil(AgeAnswer.under18.problem)
        XCTAssertNotNil(AgeAnswer.declined.problem)
    }

    /// New poses wait for the next visit and removed ones go right away.
    func testAPoseWaitsForACheckThenSaysItIsIn() async throws {
        let store = try await open(DemoSharing(delay: .zero, review: .milliseconds(150)))
        try await wait { !store.poses.isEmpty }
        let before = store.poses.count
        try await store.send(picture, place: "grass", showingName: false)
        try await wait { store.submissions.first?.status == .waiting }
        XCTAssertNil(store.submissions[0].username)
        XCTAssertEqual(store.poses.count, before)
        try await wait { store.decided?.status == .live }
        XCTAssertEqual(store.poses.count, before, "new poses wait, so the page doesn't move")
        store.arrive()
        XCTAssertEqual(store.poses.count, before + 1)
        try await store.remove(store.submissions[0].id)
        try await wait { store.poses.count == before }
    }

    func testABlockedPhotoIsNeverSent() async throws {
        let store = try await open(DemoSharing(delay: .zero), finding: .hate)
        do {
            try await store.send(picture, place: "grass", showingName: false)
            XCTFail("it was sent")
        } catch { XCTAssertEqual(error as? SharingError, .blocked(.hate)) }
        XCTAssertTrue(store.submissions.isEmpty)
    }

    func testOnlyClearCasesAreBlocked() {
        XCTAssertNil(ContentFilter.Scores().blocked)
        XCTAssertEqual(ContentFilter.Scores(explicit: 0.95, nude: 0.6, art: 0.1).blocked, .nudity)
        XCTAssertNil(ContentFilter.Scores(explicit: 0.95, nude: 0.3, art: 0.6).blocked, "nude paintings and statues are allowed")
        XCTAssertNil(ContentFilter.Scores(explicit: 0.95, nude: 0.1).blocked, "both models have to agree")
        XCTAssertNil(ContentFilter.Scores(explicit: 0.5, nude: 0.8).blocked, "both models have to agree")
        XCTAssertEqual(ContentFilter.Scores(hate: 0.8).blocked, .hate)
        XCTAssertEqual(ContentFilter.Scores(violence: 0.9).blocked, .violence)
    }

    /// Runs the real model on photos everyone agrees are fine.
    func testTheModelLetsLibraryPhotosThrough() throws {
        let model = try ContentFilter.load()
        for asset in ReferenceCatalog.items.prefix(12) {
            let scores = try ContentFilter.scores(for: XCTUnwrap(asset.image), with: model)
            XCTAssertNil(scores.blocked, "\(asset.assetName) \(scores)")
            XCTAssertGreaterThan(scores.nude + scores.art + scores.hate + scores.violence + scores.explicit, 0)
        }
    }

    func testReportingHidesAPoseAndBlockingHidesAPerson() async throws {
        let store = try await open(DemoSharing(delay: .zero))
        try await wait { !store.poses.isEmpty }
        let theo = try XCTUnwrap(store.poses.first { $0.username == "theo" }), mia = try XCTUnwrap(store.poses.first { $0.username == "mia" })
        try await store.report(PoseReport(reason: .other, sharer: theo.sharer, pose: theo.id))
        XCTAssertNil(store.pose(theo.id))
        store.block(mia.sharer)
        XCTAssertFalse(store.poses.contains { $0.author == mia.author })

        let again = try await open(DemoSharing(delay: .zero))
        try await wait { !again.poses.isEmpty }
        XCTAssertNil(again.pose(theo.id))
        XCTAssertNil(again.pose(mia.id))
        again.unblock(mia.sharer)
        XCTAssertNotNil(again.pose(mia.id))
    }

    func testANewUsernameReplacesTheOldOneOnTheirPoses() async throws {
        let service = DemoSharing(delay: .zero, review: .milliseconds(20))
        let store = try await open(service)
        try await store.send(picture, place: "cafe", showingName: true)
        try await wait { store.decided != nil }
        store.username = { "samuel" }
        await store.fixNames()
        store.arrive()
        try await wait { store.poses.contains { $0.username == "samuel" } }
        XCTAssertFalse(store.poses.contains { $0.username == "sam" })
    }

    func testTheSentPhotoSaysNothingAboutWhereItWasTaken() throws {
        let data = try SharedPhoto.data(from: picture)
        XCTAssertLessThan(data.count, SharedPhoto.limit)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let details = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        XCTAssertNil(details[kCGImagePropertyGPSDictionary])
        XCTAssertNil((details[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal])
    }

    func testThePlaceIsGuessedFromThePoseThatWasCopied() {
        for (id, title) in SharedPlace.all {
            let asset = ReferenceCatalog.items.first { ReferenceCatalog.placeSettings[title]?.contains($0.setting ?? "") == true }
            XCTAssertEqual(SharedPlace.guess(from: asset?.id, shared: []), id)
        }
        XCTAssertNil(SharedPlace.guess(from: UUID(), shared: []))
    }

    func testReportNumbersFitTheRulesInFirestore() {
        for _ in 0..<50 {
            let id = PoseReport(reason: .other, sharer: Sharer(author: "a", username: nil)).id
            XCTAssertNotNil(id.wholeMatch(of: /[A-Z0-9]{8}/))
        }
    }
}
