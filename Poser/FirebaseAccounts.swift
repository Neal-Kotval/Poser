import FirebaseAuth
import FirebaseCore
import FirebaseFirestore

/// Accounts kept in Firebase. Auth holds the email, password and name. Firestore holds usernames, because Auth can't keep
/// them unique: `usernames/{username}` says who has one and `users/{id}` says which one they have. See `firestore.rules`.
@MainActor final class FirebaseAccounts: AccountService {
    /// Apple and Google also have to be turned on in the Firebase console and set up in the app before they go here.
    let methods: Set<Account.Method> = [.password]

    private let auth: Auth
    private let database: Firestore
    private let defaults: UserDefaults

    /// Nil when the app was built without its Firebase settings file.
    convenience init?() {
        guard Self.connect() else { return nil }
        self.init(auth: .auth(), database: .firestore())
    }

    static func connect() -> Bool {
        guard FirebaseApp.app() == nil else { return true }
        guard Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil else { return false }
        FirebaseApp.configure()
        #if DEBUG
        // Uses the copy from `firebase emulators:start` instead of the real one.
        if ProcessInfo.processInfo.arguments.contains("-PoserLocalServer") {
            Auth.auth().useEmulator(withHost: "127.0.0.1", port: 9099)
            let settings = FirestoreSettings()
            settings.host = "127.0.0.1:8080"
            settings.isSSLEnabled = false
            settings.cacheSettings = MemoryCacheSettings()
            Firestore.firestore().settings = settings
        }
        #endif
        return true
    }

    init(auth: Auth, database: Firestore, defaults: UserDefaults = .standard) {
        self.auth = auth
        self.database = database
        self.defaults = defaults
    }

    var current: Account? { auth.currentUser.map(account) }

    func signIn(with method: Account.Method) async throws -> Account { throw AccountError.unknown }

    func signUp(email: String, password: String) async throws -> Account {
        try await reporting { account(try await auth.createUser(withEmail: email, password: password).user) }
    }

    func logIn(email: String, password: String) async throws -> Account {
        try await reporting {
            let user = try await auth.signIn(withEmail: email, password: password).user
            // A username that can't be read shouldn't keep them out of their account.
            if let found = try? await reference(user).getDocument(source: .server) {
                remember(found.data()?["username"] as? String, for: user)
            }
            return account(user)
        }
    }

    func resetPassword(email: String) async throws {
        do {
            try await reporting { try await auth.sendPasswordReset(withEmail: email) }
        } catch AccountError.wrongLogin {
            // The screen says "if this email has an account", so don't give away that it doesn't.
        }
    }

    func isFree(username: String) async throws -> Bool {
        try await reporting { try await !claim(username).getDocument(source: .server).exists }
    }

    func save(name: String, username: String?) async throws -> Account {
        guard let user = auth.currentUser else { throw AccountError.needsFreshLogin }
        return try await reporting {
            if username != self.username(of: user) {
                try await move(user, to: username)
                remember(username, for: user)
            }
            if name != user.displayName {
                let change = user.createProfileChangeRequest()
                change.displayName = name
                try await change.commitChanges()
            }
            return account(user)
        }
    }

    func changePassword(from current: String, to new: String) async throws {
        guard let user = auth.currentUser, let email = user.email else { throw AccountError.needsFreshLogin }
        try await reporting {
            try await user.reauthenticate(with: EmailAuthProvider.credential(withEmail: email, password: current))
            try await user.updatePassword(to: new)
        }
    }

    func signOut() async throws { try reportingNow { try auth.signOut() } }

    #if DEBUG
    /// Logs out so the first run can be seen again.
    func forget() { try? auth.signOut() }
    #endif

    func deleteAccount() async throws {
        guard let user = auth.currentUser else { throw AccountError.needsFreshLogin }
        // Firebase refuses to delete an account five minutes after logging in. Check first, so the username isn't given up for nothing.
        guard let entered = user.metadata.lastSignInDate, entered.timeIntervalSinceNow > -240 else { throw AccountError.needsFreshLogin }
        try await reporting {
            try await FirebaseSharing(auth: auth, database: database).removeEverything()
            if username(of: user) != nil { try await move(user, to: nil) }
            try await user.delete()
            remember(nil, for: user)
        }
    }

    // MARK: Usernames

    private func reference(_ user: User) -> DocumentReference { database.collection("users").document(user.uid) }
    private func claim(_ username: String) -> DocumentReference { database.collection("usernames").document(username) }

    /// Takes the new username and lets go of the old one together, so nobody ends up with two or none.
    private func move(_ user: User, to username: String?) async throws {
        let mine = reference(user)
        let wanted = username.map(claim)
        let usernames = database.collection("usernames")
        let id = user.uid
        _ = try await database.runTransaction { transaction, failure in
            do {
                let old = try transaction.getDocument(mine).data()?["username"] as? String
                if let wanted, let owner = try transaction.getDocument(wanted).data()?["uid"] as? String, owner != id {
                    failure?.pointee = NSError(domain: Self.takenDomain, code: 0)
                    return nil
                }
                guard old != username else { return nil }
                if let old { transaction.deleteDocument(usernames.document(old)) }
                if let wanted, let username {
                    transaction.setData(["uid": id], forDocument: wanted)
                    transaction.setData(["username": username], forDocument: mine)
                } else {
                    transaction.deleteDocument(mine)
                }
            } catch {
                failure?.pointee = error as NSError
            }
            return nil
        }
    }

    /// Kept on the phone too, because the app needs it as it opens, before it can ask Firestore.
    private func key(_ user: User) -> String { "poser.username.\(user.uid)" }
    private func username(of user: User) -> String? { defaults.string(forKey: key(user)) }
    private func remember(_ username: String?, for user: User) { defaults.set(username, forKey: key(user)) }

    private func account(_ user: User) -> Account {
        Account(id: user.uid, method: .password, email: user.email, name: user.displayName, username: username(of: user))
    }

    // MARK: Failures

    nonisolated private static let takenDomain = "poser.usernameTaken"

    private func reporting<Result>(_ work: () async throws -> Result) async throws -> Result {
        do { return try await work() } catch { throw Self.translate(error) }
    }

    private func reportingNow(_ work: () throws -> Void) throws {
        do { try work() } catch { throw Self.translate(error) }
    }

    nonisolated static func translate(_ error: Error) -> AccountError {
        if let error = error as? AccountError { return error }
        if let error = error as? SharingError { return error == .offline ? .offline : .unknown }
        let error = error as NSError
        switch error.domain {
        case takenDomain: return .usernameTaken
        case FirestoreErrorDomain:
            return error.code == FirestoreErrorCode.unavailable.rawValue ? .offline : .unknown
        case AuthErrorDomain:
            switch AuthErrorCode(rawValue: error.code) {
            case .wrongPassword, .invalidCredential, .userNotFound: return .wrongLogin
            case .emailAlreadyInUse: return .emailInUse
            case .invalidEmail, .missingEmail: return .badEmail
            case .weakPassword, .passwordDoesNotMeetRequirements: return .weakPassword
            case .accountExistsWithDifferentCredential: return .otherMethod
            case .requiresRecentLogin, .userTokenExpired, .invalidUserToken: return .needsFreshLogin
            case .networkError: return .offline
            case .tooManyRequests: return .tooManyTries
            default: return .unknown
            }
        default: return .unknown
        }
    }
}
