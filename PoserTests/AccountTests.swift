import FirebaseAuth
import XCTest
@testable import Poser

@MainActor
final class AccountTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func open() -> AccountStore { AccountStore(service: DemoAccounts(defaults: defaults, delay: .zero)) }

    func testUsernamesKeepOnlyWhatIsAllowed() {
        XCTAssertEqual(Username.clean("@Sam Lee_07!é"), "samlee_07")
        XCTAssertEqual(Username.clean(String(repeating: "a", count: 40)).count, Username.longest)
        XCTAssertFalse(UsernameField.allows("ab", .idle))
        XCTAssertFalse(UsernameField.allows("abc", .taken))
        XCTAssertTrue(UsernameField.allows("abc", .checking))
    }

    func testPasswordsFollowTheRulesFirebaseChecks() {
        XCTAssertEqual(Password.missing("").count, 3)
        XCTAssertEqual(Password.missing("Lattes!"), ["at least 8 characters"])
        XCTAssertEqual(Password.missing("lattes!!"), ["an uppercase letter"])
        XCTAssertEqual(Password.missing("Élattes!"), ["an uppercase letter"], "Firebase may only count A to Z")
        XCTAssertEqual(Password.missing("Lattes+= 1"), ["a special character (like ! or ?)"], "Firebase doesn't count these")
        for character in Password.special { XCTAssertEqual(Password.missing("Lattesss\(character)"), []) }
        XCTAssertEqual(Password.special.count, 30)
    }

    func testStrengthNeedsMoreThanTheRules() {
        XCTAssertEqual(Password.strength(""), .empty)
        XCTAssertEqual(Password.strength("averylongpasswordwithoutrules"), .weak)
        XCTAssertEqual(Password.strength("Lattes!!"), .good)
        XCTAssertEqual(Password.strength("Aaaaaaaaaaaa!"), .good)
        XCTAssertEqual(Password.strength("Password!1234"), .good)
        XCTAssertEqual(Password.strength("Lattes!onmonday"), .strong)
        XCTAssertEqual(Password.strength("jyzXuv-7nykwo-tivvam"), .strong, "what iOS suggests")
    }

    func testBarsOnlyFillAsFarAsThePasswordHasEarned() {
        XCTAssertEqual(Password.progress(""), 0)
        XCTAssertEqual(Password.progress("latt"), 0.5)
        XCTAssertEqual(Password.progress("averylongpasswordwithoutrules"), 1)
        XCTAssertEqual(Password.progress("Lattes!!"), 2)
        XCTAssertEqual(Password.progress("Password!123456789"), 2.75, "long, but easy to guess")
        XCTAssertEqual(Password.progress("Lattes!onmonday"), 3)
    }

    func testWithoutAServiceAccountsAreHidden() async {
        let store = AccountStore(service: nil)
        XCTAssertFalse(store.offered)
        XCTAssertNil(store.account)
        do {
            _ = try await store.signIn(with: .apple)
            XCTFail("There is nothing to sign in to")
        } catch { XCTAssertNil(store.account) }
    }

    func testNewAccountPicksAUsernameAndComesBackAfterSigningOut() async throws {
        let store = open()
        let new = try await store.signUp(email: "a@b.co", password: "longenough")
        XCTAssertNil(new.username)
        try await store.save(name: "Sam", username: "sam_07")
        XCTAssertEqual(open().account?.username, "sam_07")

        try await store.signOut()
        XCTAssertNil(store.account)
        XCTAssertNil(open().account)
        let back = try await store.logIn(email: "a@b.co", password: "longenough")
        XCTAssertEqual(back.username, "sam_07")
        XCTAssertEqual(back.name, "Sam")
    }

    func testFailuresLeaveTheAccountAlone() async throws {
        let store = open()
        _ = try await store.signIn(with: .google)
        try await store.save(name: "Sam", username: "sam_07")
        do {
            try await store.save(name: "Sam", username: "poser")
            XCTFail("That username is taken")
        } catch { XCTAssertEqual(error as? AccountError, .usernameTaken) }
        XCTAssertEqual(store.account?.username, "sam_07")

        try await store.deleteAccount()
        XCTAssertNil(store.account)
        XCTAssertNil(open().account)
    }

    func testClosingTheSignInSheetSaysNothing() {
        XCTAssertNil(AccountError.message(for: AccountError.cancelled))
        XCTAssertNotNil(AccountError.message(for: URLError(.badURL)))
    }

    func testFirebaseFailuresBecomeOnesTheScreensExplain() {
        func from(_ code: AuthErrorCode) -> AccountError { FirebaseAccounts.translate(NSError(domain: AuthErrorDomain, code: code.rawValue)) }
        XCTAssertEqual(from(.invalidCredential), .wrongLogin)
        XCTAssertEqual(from(.emailAlreadyInUse), .emailInUse)
        XCTAssertEqual(from(.requiresRecentLogin), .needsFreshLogin)
        XCTAssertEqual(from(.networkError), .offline)
        XCTAssertEqual(from(.passwordDoesNotMeetRequirements), .weakPassword)
        XCTAssertEqual(from(.internalError), .unknown)
        XCTAssertEqual(FirebaseAccounts.translate(AccountError.usernameTaken), .usernameTaken)
    }

    func testDeletingPhoneDataKeepsTheAccount() {
        XCTAssertTrue(DeletionSummary.text(shots: 0, saved: 0, pending: 0, othersHidden: true).contains("logged out stay too"))
        let text = DeletionSummary.text(shots: 0, saved: 0, pending: 0, signedIn: true)
        XCTAssertTrue(text.contains("your picture and stickers"))
        XCTAssertTrue(text.contains("You’ll still have your account."))
    }
}

@MainActor
final class BelongingsTests: XCTestCase {
    private var root: URL!
    private var suite = ""
    private var defaults: UserDefaults!
    private let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60)).image { $0.fill(CGRect(x: 0, y: 0, width: 40, height: 60)) }

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        suite = UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }

    /// The same as closing the app and opening it again.
    private func launch() -> Belongings {
        Belongings(accounts: AccountStore(service: DemoAccounts(defaults: defaults, delay: .zero)), shelves: Shelves(root: root, defaults: defaults))
    }

    @discardableResult
    private func fill(_ mine: Belongings, pose: UUID? = nil, at date: Date = Date()) throws -> CompletedShot {
        let shot = try mine.shoots.add(photo: image, reference: image, referenceID: pose, createdAt: date)
        try mine.inspiration.add(image, source: .photoLibrary)
        return shot
    }

    private func signUp(_ mine: Belongings, _ email: String = "a@b.co") async throws {
        _ = try await mine.accounts.signUp(email: email, password: "Lattes!!")
    }

    func testLoggingOutHidesPhotosAndLoggingInBringsThemBack() async throws {
        let mine = launch()
        let shot = try fill(mine)
        mine.bookmarks.setSaved("ref-1", true)
        let italy = PoseBoard(name: "Italy")
        mine.bookmarks.setBoards([italy])
        mine.bookmarks.add(["ref-1", "ref-1"], to: italy.id)
        mine.bookmarks.add(["ref-1"], to: italy.id)
        mine.profile.updateDisplayName("Sam")
        defaults.set(try JSONEncoder().encode(["sitting"]), forKey: "poser.recentSearches")

        try await signUp(mine)
        XCTAssertEqual(mine.shoots.shots, [shot], "a new account keeps what was on the phone")
        XCTAssertEqual(mine.profile.profile.displayName, "Sam")
        XCTAssertNotNil(mine.shoots.photo(for: shot))
        XCTAssertEqual(mine.bookmarks.boards.map(\.name), ["Italy"], "boards move with the poses on them")
        XCTAssertNil(mine.accounts.unclaimed)

        XCTAssertEqual(mine.accounts.hidden, .nothing)
        try await mine.accounts.signOut()
        for hidden in [mine, launch()] {
            XCTAssertEqual(hidden.accounts.hidden, .shots)
            XCTAssertTrue(hidden.shoots.shots.isEmpty)
            XCTAssertTrue(hidden.inspiration.items.isEmpty)
            XCTAssertTrue(hidden.bookmarks.likedIDs.isEmpty)
            XCTAssertTrue(hidden.bookmarks.boards.isEmpty)
            XCTAssertEqual(hidden.profile.profile, .default)
            XCTAssertNil(defaults.data(forKey: "poser.recentSearches"))
        }

        let later = launch()
        _ = try await later.accounts.logIn(email: "a@b.co", password: "Lattes!!")
        for back in [later, launch()] {
            XCTAssertEqual(back.shoots.shots.map(\.id), [shot.id])
            XCTAssertNotNil(back.shoots.photo(for: shot))
            XCTAssertEqual(back.inspiration.items.count, 1)
            XCTAssertEqual(back.bookmarks.likedIDs, ["ref-1"])
            XCTAssertEqual(back.bookmarks.boards.map(\.poses), [["ref-1"]])
            XCTAssertEqual(back.profile.profile.displayName, "Sam")
            XCTAssertEqual(defaults.data(forKey: "poser.recentSearches"), try JSONEncoder().encode(["sitting"]))
        }
    }

    func testLoggingInLeavesOtherPhotosAloneUntilTheyAreAdded() async throws {
        let mine = launch(), pose = UUID(), noon = Calendar.current.startOfDay(for: Date()).addingTimeInterval(43200)
        try await signUp(mine)
        let first = try fill(mine, pose: pose, at: noon)
        try mine.shoots.pickBest(first)
        try mine.shoots.arrange([first.id: StickerPlacement(x: 1, y: 1, width: 90, height: 90, angle: 0, order: 4)])
        mine.profile.updateDisplayName("Sam")
        mine.bookmarks.setBoards([PoseBoard(name: "Italy")])
        try await mine.accounts.signOut()

        mine.bookmarks.setBoards([PoseBoard(name: "Beach")])
        let other = try fill(mine, pose: pose, at: noon.addingTimeInterval(60))
        try mine.shoots.pickBest(other)
        try mine.shoots.arrange([other.id: StickerPlacement(x: 2, y: 2, width: 90, height: 90, angle: 0)])
        mine.profile.updateDisplayName("Alex")
        _ = try await mine.accounts.logIn(email: "a@b.co", password: "Lattes!!")
        XCTAssertEqual(mine.shoots.shots.map(\.id), [first.id])
        XCTAssertEqual(mine.accounts.unclaimed, "1 shot and 1 saved pose")

        try mine.accounts.claim()
        XCTAssertNil(mine.accounts.unclaimed)
        XCTAssertEqual(mine.bookmarks.boards.map(\.name), ["Italy", "Beach"])
        XCTAssertEqual(mine.shoots.shots.map(\.id), [other.id, first.id])
        XCTAssertEqual(mine.shoots.placed.map(\.id), [first.id, other.id], "added stickers go on top")
        XCTAssertEqual(mine.shoots.shots.filter { $0.isBest == true }.map(\.id), [first.id])
        XCTAssertEqual(mine.inspiration.items.count, 2)
        XCTAssertEqual(mine.profile.profile.displayName, "Sam")
        for shot in [first, other] { XCTAssertNotNil(mine.shoots.photo(for: shot)) }
        try mine.accounts.claim()
        XCTAssertEqual(mine.shoots.shots.count, 2)

        try await mine.accounts.signOut()
        XCTAssertTrue(mine.shoots.shots.isEmpty)
    }

    func testDeletingAnAccountLeavesItsPhotosOnThePhone() async throws {
        let mine = launch()
        let before = try fill(mine)
        try await signUp(mine)
        try await mine.accounts.signOut()
        let loose = try fill(mine)
        _ = try await mine.accounts.logIn(email: "a@b.co", password: "Lattes!!")
        try await mine.accounts.deleteAccount()
        for left in [mine, launch()] {
            XCTAssertEqual(Set(left.shoots.shots.map(\.id)), [before.id, loose.id])
            XCTAssertEqual(left.accounts.hidden, .nothing)
        }
    }

    func testPhotosSurviveALoginThatEndsByItself() async throws {
        let mine = launch()
        try await signUp(mine)
        let shot = try fill(mine)
        for key in DemoAccounts.keys { defaults.removeObject(forKey: key) }
        XCTAssertEqual(launch().shoots.shots.map(\.id), [shot.id])
    }

    func testSomeoneAlreadyLoggedInKeepsTheirPhotosAfterTheUpdate() async throws {
        let shot = try fill(launch())
        _ = try await AccountStore(service: DemoAccounts(defaults: defaults, delay: .zero)).signUp(email: "a@b.co", password: "Lattes!!")
        let updated = launch()
        XCTAssertEqual(updated.shoots.shots.map(\.id), [shot.id])
        try await updated.accounts.signOut()
        XCTAssertTrue(updated.shoots.shots.isEmpty)
    }

    func testAnUnreadableListIsNeverThrownAway() async throws {
        let mine = launch()
        try await signUp(mine)
        try fill(mine)
        try await mine.accounts.signOut()
        let shot = try fill(mine)
        let list = root.appendingPathComponent("Shoots/shots.json")
        let good = try Data(contentsOf: list)
        try Data("broken".utf8).write(to: list)
        _ = try await mine.accounts.logIn(email: "a@b.co", password: "Lattes!!")
        XCTAssertThrowsError(try mine.accounts.claim())
        try good.write(to: list)
        try mine.accounts.claim()
        XCTAssertEqual(mine.shoots.shots.count, 2)
        XCTAssertNotNil(mine.shoots.photo(for: shot))
    }
}
