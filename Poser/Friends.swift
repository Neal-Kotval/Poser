import UIKit

/// Someone this account knows, asked, was asked by, or blocked.
struct Friend: Identifiable, Equatable {
    enum State: Equatable { case friends, asked, asking, blocked }

    /// Their account.
    let id: String
    var username: String
    var state: State
}

/// A photo between two friends. Nobody else can open it, and either of them can delete it.
struct FriendPhoto: Identifiable, Equatable {
    let id: UUID
    let from: String
    let to: String
    var createdAt = Date()
}

enum FriendError: Error {
    case nobody, yourself, already, waiting, blocked

    static func message(for error: Error) -> String {
        switch error as? FriendError {
        case .nobody: "Nobody has that username. Check the spelling."
        case .yourself: "That’s you."
        case .already: "You’re already friends."
        case .waiting: "You already asked. They still have to say yes."
        case .blocked: "You blocked them. Unblock them below first."
        case nil: SharingError.message(for: error)
        }
    }
}

/// What the screens need from Firebase. Every failure should be thrown as a `SharingError`.
@MainActor protocol FriendService {
    func friends(of account: String) -> AsyncStream<[Friend]>
    func photos(to account: String) -> AsyncStream<[FriendPhoto]>
    func photos(from account: String) -> AsyncStream<[FriendPhoto]>
    func find(_ username: String) async throws -> String?
    func ask(_ friend: Friend, as username: String) async throws
    func accept(_ friend: Friend) async throws
    func block(_ friend: Friend) async throws
    /// Takes back a question, says no, ends it or unblocks.
    func forget(_ friend: Friend) async throws
    func rename(for friends: [Friend], to username: String) async throws
    func send(_ photo: Data, to friend: Friend) async throws
    func jpeg(of photo: FriendPhoto) async throws -> Data
    func delete(_ photo: FriendPhoto) async throws
    /// Takes the photo away from both of them and gives a copy to a reviewer. Returns the number of the report.
    func report(_ photo: FriendPhoto, for reason: PoseReport.Reason) async throws -> String
}

@MainActor final class FriendStore: ObservableObject {
    static let seenKey = "poser.seenFriendNews"

    @Published private(set) var all: [Friend] = []
    @Published private(set) var received: [FriendPhoto] = []
    @Published private(set) var sent: [FriendPhoto] = []
    /// What to tell them about, once.
    @Published var news: String?
    @Published private var images: [UUID: UIImage] = [:]

    private let service: FriendService?
    private let check: @Sendable (UIImage) throws -> ContentFilter.Kind?
    private let defaults: UserDefaults
    private var account: String?
    private var watching: [Task<Void, Never>] = []

    init(service: FriendService?, defaults: UserDefaults = .standard,
         check: @escaping @Sendable (UIImage) throws -> ContentFilter.Kind? = { try ContentFilter.scores(for: $0).blocked }) {
        self.service = service
        self.defaults = defaults
        self.check = check
    }

    static var standard: FriendStore {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-PoserDemoAccounts") { return FriendStore(service: DemoFriends()) }
        #endif
        return FriendStore(service: FirebaseSharing())
    }

    var friends: [Friend] { all.filter { $0.state == .friends } }
    var asking: [Friend] { all.filter { $0.state == .asking } }

    func name(_ id: String) -> String { all.first { $0.id == id }.map { "@\($0.username)" } ?? "Someone" }

    private func live() throws -> FriendService {
        guard let service else { throw SharingError.unknown }
        return service
    }

    func open(_ account: String?) {
        watching.forEach { $0.cancel() }
        watching = []
        self.account = account
        (all, received, sent, images, news) = ([], [], [], [:], nil)
        guard let account, let service else { return }
        watching = [
            Task { [weak self] in
                for await list in service.friends(of: account) {
                    guard let self, !Task.isCancelled else { return }
                    all = list.sorted { $0.username < $1.username }
                    notice()
                }
            },
            Task { [weak self] in
                for await list in service.photos(to: account) {
                    guard let self, !Task.isCancelled else { return }
                    received = list.sorted { $0.createdAt > $1.createdAt }
                    notice()
                }
            },
            Task { [weak self] in
                for await list in service.photos(from: account) {
                    guard let self, !Task.isCancelled else { return }
                    sent = list.sorted { $0.createdAt > $1.createdAt }
                }
            }
        ]
    }

    /// Photos wait for the friends to load, so it can say who they are from.
    private func notice() {
        let asks = asking.map { ("\($0.id)", "\(name($0.id)) wants to be friends") }
        let photos = received.filter { photo in all.contains { $0.id == photo.from } }.map { ($0.id.uuidString, "\(name($0.from)) sent you a photo") }
        let seen = Set(defaults.stringArray(forKey: Self.seenKey) ?? [])
        let new = (photos + asks).filter { !seen.contains($0.0) }
        guard let first = new.first else { return }
        defaults.set(Array(seen.union(new.map(\.0))), forKey: Self.seenKey)
        news = first.1
    }

    // MARK: Friends

    func add(_ username: String, as mine: String) async throws {
        let service = try live()
        guard username != mine else { throw FriendError.yourself }
        guard let id = try await service.find(username) else { throw FriendError.nobody }
        guard let known = all.first(where: { $0.id == id }) else {
            return try await service.ask(Friend(id: id, username: username, state: .asked), as: mine)
        }
        switch known.state {
        case .friends: throw FriendError.already
        case .asked: throw FriendError.waiting
        case .blocked: throw FriendError.blocked
        case .asking: try await service.accept(known)
        }
    }

    func accept(_ friend: Friend) async throws { try await live().accept(friend) }

    func forget(_ friend: Friend) async throws {
        try await deletePhotos(with: friend)
        try await live().forget(friend)
    }

    func block(_ friend: Friend) async throws {
        // First, so nothing new arrives while the old ones are deleted.
        try await live().block(friend)
        try await deletePhotos(with: friend)
    }

    private func deletePhotos(with friend: Friend) async throws {
        for photo in (received + sent).filter({ $0.from == friend.id || $0.to == friend.id }) { try await delete(photo) }
    }

    /// Friends keep a copy of the username, and an old one could soon belong to someone else.
    func fixNames(to username: String?) async {
        guard let username else { return }
        try? await service?.rename(for: all.filter { $0.state != .blocked }, to: username)
    }

    // MARK: Photos

    /// Throws `SharingError.blocked` when the photo shows nudity, hate or violence. A photo that couldn't be checked isn't sent either.
    func send(_ photo: UIImage, to friend: Friend) async throws {
        let check = check
        let data = try await Task.detached {
            if let kind = try check(photo) { throw SharingError.blocked(kind) }
            return try SharedPhoto.data(from: photo)
        }.value
        try await live().send(data, to: friend)
    }

    func image(for photo: FriendPhoto) -> UIImage? { images[photo.id] }

    func load(_ photo: FriendPhoto) async {
        guard images[photo.id] == nil, let service, let data = try? await service.jpeg(of: photo), let image = UIImage(data: data) else { return }
        images[photo.id] = image
    }

    func delete(_ photo: FriendPhoto) async throws {
        try await live().delete(photo)
        images[photo.id] = nil
    }

    func report(_ photo: FriendPhoto, for reason: PoseReport.Reason) async throws -> String {
        defer { images[photo.id] = nil }
        return try await live().report(photo, for: reason)
    }
}

#if DEBUG
/// Stands in for Firebase so every screen can be tried. Anyone but "nobody" can be found, and says yes after a moment.
@MainActor final class DemoFriends: FriendService {
    private var friends = [Friend(id: "mia", username: "mia", state: .friends), Friend(id: "theo", username: "theo", state: .asking)]
    private var photos: [FriendPhoto] = []
    private var files: [UUID: Data] = [:]
    private var updates: [() -> Void] = []
    private(set) var reports: [(FriendPhoto, PoseReport.Reason)] = []
    private var me = ""
    private let delay: Duration
    private let answer: Duration

    init(delay: Duration = .milliseconds(700), answer: Duration = .seconds(4)) {
        self.delay = delay
        self.answer = answer
        guard let data = ReferenceCatalog.items.first?.imageData else { return }
        let photo = FriendPhoto(id: UUID(uuidString: "00000000-0000-4000-8000-000000000030")!, from: "mia", to: "")
        photos = [photo]
        files[photo.id] = data
    }

    private func stream<Item>(_ read: @escaping () -> [Item]) -> AsyncStream<[Item]> {
        AsyncStream { stream in
            updates.append { stream.yield(read()) }
            stream.yield(read())
        }
    }

    private func change(_ work: () -> Void) async throws {
        try await Task.sleep(for: delay)
        work()
        updates.forEach { $0() }
    }

    private func set(_ friend: Friend, _ state: Friend.State?) {
        friends.removeAll { $0.id == friend.id }
        if let state { friends.append(Friend(id: friend.id, username: friend.username, state: state)) }
    }

    func friends(of account: String) -> AsyncStream<[Friend]> {
        me = account
        return stream { [unowned self] in friends }
    }
    func photos(to account: String) -> AsyncStream<[FriendPhoto]> { stream { [unowned self] in photos.filter { $0.from != me } } }
    func photos(from account: String) -> AsyncStream<[FriendPhoto]> { stream { [unowned self] in photos.filter { $0.from == me } } }
    func find(_ username: String) async throws -> String? { username == "nobody" ? nil : username }

    func ask(_ friend: Friend, as username: String) async throws {
        try await change { set(friend, .asked) }
        Task {
            try? await Task.sleep(for: answer)
            try? await change { if friends.contains(friend) { set(friend, .friends) } }
        }
    }

    func accept(_ friend: Friend) async throws { try await change { set(friend, .friends) } }
    func block(_ friend: Friend) async throws { try await change { set(friend, .blocked) } }
    func forget(_ friend: Friend) async throws { try await change { set(friend, nil) } }
    func rename(for friends: [Friend], to username: String) async throws {}

    func send(_ photo: Data, to friend: Friend) async throws {
        try await change {
            let new = FriendPhoto(id: UUID(), from: me, to: friend.id)
            files[new.id] = photo
            photos.append(new)
        }
    }

    func jpeg(of photo: FriendPhoto) async throws -> Data {
        guard let data = files[photo.id] else { throw SharingError.unknown }
        return data
    }

    func delete(_ photo: FriendPhoto) async throws { try await change { photos.removeAll { $0.id == photo.id } } }

    func report(_ photo: FriendPhoto, for reason: PoseReport.Reason) async throws -> String {
        reports.append((photo, reason))
        try await delete(photo)
        return "ABCD2345"
    }
}
#endif
