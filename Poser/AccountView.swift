import SwiftUI

/// Signing up or logging in, then a name and username for new people. Used in the first run and from Settings.
struct AccountFlow<Art: View>: View {
    private enum Step { case methods, email, setup }

    var loggingIn = false
    var leaveTitle = "Not now"
    var shown = true
    /// Where the pigeon stands on the first page. The art holds its spot.
    let page: String
    let perch: Perch
    let onLeave: () -> Void
    let onDone: (_ isNew: Bool) -> Void
    @ViewBuilder let art: () -> Art

    @EnvironmentObject private var accounts: AccountStore
    @EnvironmentObject private var profile: UserProfileStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var usingEmail = false
    @State private var settingUp = false
    @State private var busy = false
    @State private var problem: String?

    private var step: Step {
        if settingUp || accounts.account.map({ $0.username == nil }) == true { return .setup }
        return usingEmail ? .email : .methods
    }

    private var spot: String {
        switch step {
        case .methods: page
        case .email: "account-email"
        case .setup: "account-setup"
        }
    }

    var body: some View {
        Group {
            switch step {
            case .methods: methods
            case .email:
                EmailLogin(loggingIn: loggingIn, perch: perch, spot: spot) { usingEmail = false } onEnter: { entered($0) }
            case .setup:
                AccountSetup(perch: perch, spot: spot) { onDone(true) } onSave: { settingUp = true }
            }
        }
        .transition(.opacity)
        .animation(.poserFade, value: step)
        .foregroundStyle(Color.poserInk)
        .background(Color.poserPage.ignoresSafeArea())
        .onAppear { perch.fly(to: spot, animated: false) }
        .onChange(of: step) { perch.fly(to: spot, animated: !reduceMotion) }
    }

    private var methods: some View {
        GeometryReader { screen in
            ScrollView {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            AccountHeading(loggingIn ? "Log in" : "Make an account")
                            Spacer()
                            Button(leaveTitle, action: onLeave)
                            .font(.poser(17, .semibold)).foregroundStyle(Color.poserLink)
                            .frame(minWidth: 44, minHeight: 44)
                            .disabled(busy)
                        }
                        Text(loggingIn ? "Use the same one you signed up with." : "Get a username and log in on any phone. Your shots stay on this one.")
                        .font(.poser(17)).lineSpacing(3).foregroundStyle(Color.poserSecondary)
                    }
                    .rises(shown)
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    art().frame(maxWidth: .infinity, maxHeight: .infinity).padding(.vertical, 24)
                }
                .frame(minHeight: screen.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                AccountProblem(text: problem)
                method("Continue with Apple", ink: .poserPage, fill: .poserInk) {
                    Image(systemName: "apple.logo").font(.system(size: 19, weight: .medium))
                } action: { enter(with: .apple) }
                method("Continue with Google") {
                    Image("google").resizable().frame(width: 19, height: 19)
                } action: { enter(with: .google) }
                method("Continue with email") {
                    Image(systemName: "envelope").font(.system(size: 17, weight: .semibold))
                } action: {
                    problem = nil
                    usingEmail = true
                }
            }
            .disabled(busy)
            .opacity(busy ? 0.55 : 1)
            .overlay { if busy { ProgressView().controlSize(.large) } }
            .rises(shown)
            .modifier(StickerBar())
        }
    }

    private func method(_ title: String, ink: Color = .poserInk, fill: Color = .poserTile,
                        @ViewBuilder icon: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                icon().accessibilityHidden(true)
                Text(title).font(.poser(17, .semibold))
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, minHeight: 54)
            .padding(.horizontal, 16)
            .background(fill, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.poser)
    }

    private func enter(with method: Account.Method) {
        problem = nil
        busy = true
        Task {
            defer { busy = false }
            do { entered(try await accounts.signIn(with: method)) }
            catch { problem = AccountError.message(for: error) }
        }
    }

    private func entered(_ account: Account) {
        let unnamed = profile.profile.displayName == UserProfile.default.displayName
        if let name = account.name, account.username != nil || unnamed { profile.updateDisplayName(name) }
        if account.username != nil { onDone(false) }
    }
}

/// The same flow opened over Profile or Settings.
struct AccountCover: View {
    @Environment(\.dismiss) private var dismiss
    @State private var perch = Perch()

    var body: some View {
        ZStack {
            AccountFlow(page: "account", perch: perch) { dismiss() } onDone: { _ in dismiss() } art: {
                PerchSpot(page: "account", height: 210, perch: perch)
            }
            RoamingPigeon(perch: perch)
        }
    }
}

private struct EmailLogin: View {
    private enum Field { case email, password }

    @State var loggingIn: Bool
    let perch: Perch
    let spot: String
    let onBack: () -> Void
    let onEnter: (Account) -> Void

    @EnvironmentObject private var accounts: AccountStore
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var sentTo: String?
    @FocusState private var field: Field?

    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool { address.contains("@") && (loggingIn ? !password.isEmpty : password.count >= PasswordField.shortest) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AccountHeading(loggingIn ? "Log in" : "Sign up")
                LabeledField("Email") {
                    TextField("", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .focused($field, equals: .email)
                        .onSubmit { field = .password }
                        .accessibilityLabel("Email")
                }
                VStack(alignment: .leading, spacing: 8) {
                    PasswordField("Password", text: $password, isNew: !loggingIn) { submit() }
                        .focused($field, equals: .password)
                    if loggingIn {
                        Button("Forgot password?", action: reset)
                            .font(.poser(15, .semibold)).foregroundStyle(Color.poserLink)
                            .frame(minHeight: 44)
                    }
                }
                AccountProblem(text: problem)
                if let sentTo {
                    Text("If \(sentTo) has an account, a link to reset the password is on its way.")
                        .font(.poser(15)).lineSpacing(2).foregroundStyle(Color.poserSecondary)
                }
                Button {
                    problem = nil
                    sentTo = nil
                    loggingIn.toggle()
                } label: {
                    Text(loggingIn ? "Make an account instead" : "I already have an account")
                        .font(.poser(17, .semibold)).foregroundStyle(Color.poserLink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.poser)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                ReviewCircle("Back", symbol: "back", action: onBack)
                Spacer()
                PerchSpot(page: spot, height: 60, perch: perch).padding(.trailing, 8)
            }
            .padding(.horizontal, 16)
            .padding(.top, 9)
            .background(Color.poserPage)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            BusyAction(title: loggingIn ? "Log in" : "Create account", busy: busy, ready: ready, action: submit)
                .modifier(StickerBar())
        }
        .disabled(busy)
        .onAppear { field = .email }
        .onChange(of: email) { problem = nil }
        .onChange(of: password) { problem = nil }
    }

    private func submit() {
        guard ready, !busy else { return }
        run { onEnter(try await loggingIn ? accounts.logIn(email: address, password: password) : accounts.signUp(email: address, password: password)) }
    }

    private func reset() {
        guard address.contains("@") else {
            problem = "Enter your email first."
            field = .email
            return
        }
        run {
            try await accounts.resetPassword(email: address)
            sentTo = address
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        problem = nil
        sentTo = nil
        busy = true
        Task {
            defer { busy = false }
            do { try await work() } catch { problem = AccountError.message(for: error) }
        }
    }
}

private struct AccountSetup: View {
    let perch: Perch
    let spot: String
    let onDone: () -> Void
    let onSave: () -> Void

    @EnvironmentObject private var accounts: AccountStore
    @EnvironmentObject private var profile: UserProfileStore
    @State private var name = ""
    @State private var username = ""
    @State private var status = UsernameField.Status.idle
    @State private var busy = false
    @State private var problem: String?

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    AccountHeading("Pick a username")
                    Spacer()
                    Button("Not now", action: onDone)
                        .font(.poser(17, .semibold)).foregroundStyle(Color.poserLink)
                        .frame(minWidth: 44, minHeight: 44)
                }
                HStack(alignment: .bottom, spacing: 4) {
                    ProfileAvatar(image: profile.avatarImage, sticker: profile.avatarIsSticker, place: profile.profile.look?.place,
                                  tint: profile.profile.look?.tint ?? .plain,
                                  initials: trimmed.isEmpty ? "" : UserProfile.initials(trimmed), size: 84)
                    PerchSpot(page: spot, height: 72, perch: perch)
                }
                .padding(.top, profile.avatarIsSticker ? 84 * ProfileAvatar.pop : 0)
                .frame(maxWidth: .infinity)
                LabeledField("Username") { UsernameField(text: $username, status: $status) }
                UsernameNote(text: username, status: status)
                LabeledField("Name") {
                    TextField("", text: $name)
                        .textContentType(.name)
                        .submitLabel(.done)
                        .accessibilityLabel("Name")
                        .onChange(of: name) { if name.count > UserProfile.nameLimit { name = String(name.prefix(UserProfile.nameLimit)) } }
                }
                AccountProblem(text: problem)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            BusyAction(title: "Done", busy: busy, ready: !trimmed.isEmpty && UsernameField.allows(username, status), action: save)
                .modifier(StickerBar())
        }
        .disabled(busy)
        .onAppear {
            let local = profile.profile.displayName
            name = local == UserProfile.default.displayName ? accounts.account?.name ?? "" : local
        }
    }

    private func save() {
        problem = nil
        busy = true
        onSave()
        Task {
            defer { busy = false }
            do {
                try await accounts.save(name: trimmed, username: username)
                profile.updateDisplayName(trimmed)
                onDone()
            } catch AccountError.usernameTaken {
                status = .taken
            } catch {
                problem = AccountError.message(for: error)
            }
        }
    }
}

struct UsernameField: View {
    enum Status { case idle, checking, free, taken }

    @Binding var text: String
    @Binding var status: Status
    var centered = false
    @EnvironmentObject private var accounts: AccountStore
    @FocusState private var focused: Bool

    /// Still allowed while it is being checked or the check failed, since saving checks again.
    static func allows(_ text: String, _ status: Status) -> Bool { text.count >= Username.shortest && status != .taken }

    var body: some View {
        HStack(spacing: 1) {
            Text("@").foregroundStyle(Color.poserSecondary).accessibilityHidden(true)
            TextField(centered ? "username" : "", text: $text)
                .textContentType(.nickname)
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .fixedSize(horizontal: centered, vertical: false)
                .focused($focused)
                .accessibilityLabel("Username")
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onChange(of: text) { text = Username.clean(text) }
        .task(id: text) {
            guard text.count >= Username.shortest, text != accounts.account?.username else { return status = .idle }
            status = .checking
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            let free = try? await accounts.isFree(username: text)
            guard !Task.isCancelled else { return }
            status = free.map { $0 ? .free : .taken } ?? .idle
        }
    }
}

struct UsernameNote: View {
    let text: String
    let status: UsernameField.Status

    private var note: String {
        if text.count < Username.shortest { return "At least \(Username.shortest) letters, numbers or underscores." }
        return switch status {
        case .idle: " "
        case .checking: "Checking…"
        case .free: "@\(text) is free."
        case .taken: "@\(text) is taken. Try another."
        }
    }

    var body: some View {
        Text(note).font(.poser(15))
            .foregroundStyle(status == .taken ? Color.poserDelete : .poserSecondary)
            .padding(.top, -10)
            .accessibilityHidden(note == " ")
            .onChange(of: status) { if status == .free || status == .taken { AccessibilityNotification.Announcement(note).post() } }
    }
}

struct PasswordField: View {
    static let shortest = 8

    let title: String
    @Binding var text: String
    let isNew: Bool
    let onSubmit: () -> Void
    @State private var visible = false

    init(_ title: String, text: Binding<String>, isNew: Bool, onSubmit: @escaping () -> Void) {
        self.title = title
        _text = text
        self.isNew = isNew
        self.onSubmit = onSubmit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledField(title) {
                HStack {
                    Group {
                        if visible { TextField("", text: $text) } else { SecureField("", text: $text) }
                    }
                    .textContentType(isNew ? .newPassword : .password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(onSubmit)
                    .accessibilityLabel(title)
                    Button(visible ? "Hide" : "Show") { visible.toggle() }
                        .font(.poser(15, .semibold)).foregroundStyle(Color.poserLink)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel(visible ? "Hide password" : "Show password")
                }
            }
            if isNew {
                Text("At least \(Self.shortest) characters.").font(.poser(15)).foregroundStyle(Color.poserSecondary)
            }
        }
    }
}

private struct LabeledField<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.poser(15, .medium)).foregroundStyle(Color.poserSecondary).accessibilityHidden(true)
            content
                .font(.poser(17, .medium))
                .padding(.horizontal, 18).frame(minHeight: 54)
                .background(Color.poserTile, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

private struct AccountHeading: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).font(.poser(34, .bold)).tracking(-0.7).accessibilityAddTraits(.isHeader)
    }
}

private struct AccountProblem: View {
    let text: String?

    var body: some View {
        if let text {
            Text(text).font(.poser(15, .medium)).lineSpacing(2).foregroundStyle(Color.poserDelete)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onAppear { AccessibilityNotification.Announcement(text).post() }
        }
    }
}

struct BusyAction: View {
    let title: String
    let busy: Bool
    let ready: Bool
    let action: () -> Void

    var body: some View {
        FilledAction(title, action: action)
            .disabled(!ready || busy)
            .opacity(ready && !busy ? 1 : 0.55)
            .overlay(alignment: .trailing) { if busy { ProgressView().tint(.white).padding(.trailing, 22) } }
    }
}

struct AccountSettings: View {
    @EnvironmentObject private var accounts: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        SettingsPage(title: "Account") {
            if let account = accounts.account {
                VStack(alignment: .leading, spacing: 0) {
                    if let email = account.email { detail("Email", email) }
                    detail("Log in with", account.method.title)
                    if account.method == .password {
                        NavigationLink { ChangePassword() } label: { SettingsLink("Change password") }
                    }
                    Button { confirming = true } label: {
                        SettingsRow {
                            Text("Delete account").foregroundStyle(Color.poserDelete)
                            Spacer()
                            if busy { ProgressView() }
                        }
                    }
                    Text("Your shots, saved poses and stickers stay on this phone if you delete your account.")
                        .font(.poser(15)).lineSpacing(2).foregroundStyle(Color.poserSecondary)
                        .padding(.top, 10)
                }
                .padding(.top, 14)
            }
        }
        .disabled(busy)
        .alert("Delete your account?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: delete)
        } message: {
            Text(accounts.account?.username.map { "You’ll lose @\($0) and someone else can take it. You can’t undo this." } ?? "You can’t undo this.")
        }
        .alert("Your account wasn’t deleted", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: {
            Text(problem ?? "")
        }
    }

    private func detail(_ title: String, _ value: String) -> some View {
        SettingsRow {
            Text(title)
            Spacer()
            Text(value).font(.poser(17)).foregroundStyle(Color.poserSecondary).lineLimit(1).truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
    }

    private func delete() {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await accounts.deleteAccount()
                dismiss()
            } catch {
                problem = AccountError.message(for: error)
            }
        }
    }
}

private struct ChangePassword: View {
    @EnvironmentObject private var accounts: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var busy = false
    @State private var problem: String?

    private var ready: Bool { !current.isEmpty && new.count >= PasswordField.shortest }

    var body: some View {
        SettingsPage(title: "Change password") {
            VStack(alignment: .leading, spacing: 18) {
                PasswordField("Current password", text: $current, isNew: false, onSubmit: save)
                PasswordField("New password", text: $new, isNew: true, onSubmit: save)
                AccountProblem(text: problem)
                BusyAction(title: "Change password", busy: busy, ready: ready, action: save)
            }
            .padding(.top, 22)
        }
        .disabled(busy)
    }

    private func save() {
        guard ready, !busy else { return }
        problem = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                try await accounts.changePassword(from: current, to: new)
                dismiss()
            } catch AccountError.wrongLogin {
                problem = "Your current password isn’t right."
            } catch {
                problem = AccountError.message(for: error)
            }
        }
    }
}
