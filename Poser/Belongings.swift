import Foundation

/// The shots, saved poses, stickers and profile that are open. Each account has its own on the phone, and so does nobody being logged in.
@MainActor final class Belongings {
    static let shared: Belongings = {
        let belongings = Belongings(accounts: .standard, sharing: .standard, friends: .standard, shelves: Shelves())
        #if DEBUG
        if belongings.shelves.open == nil, ProcessInfo.processInfo.arguments.contains("-PoserDemoProfile") {
            belongings.shoots.seedDemo()
            belongings.profile.seedDemo()
        }
        let arguments = ProcessInfo.processInfo.arguments
        if let option = arguments.firstIndex(of: "-PoserAddDuoShot"), let name = arguments.dropFirst(option + 1).first { belongings.shoots.addDemoDuo(name) }
        #endif
        return belongings
    }()

    let accounts: AccountStore
    let shoots: ShootStore
    let inspiration: InspirationStore
    let profile: UserProfileStore
    let bookmarks: ReferenceLikeStore
    let sharing: SharingStore
    let friends: FriendStore
    private let shelves: Shelves
    /// What other accounts on this phone have put away. Only looked up while nobody is logged in.
    private(set) var hidden: Shelves.Hidden

    init(accounts: AccountStore, sharing: SharingStore? = nil, friends: FriendStore? = nil, shelves: Shelves) {
        shelves.catchUp(with: accounts.account?.id)
        self.accounts = accounts
        self.shelves = shelves
        hidden = shelves.hidden
        shoots = ShootStore(folder: shelves.folder("Shoots"))
        inspiration = InspirationStore(folder: shelves.folder("Inspiration"))
        profile = UserProfileStore(folder: shelves.folder("Profile"))
        bookmarks = ReferenceLikeStore(defaults: shelves.defaults)
        let sharing = sharing ?? SharingStore(service: nil, defaults: shelves.defaults)
        self.sharing = sharing
        sharing.username = { [weak accounts] in accounts?.account?.username }
        self.friends = friends ?? FriendStore(service: nil, defaults: shelves.defaults)
        accounts.belongings = self
        sharing.open(shelves.open)
        self.friends.open(shelves.open)
    }

    /// What was saved while nobody was logged in, or nil when there is nothing to ask about.
    var unclaimed: String? { shelves.open == nil ? nil : shelves.contents(of: nil) }

    func open(_ account: String?) {
        shoots.finishDeletion()
        shelves.show(account)
        reload()
    }

    func move(from: String?, to: String?) throws {
        shoots.finishDeletion()
        defer { reload() }
        try shelves.move(from: from, to: to)
    }

    private func reload() {
        hidden = shelves.hidden
        shoots.open(shelves.folder("Shoots"))
        inspiration.open(shelves.folder("Inspiration"))
        profile.open(shelves.folder("Profile"))
        bookmarks.reload()
        sharing.open(shelves.open)
        friends.open(shelves.open)
    }
}

/// Where each account's things are kept. Nobody being logged in is nil, and uses the folders from before there were accounts.
@MainActor final class Shelves {
    private static let openKey = "poser.openAccount"
    private static let searches = "poser.recentSearches"
    /// Settings that each account has its own of.
    private static let kept = [ReferenceLikeStore.key, ReferenceLikeStore.boardsKey, searches, SharingStore.blockedKey, SharingStore.hiddenKey]

    let defaults: UserDefaults
    private let root: URL
    private let files = FileManager.default
    private(set) var open: String?

    init(root: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!, defaults: UserDefaults = .standard) {
        self.root = root
        self.defaults = defaults
        open = defaults.string(forKey: Self.openKey)
    }

    func folder(_ name: String) -> URL { folder(name, of: open) }

    private func home(_ account: String) -> URL { root.appendingPathComponent("Accounts").appendingPathComponent(account, isDirectory: true) }

    private func folder(_ name: String, of account: String?) -> URL {
        (account.map(home) ?? root).appendingPathComponent(name, isDirectory: true)
    }

    /// The app reads the plain key, so whatever isn't open is put away under a longer one.
    private func key(_ name: String, of account: String?) -> String { account == open ? name : "\(name).\(account ?? "nobody")" }

    /// Run as the app opens, in case who is logged in changed without the app being told.
    func catchUp(with account: String?) {
        if let account {
            guard account != open else { return }
            // They logged in before accounts had their own folders, so everything here is theirs.
            if open == nil, !files.fileExists(atPath: home(account).path) { try? move(from: nil, to: account) }
            show(account)
        } else if let open {
            // Firebase ended it, maybe because the account was deleted on another phone. Hiding the photos could lose them for good.
            do { try move(from: open, to: nil) } catch { return }
            show(nil)
        }
    }

    func show(_ account: String?) {
        guard account != open else { return }
        for name in Self.kept {
            let next = defaults.object(forKey: key(name, of: account))
            defaults.set(defaults.object(forKey: name), forKey: "\(name).\(open ?? "nobody")")
            defaults.set(next, forKey: name)
        }
        open = account
        defaults.set(account, forKey: Self.openKey)
    }

    enum Hidden { case nothing, account, shots }

    var hidden: Hidden {
        guard open == nil, let accounts = try? files.contentsOfDirectory(atPath: root.appendingPathComponent("Accounts").path), !accounts.isEmpty else { return .nothing }
        return accounts.contains { !shots(of: $0).isEmpty } ? .shots : .account
    }

    private func shots(of account: String?) -> [CompletedShot] {
        (try? read(CompletedShot.self, folder("Shoots", of: account).appendingPathComponent("shots.json"))) ?? []
    }

    func contents(of account: String?) -> String? {
        let shots = shots(of: account).count
        let imports = (try? read(InspirationItem.self, folder("Inspiration", of: account).appendingPathComponent("library.json")).count) ?? 0
        let saved = imports + (defaults.stringArray(forKey: key(ReferenceLikeStore.key, of: account)) ?? []).count
        var parts: [String] = []
        if shots > 0 { parts.append(shots == 1 ? "1 shot" : "\(shots) shots") }
        if saved > 0 { parts.append(saved == 1 ? "1 saved pose" : "\(saved) saved poses") }
        return parts.isEmpty ? nil : parts.joined(separator: " and ")
    }

    /// Safe to stop or fail anywhere and run again. Nothing is removed until it is listed in its new place.
    func move(from: String?, to: String?) throws {
        try combine("Shoots", "shots.json", from: from, to: to, with: Self.join)
        try combine("Inspiration", "library.json", from: from, to: to) { (mine: [InspirationItem], new: [InspirationItem]) in
            (mine + new).sorted { $0.createdAt > $1.createdAt }
        }
        try moveProfile(from: from, to: to)

        let likes = Set([from, to].flatMap { defaults.stringArray(forKey: key(ReferenceLikeStore.key, of: $0)) ?? [] })
        defaults.set(likes.sorted(), forKey: key(ReferenceLikeStore.key, of: to))
        let boards = [to, from].flatMap { ReferenceLikeStore.boards(in: defaults, key: key(ReferenceLikeStore.boardsKey, of: $0)) }
        if !boards.isEmpty { defaults.set(try JSONEncoder().encode(boards), forKey: key(ReferenceLikeStore.boardsKey, of: to)) }
        var searches: [String] = []
        for account in [to, from] {
            let saved = defaults.data(forKey: key(Self.searches, of: account)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
            searches += saved.filter { !searches.contains($0) }
        }
        defaults.set(try JSONEncoder().encode(Array(searches.prefix(8))), forKey: key(Self.searches, of: to))
        // Whoever was blocked stays blocked.
        let blocked = [to, from].flatMap { account in
            defaults.data(forKey: key(SharingStore.blockedKey, of: account)).flatMap { try? JSONDecoder().decode([Sharer].self, from: $0) } ?? []
        }
        var known: Set<String> = []
        if !blocked.isEmpty { defaults.set(try JSONEncoder().encode(blocked.filter { known.insert($0.author).inserted }), forKey: key(SharingStore.blockedKey, of: to)) }
        let hidden = Set([from, to].flatMap { defaults.stringArray(forKey: key(SharingStore.hiddenKey, of: $0)) ?? [] })
        if !hidden.isEmpty { defaults.set(hidden.sorted(), forKey: key(SharingStore.hiddenKey, of: to)) }
        for name in Self.kept { defaults.removeObject(forKey: key(name, of: from)) }
        if let from { try? files.removeItem(at: home(from)) }
    }

    private func combine<Item: Codable & Identifiable>(_ name: String, _ index: String, from: String?, to: String?,
                                                       with join: ([Item], [Item]) -> [Item]) throws {
        let source = folder(name, of: from), target = folder(name, of: to)
        guard files.fileExists(atPath: source.path) else { return }
        guard files.fileExists(atPath: target.path) else {
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            return try files.moveItem(at: source, to: target)
        }
        let list = target.appendingPathComponent(index)
        let mine = try read(Item.self, list)
        let known = Set(mine.map(\.id))
        let new = try read(Item.self, source.appendingPathComponent(index)).filter { !known.contains($0.id) }
        for file in try files.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) where file.lastPathComponent != index {
            let copy = target.appendingPathComponent(file.lastPathComponent)
            if !files.fileExists(atPath: copy.path) { try files.copyItem(at: file, to: copy) }
        }
        try JSONEncoder().encode(join(mine, new)).write(to: list, options: .lockedWithPhone)
        try files.removeItem(at: source)
    }

    /// Throws for a list that is there but can't be read, so its photos are never taken for none.
    private func read<Item: Decodable>(_ type: Item.Type, _ url: URL) throws -> [Item] {
        guard files.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([Item].self, from: Data(contentsOf: url))
    }

    /// New stickers go on top of the page, and a best take that was already picked stays the best.
    private static func join(_ mine: [CompletedShot], _ new: [CompletedShot]) -> [CompletedShot] {
        let top = (mine.compactMap(\.placement?.order).max() ?? -1) + 1
        let old = Set(mine.map(\.id))
        let decided = Set(ShotOuting.group(mine + new).flatMap(\.poses)
            .filter { $0.takes.contains { $0.isBest == true && old.contains($0.id) } }.flatMap(\.takes).map(\.id))
        let added = new.map { shot in
            var shot = shot
            shot.placement?.order += top
            if decided.contains(shot.id) { shot.isBest = false }
            return shot
        }
        return (mine + added).sorted { $0.createdAt > $1.createdAt }
    }

    /// There is only one name and picture, so the account's wins.
    private func moveProfile(from: String?, to: String?) throws {
        let source = folder("Profile", of: from), target = folder("Profile", of: to)
        guard files.fileExists(atPath: source.path) else { return }
        if files.fileExists(atPath: target.path) {
            if from == nil { return try files.removeItem(at: source) }
            try files.removeItem(at: target)
        }
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.moveItem(at: source, to: target)
    }
}
