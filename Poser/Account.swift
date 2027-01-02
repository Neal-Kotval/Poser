import Foundation

struct Account: Codable, Equatable {
    enum Method: String, Codable {
        case apple, google, password

        var title: String {
            switch self {
            case .apple: "Apple"
            case .google: "Google"
            case .password: "Email and password"
            }
        }
    }

    var id: String
    var method: Method
    var email: String?
    var name: String?
    /// Empty until they pick one, which is also how a new account is told from a returning one.
    var username: String?
}

enum AccountError: Error, Equatable {
    /// They closed the Apple or Google sheet, so there is nothing to say.
    case cancelled
    case wrongLogin, emailInUse, badEmail, weakPassword, otherMethod, usernameTaken, needsFreshLogin, offline, tooManyTries, unknown

    var message: String? {
        switch self {
        case .cancelled: nil
        case .wrongLogin: "That email and password don’t match. Try again or reset your password."
        case .emailInUse: "This email already has an account. Log in instead."
        case .badEmail: "Check the email address and try again."
        case .weakPassword: "Choose a stronger password."
        case .otherMethod: "This email is already used with another way to log in. Try Apple or Google."
        case .usernameTaken: "That username is taken. Try another."
        case .needsFreshLogin: "Log out and log in again first, then come back here."
        case .offline: "You’re offline. Connect to the internet and try again."
        case .tooManyTries: "Too many tries. Wait a few minutes and try again."
        case .unknown: "Something went wrong. Try again."
        }
    }

    static func message(for error: Error) -> String? { (error as? AccountError ?? .unknown).message }
}

enum Username {
    static let shortest = 3
    static let longest = 20

    static func clean(_ text: String) -> String {
        String(text.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }.prefix(longest))
    }
}

/// The same rules as the password policy in Firebase, which has the last word. See `docs/password-rules.md` before changing one.
enum Password {
    enum Strength: Int { case empty, weak, good, strong }

    static let shortest = 8
    static let long = 12
    /// The only ones Firebase counts, so no "+", "=" or space.
    static let special = Set("^$*.[]{}()?\"!@#%&/\\,><':;|_~`-")

    static func missing(_ text: String) -> [String] {
        var missing: [String] = []
        if text.count < shortest { missing.append("at least \(shortest) characters") }
        if !text.contains(where: { ("A"..."Z").contains($0) }) { missing.append("an uppercase letter") }
        if !text.contains(where: special.contains) { missing.append("a special character (like ! or ?)") }
        return missing
    }

    static func strength(_ text: String) -> Strength {
        if text.isEmpty { return .empty }
        if !missing(text).isEmpty { return .weak }
        // shortcut: only the most common words, use a real list if accounts ever hold anything private.
        let common = ["password", "qwerty", "12345", "poser"].contains { text.lowercased().contains($0) }
        return text.count >= long && Set(text).count >= shortest && !common ? .strong : .good
    }

    /// How many of the three bars to fill. Every letter moves it a little, but only a strong password fills the last one.
    static func progress(_ text: String) -> Double {
        switch strength(text) {
        case .empty: 0
        case .weak: min(1, Double(text.count) / Double(shortest))
        case .good: 2 + min(0.75, Double(text.count - shortest) / Double(long - shortest))
        case .strong: 3
        }
    }
}

/// What the screens need from Firebase. Every failure should be thrown as an `AccountError`.
@MainActor protocol AccountService {
    /// The ways to log in that work. The screens grey out the rest.
    var methods: Set<Account.Method> { get }
    /// Who is signed in right now, read when the app opens.
    var current: Account? { get }
    /// Shows the Apple or Google sheet, and makes an account if there isn't one.
    func signIn(with method: Account.Method) async throws -> Account
    func signUp(email: String, password: String) async throws -> Account
    func logIn(email: String, password: String) async throws -> Account
    func resetPassword(email: String) async throws
    func isFree(username: String) async throws -> Bool
    /// Claims the username in the same step, because two people can both be told it is free.
    func save(name: String, username: String?) async throws -> Account
    func changePassword(from current: String, to new: String) async throws
    func signOut() async throws
    func deleteAccount() async throws
}

@MainActor final class AccountStore: ObservableObject {
    @Published private(set) var account: Account?
    private let service: AccountService?
    /// Opens the right photos when someone logs in or out.
    weak var belongings: Belongings?

    init(service: AccountService?) {
        self.service = service
        account = service?.current
    }

    /// Without a service, the app hides everything about accounts.
    static var standard: AccountStore {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-PoserDemoAccounts") { return AccountStore(service: DemoAccounts()) }
        #endif
        return AccountStore(service: FirebaseAccounts())
    }

    var offered: Bool { service != nil }
    var methods: Set<Account.Method> { service?.methods ?? [] }

    private func live() throws -> AccountService {
        guard let service else { throw AccountError.unknown }
        return service
    }

    func signIn(with method: Account.Method) async throws -> Account { try await enter { try await $0.signIn(with: method) } }
    func signUp(email: String, password: String) async throws -> Account { try await enter(isNew: true) { try await $0.signUp(email: email, password: password) } }
    func logIn(email: String, password: String) async throws -> Account { try await enter { try await $0.logIn(email: email, password: password) } }

    private func enter(isNew: Bool = false, _ work: (AccountService) async throws -> Account) async throws -> Account {
        let entered = try await work(live())
        // A new account starts with what is on the phone. Logging in asks first, because it could be someone else's.
        if isNew { try? belongings?.move(from: nil, to: entered.id) }
        belongings?.open(entered.id)
        account = entered
        return entered
    }

    func save(name: String, username: String?) async throws {
        guard let account, name != account.name || username != account.username else { return }
        self.account = try await live().save(name: name, username: username)
        await belongings?.sharing.fixNames()
        await belongings?.friends.fixNames(to: username)
    }

    func resetPassword(email: String) async throws { try await live().resetPassword(email: email) }
    func isFree(username: String) async throws -> Bool { try await live().isFree(username: username) }
    func changePassword(from current: String, to new: String) async throws { try await live().changePassword(from: current, to: new) }

    func signOut() async throws {
        try await live().signOut()
        belongings?.open(nil)
        account = nil
    }

    func deleteAccount() async throws {
        try await live().deleteAccount()
        // If this fails they stay open, and it is tried again the next time the app opens.
        if let id = account?.id, (try? belongings?.move(from: id, to: nil)) != nil { belongings?.open(nil) }
        account = nil
    }

    /// Shots and saved poses from before logging in, which could belong to someone else.
    var unclaimed: String? { belongings?.unclaimed }
    var hidden: Shelves.Hidden { belongings?.hidden ?? .nothing }
    func claim() throws { if let account { try belongings?.move(from: nil, to: account.id) } }
}

#if DEBUG
/// Stands in for Firebase so every screen can be tried. Nothing leaves the phone and passwords are never kept.
/// "poser" and "nathan" are taken, and the password "wrong" always fails.
@MainActor final class DemoAccounts: AccountService {
    static let keys = ["poser.demoAccount", "poser.demoSignedIn"]
    let methods: Set<Account.Method> = [.apple, .google, .password]
    private let defaults: UserDefaults
    private let delay: Duration

    init(defaults: UserDefaults = .standard, delay: Duration = .milliseconds(700)) {
        self.defaults = defaults
        self.delay = delay
    }

    private var saved: Account? {
        get { defaults.data(forKey: Self.keys[0]).flatMap { try? JSONDecoder().decode(Account.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.keys[0]) }
    }

    var current: Account? { defaults.bool(forKey: Self.keys[1]) ? saved : nil }

    private func enter(_ account: Account) -> Account {
        saved = account
        defaults.set(true, forKey: Self.keys[1])
        return account
    }

    func signIn(with method: Account.Method) async throws -> Account {
        try await Task.sleep(for: delay)
        if let saved, saved.method == method { return enter(saved) }
        return enter(Account(id: UUID().uuidString, method: method, email: "sam@example.com", name: "Sam"))
    }

    func signUp(email: String, password: String) async throws -> Account {
        try await Task.sleep(for: delay)
        guard saved?.email != email else { throw AccountError.emailInUse }
        return enter(Account(id: UUID().uuidString, method: .password, email: email))
    }

    func logIn(email: String, password: String) async throws -> Account {
        try await Task.sleep(for: delay)
        guard let saved, saved.method == .password, saved.email == email, password != "wrong" else { throw AccountError.wrongLogin }
        return enter(saved)
    }

    func resetPassword(email: String) async throws { try await Task.sleep(for: delay) }

    func isFree(username: String) async throws -> Bool {
        try await Task.sleep(for: delay)
        return !["poser", "nathan"].contains(username)
    }

    func save(name: String, username: String?) async throws -> Account {
        guard var account = current else { throw AccountError.needsFreshLogin }
        if let username, username != account.username, try await !isFree(username: username) { throw AccountError.usernameTaken }
        account.name = name
        account.username = username
        return enter(account)
    }

    func changePassword(from current: String, to new: String) async throws {
        try await Task.sleep(for: delay)
        if current == "wrong" { throw AccountError.wrongLogin }
    }

    func signOut() async throws { defaults.set(false, forKey: Self.keys[1]) }

    func deleteAccount() async throws {
        try await Task.sleep(for: delay)
        for key in Self.keys { defaults.removeObject(forKey: key) }
    }
}
#endif
