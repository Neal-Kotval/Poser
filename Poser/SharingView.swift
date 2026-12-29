import DeclaredAgeRange
import SwiftUI

/// A title next to a round button, with the main action at the bottom.
private struct SharePage<Content: View, Footer: View>: View {
    let title: String
    var symbol = "close"
    /// More room at the top of a sheet, for its handle.
    var top: CGFloat = 9
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0, content: content)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 14) {
                ReviewCircle(symbol == "close" ? "Close" : "Back", symbol: symbol, action: onClose)
                Text(title).font(.poser(28, .bold)).tracking(-0.56).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, top)
            .padding(.bottom, 4)
            .background(Color.poserPage)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 12, content: footer).modifier(StickerBar())
        }
        .foregroundStyle(Color.poserInk)
        .background(Color.poserPage.ignoresSafeArea())
    }
}

private struct SmallText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.poser(15)).lineSpacing(2).foregroundStyle(Color.poserSecondary)
    }
}

/// A line that has to be ticked before the main button works.
private struct ConfirmRow: View {
    let title: String
    @Binding var on: Bool

    var body: some View {
        Button { on.toggle() } label: {
            HStack(spacing: 14) {
                Text(title).font(.poser(17, .semibold)).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if on { PickedMark() } else { Circle().strokeBorder(Color.poserSecondary, lineWidth: 2).frame(width: 26, height: 26) }
            }
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.poser)
        .sensoryFeedback(.selection, trigger: on)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct SharedThumbnail: View {
    let id: UUID
    @EnvironmentObject private var sharing: SharingStore

    var body: some View {
        Color.poserTile
            .overlay { if let image = sharing.image(for: id) { Image(uiImage: image).resizable().scaledToFill() } }
            .frame(width: 88, height: 112)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityHidden(true)
            .task { await sharing.load(id) }
    }
}

// MARK: Adding a pose

/// From a take to waiting for a check. Asks for an account and shows the rules only when they are still missing.
struct ShareFlow: View {
    let photo: UIImage
    let guess: String?
    @EnvironmentObject private var sharing: SharingStore
    @EnvironmentObject private var accounts: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var joined = false
    @State private var standing: SharingStanding?
    @State private var problem: String?
    @State private var sent = false

    var body: some View {
        Group {
            if !joined {
                AccountStep { dismiss() } onDone: {
                    if accounts.account?.username == nil { dismiss() } else { joined = true }
                }
            } else if sent {
                SharedPoses(symbol: "close") { dismiss() }
            } else {
                switch standing {
                case .new?: ShareRules { standing = .agreed } onClose: { dismiss() }
                case .agreed?: SendPose(photo: photo, guess: guess) { sent = true } onClose: { dismiss() }
                case .banned?:
                    SharePage(title: "Add to Poses") { dismiss() } content: {
                        Text("You can’t share poses anymore because something you shared broke the community rules. If that’s a mistake, write to \(sharing.contact ?? "us").")
                            .font(.poser(17)).lineSpacing(3)
                    } footer: { FilledAction("Done") { dismiss() } }
                case nil:
                    SharePage(title: "Add to Poses") { dismiss() } content: {
                        if let problem { Text(problem).font(.poser(17)) } else { ProgressView().frame(maxWidth: .infinity).padding(.top, 120) }
                    } footer: { if problem != nil { FilledAction("Try again") { Task { await check() } } } }
                }
            }
        }
        .transition(.opacity)
        .animation(.poserFade, value: standing)
        .animation(.poserFade, value: sent)
        .onAppear { if accounts.account?.username != nil { joined = true } }
        .task(id: joined) { if joined { await check() } }
    }

    private func check() async {
        problem = nil
        do { standing = try await sharing.standing() } catch { problem = SharingError.message(for: error) }
    }
}

private struct AccountStep: View {
    let onLeave: () -> Void
    let onDone: () -> Void
    @State private var perch = Perch()

    var body: some View {
        ZStack {
            AccountFlow(page: "account", perch: perch, onLeave: onLeave, onDone: { _ in onDone() }) {
                PerchSpot(page: "account", height: 210, perch: perch)
            }
            RoamingPigeon(perch: perch)
        }
    }
}

private struct ShareRules: View {
    let onAgree: () -> Void
    let onClose: () -> Void
    @EnvironmentObject private var sharing: SharingStore
    @Environment(\.requestAgeRange) private var requestAgeRange
    @State private var busy = false
    @State private var problem: String?
    @State private var reading: SharingText?

    var body: some View {
        SharePage(title: "Before you share", onClose: onClose) {
            Image("tourist").resizable().scaledToFit().frame(height: 128).stickerShadow()
                .frame(maxWidth: .infinity).padding(.vertical, 16).accessibilityHidden(true)
            rule("You or a friend took it", "Not a photo saved from somewhere else")
            rule("Everyone in it said yes", "That includes people behind you")
            rule("You and everyone in it are 18 or older")
            rule("No nudity, hate or violence")
        } footer: {
            AccountProblem(text: problem)
            SmallText("A person looks at every photo before anyone sees it. By agreeing you accept the terms and community rules.")
                .multilineTextAlignment(.center)
            HStack(spacing: 22) {
                TextAction("Terms", size: 15) { reading = .terms }
                TextAction("Community rules", size: 15) { reading = .rules }
            }
            .padding(.vertical, -8)
            BusyAction(title: "Agree", busy: busy, ready: true, action: agree)
        }
        .sheet(item: $reading) { text in NavigationStack { SharingTextPage(text: text) } }
    }

    private func rule(_ title: String, _ detail: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Icon(name: "check").foregroundStyle(Color.poserLink).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.poser(17, .semibold))
                if let detail { SmallText(detail) }
            }
        }
        .padding(.bottom, 18)
        .accessibilityElement(children: .combine)
    }

    private func agree() {
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                problem = await age().problem
                guard problem == nil else { return }
                try await sharing.agree()
                onAgree()
            } catch { problem = SharingError.message(for: error) }
        }
    }

    private func age() async -> AgeAnswer {
        #if DEBUG
        // Only Release builds have Apple's permission to ask, and without it the question never comes back.
        return .unknown
        #else
        do {
            switch try await requestAgeRange(ageGates: 18) {
            case .declinedSharing: return .declined
            case .sharing(let range): return AgeAnswer(from: range.lowerBound, to: range.upperBound)
            @unknown default: return .unknown
            }
        } catch {
            if #available(iOS 27.0, *), error as? AgeRangeService.Error == .declinedOnboarding { return .declined }
            return .unknown
        }
        #endif
    }
}

private struct SendPose: View {
    let photo: UIImage
    let onSent: () -> Void
    let onClose: () -> Void
    @EnvironmentObject private var sharing: SharingStore
    @EnvironmentObject private var accounts: AccountStore
    @State private var place: String?
    @State private var showsName = true
    @State private var confirmed = false
    @State private var busy = false
    @State private var problem: String?
    @State private var hasPose: Bool?

    init(photo: UIImage, guess: String?, onSent: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.photo = photo
        self.onSent = onSent
        self.onClose = onClose
        _place = State(initialValue: guess)
    }

    var body: some View {
        SharePage(title: "Add to Poses", onClose: onClose) {
            PopoutCard(image: photo)
                .frame(width: 200, height: 270)
                .frame(maxWidth: .infinity)
                .padding(.top, 56)
                .accessibilityElement()
                .accessibilityLabel("How your pose will look")
            Text("Where is it?").font(.poser(17, .semibold)).padding(.top, 28).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                HStack(spacing: 6) { ForEach(SharedPlace.all, id: \.0) { chip($0.0, $0.1) } }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollClipDisabled()
            .padding(.top, 4)
            SettingsRow {
                Toggle(isOn: $showsName) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Show my username").font(.poser(17, .semibold))
                        SmallText(showsName ? "@\(accounts.account?.username ?? "")" : "Nobody will see who shared it")
                    }
                }
                .tint(.poserBlue)
                .frame(minHeight: 64)
            }
            .padding(.top, 8)
            ConfirmRow(title: "Everyone in it is an adult and said yes", on: $confirmed)
        } footer: {
            AccountProblem(text: hasPose == false ? "We couldn’t read a pose in this one. Try another take." : problem)
            BusyAction(title: "Send", busy: busy, ready: confirmed && place != nil && hasPose == true, action: send)
            SmallText("We’ll check it first and let you know in the app.").multilineTextAlignment(.center)
        }
        .disabled(busy)
        .task {
            #if targetEnvironment(simulator)
            // Simulators can't read bodies.
            hasPose = true
            #else
            hasPose = await PoseReadings.read(PoseChoice(id: UUID(), image: photo)).value?.shotSpec.body != nil
            #endif
        }
    }

    private func chip(_ id: String, _ title: String) -> some View {
        let picked = place == id
        return Button { place = id } label: {
            Text(title).font(.poser(15, .medium)).fixedSize()
                .padding(.horizontal, 13).frame(minHeight: 38)
                .foregroundStyle(picked ? .white : Color.poserInk)
                .background(picked ? Color.poserBlue : .poserTile, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.poser)
        .sensoryFeedback(.selection, trigger: picked)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func send() {
        guard let place else { return }
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                try await sharing.send(photo, place: place, showingName: showsName)
                onSent()
            } catch { problem = SharingError.message(for: error) }
        }
    }
}

/// Everything this account sent, and what happened to it.
struct SharedPoses: View {
    var symbol = "back"
    let onClose: () -> Void
    @EnvironmentObject private var sharing: SharingStore
    @State private var removing: Submission?
    @State private var busy: UUID?
    @State private var problem: String?

    var body: some View {
        SharePage(title: "Shared poses", symbol: symbol, onClose: onClose) {
            if sharing.submissions.isEmpty {
                Text("Nothing shared yet").font(.poser(22, .semibold)).padding(.top, 24)
                Text("Open one of your shots, tap Share, then Add to Poses.")
                    .font(.poser(17)).foregroundStyle(Color.poserSecondary).padding(.top, 6)
            }
            ForEach(sharing.submissions) { row($0) }
        } footer: {
            if symbol == "close" { FilledAction("Done", action: onClose) }
        }
        .navigationBarHidden(true)
        .alert("Remove this pose?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { item in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { remove(item) }
        } message: { _ in
            Text("Nobody will be able to find it anymore. People who already used it keep the shots they took.")
        }
        .alert("Couldn’t remove it", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: { Text(problem ?? "") }
    }

    private func row(_ item: Submission) -> some View {
        HStack(spacing: 16) {
            SharedThumbnail(id: item.id)
            VStack(alignment: .leading, spacing: 3) {
                Text(title(item)).font(.poser(17, .semibold))
                SmallText(detail(item))
                TextAction(item.status == .live ? "Remove from Poses" : "Remove", size: 15) {
                    if item.status == .live { removing = item } else { remove(item) }
                }
                .disabled(busy != nil)
                .opacity(busy == item.id ? 0.4 : 1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Color.poserLine.frame(height: 1) }
        .accessibilityElement(children: .contain)
    }

    private func title(_ item: Submission) -> String {
        switch item.status {
        case .waiting: "Waiting for a check"
        case .live: "In Poses"
        case .rejected: "Not added"
        case .hidden: "Hidden for now"
        }
    }

    private func detail(_ item: Submission) -> String {
        switch item.status {
        case .waiting: "Sent \(item.createdAt.formatted(.relative(presentation: .named)))"
        case .live: "\(SharedPlace.title(item.place)). \(item.username.map { "Showing @\($0)" } ?? "Shared without your name")"
        case .rejected: item.reason ?? "It didn’t fit the community rules"
        case .hidden: "Someone in it asked us to take a look"
        }
    }

    private func remove(_ item: Submission) {
        busy = item.id
        Task {
            defer { busy = nil }
            do { try await sharing.remove(item.id) } catch { problem = SharingError.message(for: error) }
        }
    }
}

// MARK: Other people

/// Everything someone shared under one name. No followers, likes or counts.
struct SharerPage: View {
    let sharer: Sharer
    let onPick: (PoseChoice) -> Void
    @EnvironmentObject private var sharing: SharingStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var reporting = false
    @State private var blocking = false

    private var name: String { sharer.username ?? "" }
    private var poses: [SharedPose] { sharing.poses.filter { $0.author == sharer.author } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 18) {
                    Text(name.prefix(1).uppercased()).font(.poser(34, .semibold))
                        .frame(width: 84, height: 84)
                        .background(Color.poserAvatar, in: Circle())
                        .accessibilityHidden(true)
                    Text("@\(name)").font(.poser(28, .bold)).tracking(-0.56).lineLimit(1).minimumScaleFactor(0.5)
                        .accessibilityAddTraits(.isHeader)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 14, alignment: .top), count: textSize.isAccessibilitySize ? 1 : 2), spacing: 60) {
                    ForEach(poses) { card($0) }
                }
                .padding(.top, 72)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                ReviewCircle("Back", symbol: "back") { dismiss() }
                Spacer()
                if !poses.contains(where: sharing.isMine) {
                    Menu {
                        Button("Report @\(name)", image: .iconFlag, role: .destructive) { reporting = true }
                        Button("Block @\(name)", image: .iconClose, role: .destructive) { blocking = true }
                    } label: {
                        Icon(name: "more").frame(width: 46, height: 46).background(Color.poserTile, in: Circle())
                    }
                    .tint(.poserDelete)
                    .accessibilityLabel("More")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 9)
            .background(Color.poserPage)
        }
        .foregroundStyle(Color.poserInk)
        .background(Color.poserPage.ignoresSafeArea())
        .sheet(isPresented: $reporting) { ReportSheet(sharer: sharer) }
        .alert("Block @\(name)?", isPresented: $blocking) {
            Button("Cancel", role: .cancel) {}
            Button("Block", role: .destructive) {
                sharing.block(sharer)
                dismiss()
            }
        } message: {
            Text("You won’t see their poses, and they won’t be told. You can unblock them in Settings.")
        }
        // Blocked from the report, or everything they shared was taken down.
        .onChange(of: poses.isEmpty) { _, empty in if empty, !reporting { dismiss() } }
        .onChange(of: reporting) { _, open in if !open, poses.isEmpty { dismiss() } }
    }

    private func card(_ pose: SharedPose) -> some View {
        Color.clear.aspectRatio(168 / 214, contentMode: .fit)
            .overlay {
                if let image = sharing.image(for: pose.id) {
                    Button { onPick(PoseChoice(id: pose.id, image: image)) } label: {
                        PopoutCard(image: image).contentShape(.interaction, RoundedRectangle(cornerRadius: 20))
                    }
                    .buttonStyle(.poser)
                    .accessibilityLabel("Try \(pose.title)")
                } else {
                    SharedPosePlaceholder(id: pose.id)
                }
            }
    }
}

struct SharedPosePlaceholder: View {
    let id: UUID
    @EnvironmentObject private var sharing: SharingStore

    var body: some View {
        RoundedRectangle(cornerRadius: 20).fill(Color.poserTile)
            .accessibilityHidden(true)
            .task { await sharing.load(id) }
    }
}

/// The name under a shared pose in the full photo, with ways to see more or report it.
struct SharedPoseBar: View {
    let pose: SharedPose
    let onPick: (PoseChoice) -> Void
    @State private var reporting = false
    @State private var showsSharer = false

    var body: some View {
        HStack {
            if let username = pose.username {
                TextAction("More from @\(username)") { showsSharer = true }
            }
            Spacer()
            TextAction("Report", color: .poserDelete) { reporting = true }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .sheet(isPresented: $reporting) { ReportSheet(sharer: pose.sharer, pose: pose.id) }
        .fullScreenCover(isPresented: $showsSharer) {
            SharerPage(sharer: pose.sharer) { choice in
                showsSharer = false
                onPick(choice)
            }
        }
    }
}

// MARK: Reporting

struct ReportSheet: View {
    let sharer: Sharer
    /// Nil when it is about the person.
    var pose: UUID?
    @EnvironmentObject private var sharing: SharingStore
    @Environment(\.dismiss) private var dismiss
    @State private var reason: PoseReport.Reason?
    @State private var sent: PoseReport?
    @State private var busy = false
    @State private var problem: String?
    @State private var size = PresentationDetent.height(570)

    private var reasons: [PoseReport.Reason] { PoseReport.Reason.allCases.filter { pose != nil || !$0.needsContact } }

    var body: some View {
        Group {
            if let sent { done(sent) } else if let reason, reason.needsContact {
                ReportForm(reason: reason, sharer: sharer, pose: pose, busy: busy, problem: problem, onSend: send) {
                    problem = nil
                    self.reason = nil
                }
            } else { list }
        }
        .transition(.opacity)
        .animation(.poserFade, value: reason)
        .animation(.poserFade, value: sent?.id)
        .foregroundStyle(Color.poserInk)
        .presentationBackground(Color.poserPage)
        .presentationCornerRadius(36)
        .presentationDetents([.height(570), .large], selection: $size)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text(pose == nil ? "What’s wrong?" : "What’s wrong with it?").font(.poser(20, .semibold)).accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 12)
                ForEach(reasons, id: \.self) { item in
                    Button {
                        reason = item
                        if item.needsContact { size = .large } else { send(PoseReport(reason: item, sharer: sharer, pose: pose)) }
                    } label: {
                        SettingsRow {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).font(.poser(17, .semibold))
                                if item == .inPhoto { SmallText("And didn’t say yes to it") }
                            }
                            .multilineTextAlignment(.leading)
                            .padding(.vertical, 8)
                            .frame(minHeight: 62)
                            Spacer()
                            if busy, reason == item { ProgressView() } else { Icon(name: "next", size: 18).foregroundStyle(Color(white: 0.56)) }
                        }
                    }
                    .buttonStyle(.poser)
                }
                AccountProblem(text: problem).padding(.top, 14)
                SmallText(sharer.username.map { "@\($0) won’t know who reported \(pose == nil ? "them" : "it")." } ?? "Whoever shared it won’t know who reported it.")
                    .multilineTextAlignment(.center)
                    .padding(.top, 16)
            }
            .padding(.horizontal, 20)
            .padding(.top, 34)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .disabled(busy)
    }

    private func done(_ report: PoseReport) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Text("Thanks, we’ve got it").font(.poser(34, .bold)).tracking(-0.7).accessibilityAddTraits(.isHeader)
            Text(outcome(report)).font(.poser(17)).lineSpacing(3)
            SmallText("Report \(report.id)").textSelection(.enabled)
            Spacer()
            if let username = sharer.username, !sharing.isBlocked(sharer.author) {
                FilledAction("Block @\(username)", quiet: true) {
                    sharing.block(sharer)
                    dismiss()
                }
            }
            FilledAction("Done") { dismiss() }
        }
        .multilineTextAlignment(.center)
        .padding(20)
        .frame(maxWidth: 540)
        .frame(maxWidth: .infinity)
    }

    private func outcome(_ report: PoseReport) -> String {
        switch report.reason {
        case .inPhoto: "The photo is hidden from everyone. We’ll email you when we decide."
        case .myPhoto: "You won’t see it again. We’ll look into it and email you."
        default: report.pose == nil ? "We’ll take a look." : "You won’t see it again, and we’ll take a look."
        }
    }

    private func send(_ report: PoseReport) {
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                try await sharing.report(report)
                sent = report
            } catch { problem = SharingError.message(for: error) }
        }
    }
}

private struct ReportForm: View {
    let reason: PoseReport.Reason
    let sharer: Sharer
    let pose: UUID?
    let busy: Bool
    let problem: String?
    let onSend: (PoseReport) -> Void
    let onBack: () -> Void
    @State private var name = ""
    @State private var email = ""
    @State private var intimate = false
    @State private var forSomeoneElse = false
    @State private var confirmed = false

    private var ready: Bool {
        confirmed && !name.trimmingCharacters(in: .whitespaces).isEmpty && email.contains("@") && email.count > 3
    }

    var body: some View {
        SharePage(title: reason.title, symbol: "back", top: 24, onClose: onBack) {
            HStack(spacing: 16) {
                if let pose { SharedThumbnail(id: pose) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(reason == .inPhoto ? "We’ll hide it from everyone now" : "Tell us who to reply to").font(.poser(17, .semibold))
                    SmallText(reason == .inPhoto ? "It stays hidden while we check." : "We’ll check it and email you.")
                }
            }
            .padding(.bottom, 12)
            if reason == .inPhoto {
                SettingsRow {
                    Toggle(isOn: $intimate) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("It’s a nude or sexual photo").font(.poser(17, .semibold))
                            SmallText("We remove these, and any copies we know of, within 48 hours")
                        }
                    }
                    .tint(.poserBlue).padding(.vertical, 10)
                }
            }
            LabeledField("Your full name") {
                TextField("", text: $name).textContentType(.name).autocorrectionDisabled().accessibilityLabel("Your full name")
            }
            .padding(.top, 16)
            LabeledField("Email") {
                TextField("", text: $email).textContentType(.emailAddress).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityLabel("Email")
            }
            .padding(.top, 14)
            SettingsRow { Toggle("I’m reporting for someone else", isOn: $forSomeoneElse).font(.poser(17, .semibold)).tint(.poserBlue).frame(minHeight: 60) }
                .padding(.top, 8)
            ConfirmRow(title: statement, on: $confirmed)
        } footer: {
            AccountProblem(text: problem)
            SmallText("We only use this to handle your report.")
            BusyAction(title: "Send report", busy: busy, ready: ready) {
                onSend(PoseReport(reason: reason, sharer: sharer, pose: pose, name: String(name.trimmingCharacters(in: .whitespaces).prefix(100)),
                                  email: String(email.trimmingCharacters(in: .whitespaces).prefix(200)), intimate: intimate, forSomeoneElse: forSomeoneElse))
            }
        }
        .disabled(busy)
    }

    private var statement: String {
        switch (reason, forSomeoneElse) {
        case (.inPhoto, false): "It was shared without my OK"
        case (.inPhoto, true): "It was shared without their OK, and I can speak for them"
        case (_, false): "I took it, and it was shared without my OK"
        case (_, true): "It was shared without the owner’s OK, and I can speak for them"
        }
    }
}

// MARK: Settings

struct SafetySettings: View {
    @EnvironmentObject private var sharing: SharingStore
    @EnvironmentObject private var accounts: AccountStore

    var body: some View {
        SettingsPage(title: "Privacy and safety") {
            VStack(alignment: .leading, spacing: 0) {
                heading("Sharing")
                if accounts.account != nil {
                    NavigationLink { SharedPosesLink() } label: { SettingsLink("Shared poses", value: count(sharing.submissions.count)) }
                }
                NavigationLink { BlockedPeople() } label: { SettingsLink("Blocked people", value: count(sharing.blocked.count)) }
                heading("Get help")
                NavigationLink { SharingTextPage(text: .reporting) } label: { SettingsLink("Report a photo") }
                NavigationLink { SharingTextPage(text: .copyright) } label: { SettingsLink("Report a copyright problem") }
                if let contact = sharing.contact, let mail = URL(string: "mailto:\(contact)") {
                    Link(destination: mail) { SettingsLink("Contact us", value: contact) }
                }
                heading("The rules")
                NavigationLink { SharingTextPage(text: .rules) } label: { SettingsLink("Community rules") }
                NavigationLink { SharingTextPage(text: .terms) } label: { SettingsLink("Terms") }
            }
        }
    }

    private func count(_ number: Int) -> String? { number == 0 ? nil : "\(number)" }

    private func heading(_ title: String) -> some View {
        Text(title).font(.poser(20, .semibold)).accessibilityAddTraits(.isHeader).padding(.top, 22)
    }
}

private struct SharedPosesLink: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { SharedPoses { dismiss() } }
}

private struct BlockedPeople: View {
    @EnvironmentObject private var sharing: SharingStore

    var body: some View {
        SettingsPage(title: "Blocked people") {
            if sharing.blocked.isEmpty {
                Text("You haven’t blocked anyone.").font(.poser(17)).foregroundStyle(Color.poserSecondary).padding(.top, 14)
            }
            ForEach(sharing.blocked) { sharer in
                SettingsRow {
                    Text(sharer.username.map { "@\($0)" } ?? "Someone without a name")
                    Spacer()
                    TextAction("Unblock", size: 15) { sharing.unblock(sharer) }
                }
            }
        }
    }
}

/// Written by us in plain words, not by a lawyer.
enum SharingText: String, Identifiable {
    case rules, terms, reporting, copyright

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rules: "Community rules"
        case .terms: "Terms"
        case .reporting: "Report a photo"
        case .copyright: "Report a copyright problem"
        }
    }

    func text(contact: String) -> String {
        switch self {
        case .rules: """
            Only share photos you or a friend took. Don’t share photos saved from somewhere else.

            Everyone in the photo has to be 18 or older and has to have said yes, including anyone in the background who can be recognized.

            No nudity or sexual photos, hate, bullying, violence, weapons or drugs. Nothing that shows an address, a license plate or anything else private.

            Software looks for things like nudity first, and then a person checks every photo before it’s added. We remove photos that break these rules, and people who keep breaking them can’t share anymore.
            """
        case .terms: """
            You have to be 18 or older to share a pose.

            You keep the rights to your photos. When you share one, you let Poser store it, show it to people using the app, and let them use it as a guide for their own photos. That ends when you remove it.

            You’re responsible for having the right to share a photo and a yes from everyone in it.

            We can turn down or remove any photo, and stop anyone from sharing who breaks the community rules.

            Questions go to \(contact).
            """
        case .reporting: """
            Hold a photo in Poses and tap Report. While the camera is open, tap the small sticker at the top and then Report. You don’t need an account, and nobody finds out who reported it.

            If you’re in the photo and didn’t say yes to it, choose “I’m in this photo”. It’s hidden from everyone right away while we check.

            If it’s a nude or sexual photo shared without your OK, turn that on in the form. We remove the photo, and any copies we know of, within 48 hours of your report. You can also report for someone else if you can speak for them.

            Can’t find the photo, or know someone without the app? Anyone can report it at poser-d7d98.web.app/report, or write to \(contact).
            """
        case .copyright: """
            Hold the photo in Poses, tap Report and choose “It’s a photo I took”.

            You can also write to \(contact). Include your name and address, which photo it is, where the original can be seen, that you believe it was shared without permission, and that what you say is true and you own the photo or can speak for whoever does.
            """
        }
    }
}

struct SharingTextPage: View {
    let text: SharingText
    @EnvironmentObject private var sharing: SharingStore

    var body: some View {
        SettingsPage(title: text.title) {
            Text(text.text(contact: sharing.contact ?? "us")).font(.poser(17)).lineSpacing(3).padding(.top, 14)
        }
    }
}
