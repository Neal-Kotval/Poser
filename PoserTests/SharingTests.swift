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
        XCTAssertFalse(store.submissions.contains { $0.status == .waiting })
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

    private func body(at x: Double, scale: Double = 0.3) throws -> Body3D {
        let joints = [(-0.1, 0.3), (0.1, 0.3), (-0.15, 0.4), (0.15, 0.4), (-0.15, 0.5), (0.15, 0.5), (-0.07, 0.55), (0.07, 0.55),
                      (-0.07, 0.7), (0.07, 0.7), (-0.07, 0.85), (0.07, 0.85)]
        return try XCTUnwrap(Body3D(values: joints.flatMap { [x + $0.0, $0.1, 0] } + [x, 0.2, 0, scale]))
    }

    private func found(_ bodies: [Body3D?]) -> ImportInspection {
        let people = bodies.enumerated().map { ImportInspection.Person(id: $0.offset, box: CGRect(x: 0.4 * Double($0.offset), y: 0.1, width: 0.3, height: 0.8), topHalf: false, body: $0.element) }
        return ImportInspection(photo: picture, people: people, selections: [:], stickers: [:])
    }

    func testADuoTakeIsSharedAsWhoIsReallyInIt() throws {
        let left = try body(at: 0.2), right = try body(at: 0.7)
        XCTAssertEqual(ShareReading.both(in: found([right, left])), [left, right])
        XCTAssertNil(ShareReading.both(in: found([left])))
        XCTAssertTrue(ShareReading.isAlone(found([left])), "the other one left, so it is a solo pose")
        XCTAssertNil(ShareReading.both(in: found([left, nil])))
        XCTAssertFalse(ShareReading.isAlone(found([left, nil])), "someone is there but can't be read")
        XCTAssertFalse(ShareReading.isAlone(found([])))
    }

    func testBothBodiesArriveWithASharedDuoPose() async throws {
        let store = try await open(DemoSharing(delay: .zero, review: .milliseconds(20)))
        let pair = [try body(at: 0.2), try body(at: 0.7)]
        try await store.send(picture, place: "grass", showingName: true, pair: pair)
        try await wait { store.decided != nil }
        store.arrive()
        let pose = try XCTUnwrap(store.poses.first { $0.id == store.submissions[0].id })
        XCTAssertEqual(pose.duo, .tall)
        XCTAssertNil(store.choice(for: pose), "not downloaded yet")
        await store.load(pose.id)
        XCTAssertEqual(store.choice(for: pose)?.pair?.map(\.libraryValues), pair.map(\.libraryValues))
        XCTAssertEqual(PairShape(pair, in: CGSize(width: 1600, height: 900)), .wide)
    }

    func testBrokenBodiesFromAnotherPhoneAreTurnedDown() throws {
        let good = try body(at: 0.2).libraryValues
        var far = good
        far[0] = 1e9
        for values in [[good], [good, []], [good, far], [good, good, good]] {
            XCTAssertNil(SharedPair.bodies(in: try JSONEncoder().encode(values)))
        }
        XCTAssertNil(SharedPair.bodies(in: Data("x".utf8)))
        XCTAssertLessThan(try SharedPair.data(from: [try body(at: 0.2), try body(at: 0.7)]).count, 4000, "the limit in firestore.rules")
    }

    func testSomeoneHearsWhenTheirPoseIsHidden() async throws {
        let store = try await open(DemoSharing(delay: .zero, review: .milliseconds(20)))
        try await store.send(picture, place: "cafe", showingName: true)
        try await wait { store.decided?.status == .live }
        store.decided = nil
        store.arrive()
        let pose = try XCTUnwrap(store.poses.first { $0.id == store.submissions[0].id })
        try await store.report(PoseReport(reason: .inPhoto, sharer: pose.sharer, pose: pose.id))
        try await wait { store.decided?.status == .hidden }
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
