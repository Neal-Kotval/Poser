import XCTest
@testable import Poser

@MainActor
final class FriendTests: XCTestCase {
    private let suite = UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func open(_ service: DemoFriends? = nil, finding kind: ContentFilter.Kind? = nil) async throws -> FriendStore {
        let store = FriendStore(service: service ?? DemoFriends(delay: .zero, answer: .milliseconds(300)), defaults: defaults, check: { _ in kind })
        store.open("account")
        try await wait { !store.all.isEmpty && !store.received.isEmpty }
        return store
    }

    private func wait(_ ready: () -> Bool) async throws {
        for _ in 0..<200 where !ready() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(ready())
    }

    private var picture: UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 90, height: 120)).image { UIColor.orange.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 90, height: 120)) }
    }

    private func failure(_ work: () async throws -> Void) async -> FriendError? {
        do { try await work(); return nil } catch { return error as? FriendError }
    }

    func testFriendsHaveToSayYes() async throws {
        let store = try await open()
        try await store.add("lee", as: "sam")
        try await wait { store.all.first { $0.id == "lee" }?.state == .asked }
        XCTAssertFalse(store.friends.contains { $0.id == "lee" })
        try await wait { store.friends.contains { $0.id == "lee" } }
        guard case .nobody? = await failure({ try await store.add("nobody", as: "sam") }) else { return XCTFail() }
        guard case .yourself? = await failure({ try await store.add("sam", as: "sam") }) else { return XCTFail() }
        guard case .already? = await failure({ try await store.add("mia", as: "sam") }) else { return XCTFail() }
    }

    func testAskingSomeoneWhoAskedYouSaysYes() async throws {
        let store = try await open()
        XCTAssertEqual(store.asking.map(\.id), ["theo"])
        try await store.add("theo", as: "sam")
        try await wait { store.friends.contains { $0.id == "theo" } }
    }

    func testAPhotoGoesToOneFriendAndABlockedOneNowhere() async throws {
        let store = try await open()
        try await store.send(picture, to: store.friends[0])
        try await wait { store.sent.map(\.to) == ["mia"] }

        let strict = try await open(finding: .nudity)
        do {
            try await strict.send(picture, to: strict.friends[0])
            XCTFail("it was sent")
        } catch { XCTAssertEqual(error as? SharingError, .blocked(.nudity)) }
        XCTAssertTrue(strict.sent.isEmpty)
    }

    func testEndingAFriendshipDeletesTheirPhotos() async throws {
        for blocking in [true, false] {
            let store = try await open(), mia = store.friends[0]
            try await store.send(picture, to: mia)
            try await wait { !store.sent.isEmpty }
            if blocking { try await store.block(mia) } else { try await store.forget(mia) }
            try await wait { store.sent.isEmpty && store.received.isEmpty }
            try await wait { store.all.first { $0.id == "mia" }?.state == (blocking ? .blocked : nil) }
        }
    }

    func testReportingTakesThePhotoAway() async throws {
        let service = DemoFriends(delay: .zero), store = try await open(service)
        let photo = store.received[0]
        _ = try await store.report(photo, for: .sexual)
        XCTAssertEqual(service.reports.map(\.0), [photo])
        try await wait { store.received.isEmpty }
    }

    func testNewsIsToldOnce() async throws {
        let store = try await open()
        try await wait { store.news != nil }
        let again = try await open()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(again.news)
    }

    func testLoggingOutForgetsEverything() async throws {
        let store = try await open()
        store.open(nil)
        XCTAssertTrue(store.all.isEmpty && store.received.isEmpty && store.sent.isEmpty)
    }

    func testFriendsAreReadFromFirestore() {
        let asked: [String: Any] = ["members": ["a", "b"], "from": "a", "names": ["a": "ann", "b": "bo"], "status": "asked"]
        XCTAssertEqual(FirebaseSharing.friend("a_b", asked, of: "a"), Friend(id: "b", username: "bo", state: .asked))
        XCTAssertEqual(FirebaseSharing.friend("a_b", asked, of: "b"), Friend(id: "a", username: "ann", state: .asking))
        let blocked = asked.merging(["members": ["b"], "from": "b", "status": "blocked"]) { $1 }
        XCTAssertEqual(FirebaseSharing.friend("a_b", blocked, of: "b"), Friend(id: "a", username: "ann", state: .blocked))
        XCTAssertNil(FirebaseSharing.friend("a_b", asked.merging(["status": "x"]) { $1 }, of: "a"))
    }
}
