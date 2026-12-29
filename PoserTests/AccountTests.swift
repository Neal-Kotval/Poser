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
        let text = DeletionSummary.text(shots: 0, saved: 0, pending: 0, signedIn: true)
        XCTAssertTrue(text.contains("your picture and stickers"))
        XCTAssertTrue(text.contains("You’ll still have your account."))
    }
}
