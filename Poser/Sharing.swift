import CryptoKit
import Foundation
import UIKit

/// A pose someone shared, once a person has checked it. Never says which account it came from.
struct SharedPose: Codable, Identifiable, Equatable {
    let id: UUID
    /// Says which poses are from the same person, for their page and for blocking. A different one is used for poses shared without a name.
    let author: String
    /// Nil when they chose not to show it.
    var username: String?
    let place: String
    let createdAt: Date

    var title: String { "\(SharedPlace.title(place)) pose\(username.map { " from @\($0)" } ?? "")" }
    var sharer: Sharer { Sharer(author: author, username: username) }
}

struct Sharer: Codable, Identifiable, Equatable {
    let author: String
    let username: String?
    var id: String { author }
}

/// Something the person logged in here sent, which only they and a reviewer can see.
struct Submission: Identifiable, Equatable {
    enum Status: String { case waiting, live, rejected, hidden }

    let id: UUID
    let place: String
    var username: String?
    var status: Status = .waiting
    /// Why it wasn't added, in the reviewer's words.
    var reason: String?
    var createdAt = Date()
}

enum SharedPlace {
    static let all = [("cafe", "Café"), ("street", "Street"), ("grass", "Nature"), ("water", "Water")]

    static func title(_ id: String) -> String { all.first { $0.0 == id }?.1 ?? "Shared" }

    /// Where a shot was probably taken, going by the pose it copied.
    @MainActor static func guess(from reference: UUID?, shared: [SharedPose]) -> String? {
        guard let reference else { return nil }
        if let pose = shared.first(where: { $0.id == reference }) { return pose.place }
        guard let setting = ReferenceCatalog.asset(id: reference)?.setting else { return nil }
        return all.first { ReferenceCatalog.placeSettings[$0.1]?.contains(setting) == true }?.0
    }
}

struct PoseReport: Identifiable {
    enum Reason: String, CaseIterable {
        case inPhoto, myPhoto, minor, sexual, hate, other

        var title: String {
            switch self {
            case .inPhoto: "I’m in this photo"
            case .myPhoto: "It’s a photo I took"
            case .minor: "Someone looks under 18"
            case .sexual: "Nudity or something sexual"
            case .hate: "Hate, violence or bullying"
            case .other: "Something else"
            }
        }

        /// These need an answer, and the law asks for a name and a way to reach them.
        var needsContact: Bool { self == .inPhoto || self == .myPhoto }
    }

    /// Doubles as the number they can quote later. Leaves out letters and numbers that look alike.
    let id = String((0..<8).map { _ in "ABCDEFGHJKMNPQRSTUVWXYZ23456789".randomElement()! })
    let reason: Reason
    let sharer: Sharer
    /// Nil when it is about the person.
    var pose: UUID?
    var name = ""
    var email = ""
    var intimate = false
    var forSomeoneElse = false
}

enum SharingError: Error, Equatable {
    case offline, noPhoto, unknown
    /// The phone found something the community rules don't allow, and nothing was sent.
    case blocked(ContentFilter.Kind)

    static func message(for error: Error) -> String {
        switch error as? SharingError {
        case .offline: "You’re offline. Connect to the internet and try again."
        case .noPhoto: "This photo couldn’t be read. Try another take."
        case .blocked: "This photo can’t be shared because it may break the community rules."
        default: "Something went wrong. Try again."
        }
    }
}

/// What Apple says about someone's age, from what they or a parent set on their Apple Account. Poser never sees the birthday.
enum AgeAnswer: Equatable {
    case adult, under18, declined
    /// Apple can't say, for example without an Apple Account. The rules they agree to still ask for 18.
    case unknown

    /// Asked with 18 as the only line, so the range either starts there or ends before it.
    init(from lowerBound: Int?, to upperBound: Int?) {
        if let lowerBound, lowerBound >= 18 { self = .adult }
        else if upperBound != nil { self = .under18 }
        else { self = .unknown }
    }

    var problem: String? {
        switch self {
        case .adult, .unknown: nil
        case .under18: "You have to be 18 or older to share poses."
        case .declined: "Sharing is only for adults. Tap Agree again and share your age range to go on."
        }
    }
}

enum SharingStanding { case new, agreed, banned }

/// What the screens need from Firebase. Every failure should be thrown as a `SharingError`.
@MainActor protocol SharingService {
    /// The address people can write to, or nil while sharing is turned off.
    func contact() -> AsyncStream<String?>
    func poses() -> AsyncStream<[SharedPose]>
    func submissions(of account: String) -> AsyncStream<[Submission]>
    func photo(of id: UUID) async throws -> Data
    func standing() async throws -> SharingStanding
    func agree() async throws
    func send(_ submission: Submission, photo: Data) async throws
    func rename(_ ids: [UUID], to username: String) async throws
    func remove(_ id: UUID) async throws
    func report(_ report: PoseReport) async throws
}

enum SharedPhoto {
    /// A database entry can't be bigger than 1 MB.
    static let limit = 900_000

    /// Drawn again from the pixels, which leaves out where and when it was taken.
    static func data(from image: UIImage) throws -> Data {
        for quality in [0.8, 0.6, 0.4] {
            if let data = image.resizedJPEGData(maxDimension: 1200, quality: quality), data.count < limit { return data }
        }
        throw SharingError.noPhoto
    }

    static func fingerprint(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

@MainActor final class SharingStore: ObservableObject {
    static let blockedKey = "poser.blocked"
    static let hiddenKey = "poser.hiddenPoses"
    static let statusKey = "poser.sharedStatuses"

    @Published private(set) var contact: String?
    @Published private(set) var submissions: [Submission] = []
    @Published private(set) var blocked: [Sharer] = []
    /// Something that was waiting has been decided since they last looked.
    @Published var decided: Submission?
    @Published private var shown: [SharedPose] = []
    @Published private var hidden: Set<String> = []
    @Published private var loaded: Set<UUID> = []
    @Published private(set) var labels: [UUID: [String: Double]] = [:]

    /// Read when it is needed, because it can change without the photos changing.
    var username: () -> String? = { nil }

    private let service: SharingService?
    private let check: @Sendable (UIImage) throws -> ContentFilter.Kind?
    private let defaults: UserDefaults
    private let folder: URL
    private var latest: [SharedPose] = []
    private var watching: Task<Void, Never>?
    private var feed: Task<Void, Never>?
    private var sent: Task<Void, Never>?
    private var loading: Set<UUID> = []
    private let images: NSCache<NSUUID, UIImage> = {
        let cache = NSCache<NSUUID, UIImage>()
        cache.countLimit = 48
        return cache
    }()

    init(service: SharingService?, defaults: UserDefaults = .standard,
         folder: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!.appendingPathComponent("Shared", isDirectory: true),
         check: @escaping @Sendable (UIImage) throws -> ContentFilter.Kind? = { try ContentFilter.scores(for: $0).blocked }) {
        self.service = service
        self.check = check
        self.defaults = defaults
        self.folder = folder
        watch()
    }

    static var standard: SharingStore {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-PoserDemoAccounts") { return SharingStore(service: DemoSharing()) }
        #endif
        return SharingStore(service: FirebaseSharing())
    }

    /// Turned off, the app shows nothing about sharing.
    var on: Bool { contact != nil }
    var poses: [SharedPose] { shown.filter { !hidden.contains($0.id.uuidString) && !isBlocked($0.author) } }

    func pose(_ id: UUID) -> SharedPose? { poses.first { $0.id == id } }
    func isBlocked(_ author: String) -> Bool { blocked.contains { $0.author == author } }
    func isMine(_ pose: SharedPose) -> Bool { submissions.contains { $0.id == pose.id } }

    private func live() throws -> SharingService {
        guard let service else { throw SharingError.unknown }
        return service
    }

    // MARK: Keeping up

    private func watch() {
        guard let service else { return }
        watching = Task { [weak self] in
            for await contact in service.contact() {
                guard let self else { return }
                self.contact = contact
                self.feed?.cancel()
                self.feed = nil
                if contact == nil { self.receive([]) } else { self.follow(service) }
            }
        }
    }

    private func follow(_ service: SharingService) {
        feed = Task { [weak self] in
            for await poses in service.poses() { self?.receive(poses) }
            guard !Task.isCancelled else { return }
            // It only ends when we are no longer allowed to read them.
            self?.receive([])
            self?.feed = nil
        }
    }

    /// Anything removed goes right away. Anything new waits for the next visit, so the page never moves under someone's finger.
    private func receive(_ poses: [SharedPose]) {
        latest = poses
        let known = Dictionary(uniqueKeysWithValues: poses.map { ($0.id, $0) })
        shown = shown.isEmpty ? poses : shown.compactMap { known[$0.id] }
        let kept = Set(poses.map(\.id)).union(submissions.map(\.id))
        forgetPhotos(except: kept)
        labels = labels.filter { kept.contains($0.key) }
        for pose in poses where labels[pose.id] == nil {
            if let cached = readLabels(pose.id) { labels[pose.id] = cached }
        }
    }

    /// The app was opened again.
    func arrive() {
        if shown != latest { shown = latest }
        if on, feed == nil, let service { follow(service) }
    }

    /// Switches to what this account sent and blocked.
    func open(_ account: String?) {
        blocked = defaults.data(forKey: Self.blockedKey).flatMap { try? JSONDecoder().decode([Sharer].self, from: $0) } ?? []
        hidden = Set(defaults.stringArray(forKey: Self.hiddenKey) ?? [])
        sent?.cancel()
        submissions = []
        guard let account, let service else { return }
        sent = Task { [weak self] in
            for await list in service.submissions(of: account) {
                guard let self, !Task.isCancelled else { return }
                self.submissions = list
                self.noticeDecisions()
                await self.fixNames()
            }
        }
    }

    private func noticeDecisions() {
        var seen = defaults.dictionary(forKey: Self.statusKey) as? [String: String] ?? [:]
        for item in submissions {
            if seen[item.id.uuidString] == Submission.Status.waiting.rawValue, item.status == .live || item.status == .rejected { decided = item }
            seen[item.id.uuidString] = item.status.rawValue
        }
        defaults.set(seen, forKey: Self.statusKey)
    }

    /// Poses keep a copy of the username, and an old one could soon belong to someone else. Tried again whenever the list loads.
    func fixNames() async {
        guard let username = username() else { return }
        let old = submissions.filter { $0.username != nil && $0.username != username }.map(\.id)
        if !old.isEmpty { try? await service?.rename(old, to: username) }
    }

    // MARK: Photos

    private func file(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).jpg") }
    private func labelsFile(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).labels") }

    private func readLabels(_ id: UUID) -> [String: Double]? {
        guard let data = try? Data(contentsOf: labelsFile(id)) else { return nil }
        return try? JSONDecoder().decode([String: Double].self, from: data)
    }

    private func saveLabels(_ classified: [String: Double], for id: UUID) {
        labels[id] = classified
        if let encoded = try? JSONEncoder().encode(classified) {
            try? encoded.write(to: labelsFile(id), options: .lockedWithPhone)
        }
    }

    func image(for id: UUID) -> UIImage? {
        if let known = images.object(forKey: id as NSUUID) { return known }
        guard let image = UIImage(contentsOfFile: file(id).path) else { return nil }
        ImportedStickers.link(image, to: file(id).deletingPathExtension().appendingPathExtension("sticker"))
        images.setObject(image, forKey: id as NSUUID)
        return image
    }

    func load(_ id: UUID) async {
        guard image(for: id) == nil, let service, loading.insert(id).inserted else { return }
        defer { loading.remove(id) }
        guard let data = try? await service.photo(of: id) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file(id), options: .lockedWithPhone)
        loaded.insert(id)
        if labels[id] == nil {
            let classified = await Task.detached(priority: .utility) { ReferenceSearch.classify(data) }.value
            saveLabels(classified, for: id)
        }
    }

    func fillMissingLabels() async {
        let missing = poses.filter { labels[$0.id] == nil && FileManager.default.fileExists(atPath: file($0.id).path) }
        for pose in missing {
            if let cached = readLabels(pose.id) {
                labels[pose.id] = cached
                continue
            }
            let url = file(pose.id)
            let classified = await Task.detached(priority: .utility) {
                (try? Data(contentsOf: url)).map(ReferenceSearch.classify) ?? [:]
            }.value
            saveLabels(classified, for: pose.id)
        }
    }

    private func forgetPhotos(except kept: Set<UUID>) {
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), !kept.contains(id) else { continue }
            images.removeObject(forKey: id as NSUUID)
            ImportedStickers.forget(file)
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: Sharing

    func standing() async throws -> SharingStanding { try await live().standing() }
    func agree() async throws { try await live().agree() }

    /// Throws `SharingError.blocked` when the photo shows nudity, hate or violence. A photo that couldn't be checked isn't sent either.
    func send(_ photo: UIImage, place: String, showingName: Bool) async throws {
        let submission = Submission(id: UUID(), place: place, username: showingName ? username() : nil), check = check
        let data = try await Task.detached {
            if let kind = try check(photo) { throw SharingError.blocked(kind) }
            return try SharedPhoto.data(from: photo)
        }.value
        try await live().send(submission, photo: data)
    }

    func remove(_ id: UUID) async throws { try await live().remove(id) }

    // MARK: Staying safe

    func report(_ report: PoseReport) async throws {
        try await live().report(report)
        guard let pose = report.pose else { return }
        hidden.insert(pose.uuidString)
        defaults.set(hidden.sorted(), forKey: Self.hiddenKey)
    }

    func block(_ sharer: Sharer) { saveBlocked(blocked.filter { $0.author != sharer.author } + [sharer]) }
    func unblock(_ sharer: Sharer) { saveBlocked(blocked.filter { $0.author != sharer.author }) }

    private func saveBlocked(_ list: [Sharer]) {
        blocked = list
        defaults.set(try? JSONEncoder().encode(list), forKey: Self.blockedKey)
    }
}

#if DEBUG
/// Stands in for Firebase so every screen can be tried. Whatever is sent gets added after a few seconds.
@MainActor final class DemoSharing: SharingService {
    private var agreed = false
    private var sent: [Submission] = []
    private var photos: [UUID: Data] = [:]
    private var live: [SharedPose]
    private var feeds: [AsyncStream<[SharedPose]>.Continuation] = []
    private var lists: [AsyncStream<[Submission]>.Continuation] = []
    private(set) var reports: [PoseReport] = []
    private let delay: Duration
    private let review: Duration

    init(delay: Duration = .milliseconds(700), review: Duration = .seconds(8)) {
        self.delay = delay
        self.review = review
        let people = [("04405309-6a85-4b0b-b40c-20a222579b1b", "mia"), ("85cc29a6-19bc-45fd-88d8-75be4fd3e9aa", "mia"), ("801f1360-4a22-4004-b4aa-8edebcf911c2", "theo"), ("2c5dd5fe-9171-4dea-9217-6c187892611f", nil)]
        live = people.enumerated().compactMap { index, person in
            ReferenceCatalog.byPin[person.0].map {
                SharedPose(id: UUID(uuidString: "00000000-0000-4000-8000-00000000000\(index)")!, author: person.1 ?? "someone", username: person.1,
                           place: SharedPlace.guess(from: $0.id, shared: []) ?? "cafe", createdAt: Date(timeIntervalSinceNow: -Double(index) * 3600))
            }
        }
        for (pose, person) in zip(live, people) { photos[pose.id] = ReferenceCatalog.byPin[person.0]?.imageData }
    }

    private func update() {
        for feed in feeds { feed.yield(live) }
        for list in lists { list.yield(sent) }
    }

    func contact() -> AsyncStream<String?> { AsyncStream { $0.yield("help@example.com") } }
    func poses() -> AsyncStream<[SharedPose]> { AsyncStream { feeds.append($0); $0.yield(live) } }
    func submissions(of account: String) -> AsyncStream<[Submission]> { AsyncStream { lists.append($0); $0.yield(sent) } }

    func photo(of id: UUID) async throws -> Data {
        try await Task.sleep(for: delay)
        guard let data = photos[id] else { throw SharingError.unknown }
        return data
    }

    func standing() async throws -> SharingStanding { agreed ? .agreed : .new }
    func agree() async throws { agreed = true }

    func send(_ submission: Submission, photo: Data) async throws {
        try await Task.sleep(for: delay)
        photos[submission.id] = photo
        sent.insert(submission, at: 0)
        update()
        Task {
            try? await Task.sleep(for: review)
            guard let index = sent.firstIndex(where: { $0.id == submission.id }) else { return }
            sent[index].status = .live
            live.insert(SharedPose(id: submission.id, author: "me", username: sent[index].username, place: submission.place, createdAt: submission.createdAt), at: 0)
            update()
        }
    }

    func rename(_ ids: [UUID], to username: String) async throws {
        for index in sent.indices where ids.contains(sent[index].id) { sent[index].username = username }
        for index in live.indices where ids.contains(live[index].id) { live[index].username = username }
        update()
    }

    func remove(_ id: UUID) async throws {
        try await Task.sleep(for: delay)
        sent.removeAll { $0.id == id }
        live.removeAll { $0.id == id }
        update()
    }

    func report(_ report: PoseReport) async throws {
        try await Task.sleep(for: delay)
        reports.append(report)
        guard report.reason == .inPhoto else { return }
        live.removeAll { $0.id == report.pose }
        if let index = sent.firstIndex(where: { $0.id == report.pose }) { sent[index].status = .hidden }
        update()
    }
}
#endif
