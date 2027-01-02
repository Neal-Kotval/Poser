import FirebaseFirestore

/// Friends and the photos they send each other, kept in Firestore like shared poses. `friendships/{a_b}` is named after both accounts,
/// `sends/{id}` says who sent what to whom, and `sentPhotos/{id}` has the photo. See `firestore.rules`.
extension FirebaseSharing: FriendService {
    private func friendship(with friend: String) throws -> DocumentReference {
        document("friendships", try [me(), friend].sorted().joined(separator: "_"))
    }

    func friends(of account: String) -> AsyncStream<[Friend]> {
        listen(to: database.collection("friendships").whereField("members", arrayContains: account)) { Self.friend($0, $1, of: account) }
    }

    nonisolated static func friend(_ id: String, _ data: [String: Any], of account: String) -> Friend? {
        // Whoever was blocked isn't a member anymore, so the name of the document says who it is.
        guard let other = id.split(separator: "_").map(String.init).first(where: { $0 != account }),
              let username = (data["names"] as? [String: String])?[other], let from = data["from"] as? String else { return nil }
        let state: Friend.State
        switch data["status"] as? String {
        case "friends": state = .friends
        case "asked": state = from == account ? .asked : .asking
        case "blocked": state = .blocked
        default: return nil
        }
        return Friend(id: other, username: username, state: state)
    }

    func photos(to account: String) -> AsyncStream<[FriendPhoto]> { photos("to", account) }
    func photos(from account: String) -> AsyncStream<[FriendPhoto]> { photos("from", account) }

    private func photos(_ side: String, _ account: String) -> AsyncStream<[FriendPhoto]> {
        listen(to: database.collection("sends").whereField(side, isEqualTo: account)) { id, data in
            guard let id = UUID(uuidString: id), let from = data["from"] as? String, let to = data["to"] as? String,
                  let created = data["createdAt"] as? Timestamp else { return nil }
            return FriendPhoto(id: id, from: from, to: to, createdAt: created.dateValue())
        }
    }

    func find(_ username: String) async throws -> String? {
        try await reporting { try await document("usernames", username).getDocument(source: .server).data()?["uid"] as? String }
    }

    func ask(_ friend: Friend, as username: String) async throws {
        let id = try me(), entry = try friendship(with: friend.id)
        let fields: [String: Any] = ["members": [id, friend.id].sorted(), "from": id, "names": [id: username, friend.id: friend.username],
                                     "status": "asked", "createdAt": FieldValue.serverTimestamp()]
        try await write { $0.setData(fields, forDocument: entry) }
    }

    func accept(_ friend: Friend) async throws {
        let entry = try friendship(with: friend.id)
        try await write { $0.updateData(["status": "friends"], forDocument: entry) }
    }

    func block(_ friend: Friend) async throws {
        let id = try me(), entry = try friendship(with: friend.id)
        try await write { $0.updateData(["status": "blocked", "from": id, "members": [id]], forDocument: entry) }
    }

    func forget(_ friend: Friend) async throws {
        let entry = try friendship(with: friend.id)
        try await write { $0.deleteDocument(entry) }
    }

    func rename(for friends: [Friend], to username: String) async throws {
        let id = try me()
        for friend in friends {
            let entry = try friendship(with: friend.id)
            try await write { $0.updateData([FieldPath(["names", id]): username], forDocument: entry) }
        }
    }

    private func papers(of photo: UUID) -> [DocumentReference] { ["sends", "sentPhotos"].map { document($0, photo.uuidString) } }

    func send(_ photo: Data, to friend: Friend) async throws {
        let id = try me(), papers = papers(of: UUID())
        try await write {
            $0.setData(["from": id, "to": friend.id, "createdAt": FieldValue.serverTimestamp()], forDocument: papers[0])
            $0.setData(["jpeg": photo], forDocument: papers[1])
        }
    }

    func jpeg(of photo: FriendPhoto) async throws -> Data {
        try await reporting {
            guard let jpeg = try await papers(of: photo.id)[1].getDocument().data()?["jpeg"] as? Data else { throw SharingError.unknown }
            return jpeg
        }
    }

    func delete(_ photo: FriendPhoto) async throws {
        let papers = papers(of: photo.id)
        try await write { change in papers.forEach { change.deleteDocument($0) } }
    }

    func report(_ photo: FriendPhoto, for reason: PoseReport.Reason) async throws -> String {
        let number = PoseReport(reason: reason, sharer: Sharer(author: "", username: nil)).id
        let papers = papers(of: photo.id), entry = document("reports", number), evidence = document("evidence", number)
        try await write { change in
            guard let jpeg = try change.getDocument(papers[1]).data()?["jpeg"] as? Data else { throw SharingError.unknown }
            change.setData(["reason": reason.rawValue, "sender": photo.from, "status": "open", "createdAt": FieldValue.serverTimestamp()], forDocument: entry)
            change.setData(["jpeg": jpeg, "send": photo.id.uuidString], forDocument: evidence)
            papers.forEach { change.deleteDocument($0) }
        }
        return number
    }

    /// For when they delete their account.
    func removeFriends() async throws {
        let id = try me()
        try await reporting {
            for side in ["from", "to"] {
                for entry in try await database.collection("sends").whereField(side, isEqualTo: id).getDocuments(source: .server).documents {
                    guard let photo = UUID(uuidString: entry.documentID) else { continue }
                    try await delete(FriendPhoto(id: photo, from: "", to: ""))
                }
            }
            for entry in try await database.collection("friendships").whereField("members", arrayContains: id).getDocuments(source: .server).documents {
                try await entry.reference.delete()
            }
        }
    }
}
