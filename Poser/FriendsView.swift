import SwiftUI

/// Friends, people who asked, and the photos they sent each other.
struct FriendsPage: View {
    var symbol = "back"
    let onClose: () -> Void

    var body: some View {
        SharingGate(title: "Friends", onClose: onClose) { FriendList(symbol: symbol, onClose: onClose) }
            .navigationBarHidden(true)
    }
}

struct FriendsLink: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { FriendsPage { dismiss() } }
}

private struct FriendList: View {
    let symbol: String
    let onClose: () -> Void
    @EnvironmentObject private var friends: FriendStore
    @EnvironmentObject private var accounts: AccountStore
    @State private var username = ""
    @State private var adding = false
    @State private var busy: String?
    @State private var problem: String?
    @State private var failed: String?
    @State private var opened: FriendPhoto?
    @State private var ending: (friend: Friend, blocking: Bool)?

    var body: some View {
        SharePage(title: "Friends", symbol: symbol, onClose: onClose) {
            add
            people(.asking, "Wants to be friends")
            photos
            people(.friends, "Your friends")
            people(.asked, "Waiting for a yes")
            people(.blocked, "Blocked")
        } footer: {
            if symbol == "close" { FilledAction("Done", action: onClose) }
        }
        .animation(.poserFade, value: friends.all)
        .animation(.poserFade, value: friends.received)
        .animation(.poserFade, value: friends.sent)
        .fullScreenCover(item: $opened) { FriendPhotoPage(photo: $0) }
        .alert(ending.map { $0.blocking ? "Block @\($0.friend.username)?" : "Remove @\($0.friend.username)?" } ?? "",
               isPresented: Binding(get: { ending != nil }, set: { if !$0 { ending = nil } }), presenting: ending) { item in
            Button("Cancel", role: .cancel) {}
            Button(item.blocking ? "Block" : "Remove", role: .destructive) {
                run(item.friend) { item.blocking ? try await friends.block(item.friend) : try await friends.forget(item.friend) }
            }
        } message: { item in
            Text("Photos you sent each other are deleted for both of you.\(item.blocking ? " They can’t ask you again, and they won’t be told." : "")")
        }
        .alert("That didn’t work", isPresented: Binding(get: { failed != nil }, set: { if !$0 { failed = nil } })) {
            Button("OK") { failed = nil }
        } message: { Text(failed ?? "") }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.poser(20, .semibold)).padding(.top, 28).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
    }

    private var add: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledField("Add someone by their username") {
                TextField("", text: $username)
                    .keyboardType(.asciiCapable).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.send).onSubmit(ask)
                    .onChange(of: username) {
                        username = Username.clean(username)
                        problem = nil
                    }
                    .accessibilityLabel("Their username")
            }
            AccountProblem(text: problem)
            BusyAction(title: "Ask to be friends", busy: adding, ready: username.count >= Username.shortest, action: ask)
        }
        .padding(.top, 8)
    }

    private func ask() {
        guard !adding, username.count >= Username.shortest, let mine = accounts.account?.username else { return }
        adding = true
        problem = nil
        Task {
            defer { adding = false }
            do {
                try await friends.add(username, as: mine)
                username = ""
            } catch { problem = FriendError.message(for: error) }
        }
    }

    @ViewBuilder private func people(_ state: Friend.State, _ title: String) -> some View {
        let list = friends.all.filter { $0.state == state }
        if !list.isEmpty {
            heading(title)
            ForEach(list) { row($0) }
        }
    }

    private func row(_ friend: Friend) -> some View {
        SettingsRow {
            Text("@\(friend.username)").font(.poser(17, .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer()
            switch friend.state {
            case .asking:
                TextAction("No", color: .poserSecondary) { run(friend) { try await friends.forget(friend) } }.accessibilityLabel("Say no to @\(friend.username)")
                TextAction("Yes") { run(friend) { try await friends.accept(friend) } }.accessibilityLabel("Say yes to @\(friend.username)")
                more(friend, canRemove: false)
            case .asked: TextAction("Take back", size: 15) { run(friend) { try await friends.forget(friend) } }
            case .blocked: TextAction("Unblock", size: 15) { run(friend) { try await friends.forget(friend) } }
            case .friends: more(friend, canRemove: true)
            }
        }
        .disabled(busy != nil)
        .opacity(busy == friend.id ? 0.4 : 1)
    }

    private func more(_ friend: Friend, canRemove: Bool) -> some View {
        Menu {
            if canRemove { Button("Remove", image: .iconTrash, role: .destructive) { ending = (friend, false) } }
            Button("Block", image: .iconClose, role: .destructive) { ending = (friend, true) }
        } label: { Icon(name: "more").frame(width: 44, height: 44).contentShape(Rectangle()) }
            .tint(.poserDelete)
            .accessibilityLabel("More for @\(friend.username)")
    }

    private func run(_ friend: Friend, _ work: @escaping () async throws -> Void) {
        busy = friend.id
        Task {
            defer { busy = nil }
            do { try await work() } catch { failed = FriendError.message(for: error) }
        }
    }

    @ViewBuilder private var photos: some View {
        strip("Sent to you", friends.received)
        strip("Sent by you", friends.sent)
    }

    @ViewBuilder private func strip(_ title: String, _ photos: [FriendPhoto]) -> some View {
        if !photos.isEmpty {
            heading(title)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(photos) { photo in
                        let name = friends.name(photo.from == accounts.account?.id ? photo.to : photo.from)
                        Button { opened = photo } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Color.poserTile
                                    .overlay { if let image = friends.image(for: photo) { Image(uiImage: image).resizable().scaledToFill() } }
                                    .frame(width: 112, height: 150)
                                    .clipShape(RoundedRectangle(cornerRadius: 16))
                                Text(name).font(.poser(13, .semibold)).lineLimit(1).frame(width: 112, alignment: .leading)
                            }
                        }
                        .buttonStyle(.poser)
                        .accessibilityLabel("\(title), \(name), \(photo.createdAt.formatted(.relative(presentation: .named)))")
                        .task { await friends.load(photo) }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }
}

private struct FriendPhotoPage: View {
    let photo: FriendPhoto
    @EnvironmentObject private var friends: FriendStore
    @EnvironmentObject private var accounts: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var reporting = false
    @State private var deleting = false
    @State private var busy = false
    @State private var reported: String?
    @State private var problem: String?

    private static let reasons: [PoseReport.Reason] = [.sexual, .minor, .hate, .other]
    private var isMine: Bool { photo.from == accounts.account?.id }

    var body: some View {
        SharePage(title: friends.name(isMine ? photo.to : photo.from), onClose: { dismiss() }) {
            if let reported {
                SharingStop(pigeon: .check, title: "Thanks, we’ve got it", text: "The photo is gone for both of you, and a person will look at our copy. You can block them in Friends. Report \(reported).")
            } else {
                Group {
                    if let image = friends.image(for: photo) {
                        Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 20)).accessibilityLabel("Photo")
                    } else { ProgressView().frame(height: 300) }
                }
                .frame(maxWidth: .infinity)
                SmallText("\(isMine ? "You sent this" : "Sent to you") \(photo.createdAt.formatted(.relative(presentation: .named))). Only the two of you can see it.").padding(.top, 14)
            }
        } footer: {
            if reported != nil { FilledAction("Done") { dismiss() } } else {
                AccountProblem(text: problem)
                HStack {
                    TextAction("Delete", color: .poserDelete) { deleting = true }
                    Spacer()
                    if !isMine { TextAction("Report", color: .poserDelete) { reporting = true } }
                }
                .disabled(busy)
                .opacity(busy ? 0.4 : 1)
            }
        }
        .animation(.poserFade, value: reported)
        .task { await friends.load(photo) }
        .confirmationDialog("What’s wrong with it?", isPresented: $reporting, titleVisibility: .visible) {
            ForEach(Self.reasons, id: \.self) { reason in
                Button(reason.title) { run { reported = try await friends.report(photo, for: reason) } }
            }
        }
        .alert("Delete this photo?", isPresented: $deleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                run {
                    try await friends.delete(photo)
                    dismiss()
                }
            }
        } message: { Text("It’s deleted for both of you.") }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do { try await work() } catch { problem = FriendError.message(for: error) }
        }
    }
}

/// From a take to one friend's phone.
struct SendToFriend: View {
    let photo: UIImage
    let onClose: () -> Void

    var body: some View {
        SharingGate(title: "Send to a friend", onClose: onClose) { PickFriend(photo: photo, onClose: onClose) }
    }
}

private struct PickFriend: View {
    let photo: UIImage
    let onClose: () -> Void
    @EnvironmentObject private var friends: FriendStore
    @State private var picked: String?
    @State private var confirmed = false
    @State private var busy = false
    @State private var problem: String?
    @State private var blocked: ContentFilter.Kind?
    @State private var sentTo: Friend?
    @State private var showsFriends = false

    private var friend: Friend? { friends.friends.first { $0.id == picked } }

    var body: some View {
        SharePage(title: "Send to a friend", onClose: onClose) {
            if let blocked { BlockedPhoto(kind: blocked) } else if let sentTo {
                SharingStop(pigeon: .check, title: "Sent to @\(sentTo.username)", text: "Only the two of you can see it. You can delete it in Friends, in Settings.")
            } else { form }
        } footer: {
            if blocked != nil || sentTo != nil { FilledAction("Done", action: onClose) }
            else if friends.friends.isEmpty { FilledAction("Add a friend") { showsFriends = true } }
            else {
                AccountProblem(text: problem)
                BusyAction(title: friend.map { "Send to @\($0.username)" } ?? "Send", busy: busy, ready: confirmed && friend != nil, action: send)
            }
        }
        .animation(.poserFade, value: blocked)
        .animation(.poserFade, value: sentTo)
        .sensoryFeedback(.impact(weight: .light), trigger: sentTo)
        .fullScreenCover(isPresented: $showsFriends) { FriendsPage(symbol: "close") { showsFriends = false } }
    }

    @ViewBuilder private var form: some View {
        Image(uiImage: photo).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 20))
            .frame(maxWidth: .infinity, maxHeight: 280).accessibilityLabel("Your photo")
        if friends.friends.isEmpty {
            Text("No friends yet").font(.poser(22, .semibold)).padding(.top, 24).accessibilityAddTraits(.isHeader)
            SmallText("Add someone by their username. Once they say yes, you can send them photos.").padding(.top, 6)
        } else {
            Group {
                Text("Who is it for?").font(.poser(17, .semibold)).padding(.top, 24).accessibilityAddTraits(.isHeader)
                ForEach(friends.friends) { friend in
                    Button { picked = friend.id } label: {
                        SettingsRow {
                            Text("@\(friend.username)")
                            Spacer()
                            if picked == friend.id { PickedMark() }
                        }
                    }
                    .buttonStyle(.poser)
                    .accessibilityAddTraits(picked == friend.id ? .isSelected : [])
                }
                TextAction("Add a friend", size: 15) { showsFriends = true }
                ConfirmRow(title: "Everyone in it is an adult and said yes", on: $confirmed)
            }
            .disabled(busy)
        }
    }

    private func send() {
        guard let friend else { return }
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                try await friends.send(photo, to: friend)
                sentTo = friend
            } catch SharingError.blocked(let kind) { blocked = kind } catch { problem = SharingError.message(for: error) }
        }
    }
}
