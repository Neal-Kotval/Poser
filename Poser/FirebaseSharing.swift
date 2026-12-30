import FirebaseAuth
import FirebaseCore
import FirebaseFirestore

/// Shared poses kept in Firestore, photos included, because the project has no paid file storage. `submissions/{id}` is private
/// and says who sent it. `poses/{id}` is what everyone sees, and only a reviewer can add one. See `firestore.rules` and `web/review.html`.
@MainActor final class FirebaseSharing: SharingService {
    /// Raise this when the rules people agree to change, and everyone is asked again.
    private static let rulesVersion = 1
    /// shortcut: only the newest poses are loaded, load more while scrolling once a place has more than it can show.
    private static let most = 100

    private let auth: Auth
    private let database: Firestore

    convenience init?() {
        guard FirebaseAccounts.connect() else { return nil }
        self.init(auth: .auth(), database: .firestore())
    }

    init(auth: Auth, database: Firestore) {
        self.auth = auth
        self.database = database
    }

    private func document(_ collection: String, _ id: String) -> DocumentReference { database.collection(collection).document(id) }

    private func me() throws -> String {
        guard let id = auth.currentUser?.uid else { throw SharingError.unknown }
        return id
    }

    // MARK: Reading

    func contact() -> AsyncStream<String?> {
        let settings = document("config", "sharing")
        return AsyncStream { stream in
            let listener = settings.addSnapshotListener { snapshot, _ in
                let data = snapshot?.data()
                // Apple asks for a way to reach us, so sharing stays off without one.
                let contact = data?["contact"] as? String
                stream.yield(data?["on"] as? Bool == true && contact?.isEmpty == false ? contact : nil)
            }
            stream.onTermination = { _ in listener.remove() }
        }
    }

    func poses() -> AsyncStream<[SharedPose]> {
        listen(to: database.collection("poses").whereField("hidden", isEqualTo: false)
            .order(by: "createdAt", descending: true).limit(to: Self.most), Self.pose)
    }

    func submissions(of account: String) -> AsyncStream<[Submission]> {
        listen(to: database.collection("submissions").whereField("uid", isEqualTo: account), Self.submission) { $0.sorted { $0.createdAt > $1.createdAt } }
    }

    private func listen<Item>(to query: Query, _ read: @escaping (String, [String: Any]) -> Item?,
                              then arrange: @escaping ([Item]) -> [Item] = { $0 }) -> AsyncStream<[Item]> {
        AsyncStream { stream in
            let listener = query.addSnapshotListener { snapshot, _ in
                guard let snapshot else { return stream.finish() }
                // Nothing saved on the phone yet doesn't mean there is nothing.
                if snapshot.metadata.isFromCache, snapshot.isEmpty { return }
                stream.yield(arrange(snapshot.documents.compactMap { read($0.documentID, $0.data(with: .estimate)) }))
            }
            stream.onTermination = { _ in listener.remove() }
        }
    }

    nonisolated static func pose(_ id: String, _ data: [String: Any]) -> SharedPose? {
        guard let id = UUID(uuidString: id), let author = data["author"] as? String, let place = data["place"] as? String,
              let created = data["createdAt"] as? Timestamp else { return nil }
        return SharedPose(id: id, author: author, username: data["username"] as? String, place: place, createdAt: created.dateValue(),
                          duo: (data["duo"] as? String).flatMap(PairShape.init))
    }

    nonisolated static func submission(_ id: String, _ data: [String: Any]) -> Submission? {
        guard let id = UUID(uuidString: id), let place = data["place"] as? String, let created = data["createdAt"] as? Timestamp,
              let status = (data["status"] as? String).flatMap(Submission.Status.init) else { return nil }
        return Submission(id: id, place: place, username: data["username"] as? String, status: status,
                          reason: data["reason"] as? String, createdAt: created.dateValue(), duo: (data["duo"] as? String).flatMap(PairShape.init))
    }

    func photo(of id: UUID) async throws -> (jpeg: Data, pair: Data?) {
        try await reporting {
            let data = try await document("photos", id.uuidString).getDocument().data()
            guard let jpeg = data?["jpeg"] as? Data else { throw SharingError.unknown }
            return (jpeg, data?["pair"] as? Data)
        }
    }

    func standing() async throws -> SharingStanding {
        let id = try me()
        return try await reporting {
            if try await document("bans", id).getDocument(source: .server).exists { return .banned }
            return try await document("sharers", id).getDocument(source: .server).data()?["version"] as? Int == Self.rulesVersion ? .agreed : .new
        }
    }

    // MARK: Writing

    func agree() async throws {
        let mine = document("sharers", try me())
        try await write { transaction in
            var data = try transaction.getDocument(mine).data() ?? ["named": UUID().uuidString, "unnamed": UUID().uuidString]
            data["version"] = Self.rulesVersion
            data["agreed"] = FieldValue.serverTimestamp()
            transaction.setData(data, forDocument: mine)
        }
    }

    func send(_ submission: Submission, photo: Data, pair: Data?) async throws {
        let id = try me(), sharer = document("sharers", id)
        let entry = document("submissions", submission.id.uuidString), picture = document("photos", submission.id.uuidString)
        try await write { transaction in
            let author = try transaction.getDocument(sharer).data()?[submission.username == nil ? "unnamed" : "named"] as? String
            var fields: [String: Any] = ["uid": id, "author": author ?? "", "username": submission.username ?? NSNull(), "place": submission.place,
                                         "status": Submission.Status.waiting.rawValue, "fingerprint": SharedPhoto.fingerprint(photo),
                                         "createdAt": FieldValue.serverTimestamp()]
            fields["duo"] = submission.duo?.rawValue
            var file = ["jpeg": photo]
            file["pair"] = pair
            transaction.setData(fields, forDocument: entry)
            transaction.setData(file, forDocument: picture)
        }
    }

    func rename(_ ids: [UUID], to username: String) async throws {
        for id in ids {
            let entry = document("submissions", id.uuidString), pose = document("poses", id.uuidString)
            try await write { transaction in
                let isPublic = try transaction.getDocument(entry).data()?["status"] as? String == Submission.Status.live.rawValue
                transaction.updateData(["username": username], forDocument: entry)
                if isPublic { transaction.updateData(["username": username], forDocument: pose) }
            }
        }
    }

    func remove(_ id: UUID) async throws { try await remove(id.uuidString) }

    private func remove(_ id: String) async throws {
        let all = ["poses", "photos", "submissions"].map { document($0, id) }
        try await write { transaction in for one in all { transaction.deleteDocument(one) } }
    }

    /// Everything this person shared, for when they delete their account.
    func removeEverything() async throws {
        let id = try me()
        try await reporting {
            for entry in try await database.collection("submissions").whereField("uid", isEqualTo: id).getDocuments(source: .server).documents {
                try await remove(entry.documentID)
            }
            try await document("sharers", id).delete()
        }
    }

    func report(_ report: PoseReport) async throws {
        let entry = document("reports", report.id)
        var data: [String: Any] = ["reason": report.reason.rawValue, "author": report.sharer.author, "status": "open", "createdAt": FieldValue.serverTimestamp()]
        if let pose = report.pose { data["pose"] = pose.uuidString }
        if report.reason.needsContact {
            data.merge(["name": report.name, "email": report.email, "intimate": report.intimate, "forSomeoneElse": report.forSomeoneElse]) { $1 }
        }
        guard report.reason == .inPhoto, let id = report.pose?.uuidString else {
            return try await write { $0.setData(data, forDocument: entry) }
        }
        let pose = document("poses", id), submission = document("submissions", id)
        do {
            try await write { transaction in
                transaction.setData(data, forDocument: entry)
                transaction.updateData(["hidden": true, "report": report.id], forDocument: pose)
                transaction.updateData(["status": Submission.Status.hidden.rawValue], forDocument: submission)
            }
        } catch SharingError.unknown {
            // Someone else's report may have hidden it a moment ago. This one still has to arrive.
            try await write { $0.setData(data, forDocument: entry) }
        }
    }

    /// A transaction fails without a connection. A plain write would wait for one without ever saying so.
    private func write(_ work: @escaping (Transaction) throws -> Void) async throws {
        try await reporting {
            _ = try await database.runTransaction { transaction, failure in
                do { try work(transaction) } catch { failure?.pointee = error as NSError }
                return nil
            }
        }
    }

    private func reporting<Result>(_ work: () async throws -> Result) async throws -> Result {
        do { return try await work() } catch let error as SharingError { throw error } catch {
            let error = error as NSError
            throw error.domain == FirestoreErrorDomain && error.code == FirestoreErrorCode.unavailable.rawValue ? SharingError.offline : SharingError.unknown
        }
    }
}
