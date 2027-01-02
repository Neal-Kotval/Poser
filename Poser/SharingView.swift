import DeclaredAgeRange
import SwiftUI

/// Comes up into place once, the way every new page's content does.
private struct RisesIn: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content.rises(shown || reduceMotion).animation(.poserRise, value: shown).onAppear { shown = true }
    }
}

/// A sticker popping up on a page that just opened. Its place is there from the start, so nothing moves around it.
private struct PopsIn: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        let there = shown || reduceMotion
        content.scaleEffect(there ? 1 : 0.5, anchor: .bottom).opacity(there ? 1 : 0)
            .animation(.poserSlap.delay(0.12), value: shown).onAppear { shown = true }
    }
}

/// A title next to a round button, with the main action at the bottom.
struct SharePage<Content: View, Footer: View>: View {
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
                .modifier(RisesIn())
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

struct SmallText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.poser(15)).lineSpacing(2).foregroundStyle(Color.poserSecondary)
    }
}

/// A line that has to be ticked before the main button works.
struct ConfirmRow: View {
    let title: String
    @Binding var on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { withAnimation(reduceMotion ? .poserFade : .poserSlap) { on.toggle() } } label: {
            HStack(spacing: 14) {
                Text(title).font(.poser(17, .semibold)).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                ZStack {
                    Circle().strokeBorder(Color.poserSecondary, lineWidth: 2).frame(width: 26, height: 26).opacity(on ? 0 : 1)
                    if on { PickedMark().transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity)) }
                }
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
    var duo: PairShape?
    @EnvironmentObject private var sharing: SharingStore

    var body: some View {
        Color.poserTile
            .overlay { if let image = sharing.image(for: id) { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) } }
            .animation(.poserFade, value: sharing.image(for: id) != nil)
            // A wide pair would lose a person on each side.
            .frame(width: 88, height: duo == .wide ? 58 : 112)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityHidden(true)
            .task { await sharing.load(id) }
    }
}

/// Where sharing can't go on: what happened, and what they can still do.
struct SharingStop: View {
    var pigeon: PigeonView.Clip?
    let title: String
    let text: String
    var showsContact = false

    var body: some View {
        if let pigeon {
            PigeonView(pigeon, height: 128).modifier(PopsIn())
                .frame(maxWidth: .infinity).padding(.top, 40).padding(.bottom, 12)
        }
        Text(title).font(.poser(22, .semibold)).tracking(-0.4).padding(.top, 24).accessibilityAddTraits(.isHeader)
        Text(text).font(.poser(17)).lineSpacing(3).foregroundStyle(Color.poserSecondary).padding(.top, 6)
        if showsContact { ContactLink().padding(.top, 6) }
    }
}

/// The address is part of the text, for phones without Mail set up.
private struct ContactLink: View {
    /// The pose it is about, so we can find it.
    var pose: UUID?
    @EnvironmentObject private var sharing: SharingStore
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let contact = sharing.contact, let mail = URL(string: "mailto:\(contact)\(pose.map { "?subject=Shared%20pose%20\($0.uuidString)" } ?? "")") {
            TextAction("Write to \(contact)") { openURL(mail) }
        }
    }
}

/// Pink stands behind blue, the way someone does in a photo we can't read.
private struct HiddenPigeon: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            Image("pigeon-pink").resizable().scaledToFit().frame(height: 100).scaleEffect(x: -1).stickerShadow().offset(x: 34, y: -7)
            Image("pigeon-blue").resizable().scaledToFit().frame(height: 100).stickerShadow()
        }
        .padding(.trailing, 34)
        .accessibilityHidden(true)
    }
}

// MARK: Adding a pose

/// From a take to waiting for a check.
struct ShareFlow: View {
    let photo: UIImage
    let guess: String?
    /// The pair that was copied, when it was a duo pose.
    let pair: [Body3D]?
    let onAnotherTake: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sent = false

    var body: some View {
        // Not a Group, which would give every page its own copy of the animation, so none of them would see the change.
        ZStack {
            if sent {
                SharedPoses(symbol: "close") { dismiss() }
            } else {
                SharingGate(title: "Add to Poses") { dismiss() } inside: {
                    SendPose(photo: photo, guess: guess, pair: pair) { sent = true } onAnotherTake: {
                        onAnotherTake()
                        dismiss()
                    } onClose: { dismiss() }
                }
            }
        }
        .transition(.opacity)
        .animation(.poserFade, value: sent)
        .sensoryFeedback(.impact(weight: .light), trigger: sent)
    }
}

/// Asks for an account and shows the rules, only when they are still missing. Then shows what is inside.
struct SharingGate<Inside: View>: View {
    let title: String
    let onClose: () -> Void
    @ViewBuilder let inside: () -> Inside
    @EnvironmentObject private var sharing: SharingStore
    @EnvironmentObject private var accounts: AccountStore
    @State private var joined = false
    @State private var standing: SharingStanding?
    @State private var problem: String?

    var body: some View {
        ZStack {
            if !sharing.on {
                SharePage(title: title, onClose: onClose) {
                    SharingStop(pigeon: .nap, title: "Sharing is paused", text: "Nothing was sent. Your shot is still on your phone, so you can try again another day.")
                } footer: { FilledAction("Done", action: onClose) }
            } else if !joined {
                AccountStep(onLeave: onClose) {
                    if accounts.account?.username == nil { onClose() } else { joined = true }
                }
            } else {
                switch standing {
                case .new?: ShareRules(title: title) { standing = .agreed } onClose: { onClose() }
                case .agreed?: inside()
                case .banned?:
                    SharePage(title: title, onClose: onClose) {
                        SharingStop(pigeon: .down, title: "You can’t share anymore", text: "Something you shared broke the community rules. You can still copy poses and take photos. If you think we got it wrong, tell us.", showsContact: true)
                    } footer: { FilledAction("Done", action: onClose) }
                case nil:
                    SharePage(title: title, onClose: onClose) {
                        if let problem { Text(problem).font(.poser(17)) } else { ProgressView().frame(maxWidth: .infinity).padding(.top, 120) }
                    } footer: { if problem != nil { FilledAction("Try again") { Task { await check() } } } }
                }
            }
        }
        .transition(.opacity)
        .animation(.poserFade, value: standing)
        .animation(.poserFade, value: sharing.on)
        .animation(.poserFade, value: joined)
        .animation(.poserFade, value: problem)
        .onAppear { if accounts.account?.username != nil { joined = true } }
        .task(id: joined) { if joined { await check() } }
    }

    private func check() async {
        problem = nil
        do { standing = try await sharing.standing() } catch { problem = SharingError.message(for: error) }
    }
}

/// What the phone found in a photo that wasn't sent.
struct BlockedPhoto: View {
    let kind: ContentFilter.Kind
    @State private var showsRules = false

    private var found: String {
        switch kind {
        case .nudity: "nudity"
        case .hate: "a hate symbol"
        case .violence: "violence or a weapon"
        }
    }

    var body: some View {
        SharingStop(pigeon: .down, title: "This photo can’t be shared",
                    text: "It looks like it shows \(found). Nothing was sent, and the shot is still on your phone. If you think we got it wrong, tell us.", showsContact: true)
        TextAction("Read the community rules") { showsRules = true }
            .sheet(isPresented: $showsRules) { NavigationStack { SharingTextPage(text: .rules) } }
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
    let title: String
    let onAgree: () -> Void
    let onClose: () -> Void
    @EnvironmentObject private var sharing: SharingStore
    @Environment(\.requestAgeRange) private var requestAgeRange
    @State private var busy = false
    @State private var problem: String?
    @State private var reading: SharingText?
    @State private var isTooYoung = false

    var body: some View {
        if isTooYoung {
            SharePage(title: title, onClose: onClose) {
                SharingStop(pigeon: .chick, title: "Sharing is for adults", text: "You have to be 18 or older to share a pose. You can still copy any pose, and your shots stay on your phone.")
            } footer: { FilledAction("Done", action: onClose) }
        } else { rules }
    }

    private var rules: some View {
        SharePage(title: "Before you share", onClose: onClose) {
            PigeonView(.idle, .look, height: 128).modifier(PopsIn())
                .frame(maxWidth: .infinity).padding(.vertical, 16)
            rule("You or a friend took it", "Not a photo saved from somewhere else")
            rule("Everyone in it said yes", "That includes people behind you")
            rule("You and everyone in it are 18 or older")
            rule("No nudity, hate or violence")
        } footer: {
            AccountProblem(text: problem)
            SmallText("A person looks at every photo before it goes in Poses. Photos you send to a friend are only checked by your phone. By agreeing you accept the terms and community rules.")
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
                let answer = await age()
                if answer == .under18 { return withAnimation(.poserFade) { isTooYoung = true } }
                problem = answer.problem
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
    let pair: [Body3D]?
    let onSent: () -> Void
    let onAnotherTake: () -> Void
    let onClose: () -> Void
    @EnvironmentObject private var sharing: SharingStore
    @EnvironmentObject private var accounts: AccountStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var place: String?
    @State private var showsName = true
    @State private var confirmed = false
    @State private var busy = false
    @State private var problem: String?
    /// Nil while the photo is being read.
    @State private var reading: ShareReading?
    /// What the phone found in the photo, so it wasn't sent.
    @State private var blocked: ContentFilter.Kind?

    init(photo: UIImage, guess: String?, pair: [Body3D]?, onSent: @escaping () -> Void, onAnotherTake: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.photo = photo
        self.pair = pair
        self.onSent = onSent
        self.onAnotherTake = onAnotherTake
        self.onClose = onClose
        _place = State(initialValue: guess)
    }

    /// Both of them, once they have been found in the photo.
    private var both: [Body3D]? { if case .duo(let bodies, _) = reading { bodies } else { nil } }

    var body: some View {
        Group {
            if let blocked { stopped(blocked) } else if case .unreadable = reading { unreadable } else { form }
        }
        .transition(.opacity)
        .task {
            guard reading == nil else { return }
            #if targetEnvironment(simulator)
            // Simulators can't read bodies.
            let found = pair.map { ShareReading.duo($0, sticker: nil) } ?? .solo
            #else
            let found = await ShareReading.read(photo, asDuo: pair != nil)
            #endif
            guard !Task.isCancelled else { return }
            // Only the card moves. A photo we can't read gets a page of its own.
            var animation = Animation.poserFade
            if !reduceMotion, case .duo = found { animation = .poserRise }
            withAnimation(animation) { reading = found }
        }
    }

    private var unreadable: some View {
        SharePage(title: "Add to Poses", onClose: onClose) {
            Image(uiImage: photo).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay(alignment: .bottomTrailing) { if pair != nil { HiddenPigeon().modifier(PopsIn()).offset(x: 24, y: 10) } }
                .frame(maxWidth: .infinity, maxHeight: 320)
                .padding(.top, 20)
                .accessibilityHidden(true)
            SharingStop(title: pair == nil ? "We can’t read this pose" : "We can’t read both poses",
                        text: pair == nil ? "Pick a take that shows more of them, with nothing in the way." : "Pick a take that shows both of them, with neither one behind the other.")
        } footer: { FilledAction("Pick another take", action: onAnotherTake) }
    }

    private func stopped(_ kind: ContentFilter.Kind) -> some View {
        SharePage(title: "Add to Poses", onClose: onClose) { BlockedPhoto(kind: kind) } footer: { FilledAction("Pick another take", action: onAnotherTake) }
    }

    @ViewBuilder private var card: some View {
        let isWide = both.map { PairShape($0, in: photo.size) } == .wide
        ZStack {
            if pair != nil {
                // Stays while the card changes shape. Cutting it out before it is read could pick just one of them.
                Color.clear.overlay { Image(uiImage: photo).resizable().scaledToFill() }.clipShape(RoundedRectangle(cornerRadius: 20))
            }
            Group {
                if case .duo(_, let sticker?) = reading {
                    GeometryReader { Popout(photo: photo, sticker: sticker, card: $0.size) }
                } else if pair == nil || reading != nil {
                    PopoutCard(image: photo)
                }
            }
            // Once the card has its new shape, or the photo would show twice.
            .transition(.opacity.animation(.poserFade.delay(reduceMotion ? 0 : 0.3)))
        }
        // As wide as it is in Poses.
        .aspectRatio(isWide ? 168 / 99 : 200 / 270, contentMode: .fit)
        .frame(maxWidth: isWide ? .infinity : 200)
        .frame(maxWidth: .infinity)
        .padding(.top, 56)
        .accessibilityElement()
        .accessibilityLabel("How your pose will look")
    }

    /// Where a take of a duo pose ends up, since it depends on who is in it.
    private var destination: String {
        switch reading {
        case .duo: "It goes under Duo, for two people to copy."
        case .solo: "Only one person is in this take, so it goes under Solo."
        default: "Reading both poses…"
        }
    }

    private var form: some View {
        SharePage(title: "Add to Poses", onClose: onClose) {
            card
            if pair != nil {
                SmallText(destination).contentTransition(.opacity).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 20)
            }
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
                            .contentTransition(.opacity).animation(.poserFade, value: showsName)
                    }
                }
                .tint(.poserBlue)
                .frame(minHeight: 64)
            }
            .padding(.top, 8)
            ConfirmRow(title: both == nil ? "Everyone in it is an adult and said yes" : "Both people are adults and said yes", on: $confirmed)
        } footer: {
            AccountProblem(text: problem)
            BusyAction(title: "Send", busy: busy, ready: confirmed && place != nil && reading != nil, action: send)
            SmallText("We’ll check it first and let you know in the app.").multilineTextAlignment(.center)
        }
        .disabled(busy)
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
        .animation(.poserFade, value: picked)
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
                try await sharing.send(photo, place: place, showingName: showsName, pair: both)
                onSent()
            } catch SharingError.blocked(let kind) {
                withAnimation(.poserFade) { blocked = kind }
            } catch { problem = SharingError.message(for: error) }
        }
    }
}

/// Everything this account sent, and what happened to it.
struct SharedPoses: View {
    var symbol = "back"
    @State var opened: UUID?
    let onClose: () -> Void
    @EnvironmentObject private var sharing: SharingStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var removing: Submission?
    @State private var busy: UUID?
    @State private var problem: String?

    var body: some View {
        ZStack {
            if let item = sharing.submissions.first(where: { $0.id == opened }), item.status.needsExplaining {
                PoseStatusPage(item: item, busy: busy != nil, onRemove: { if item.status == .hidden { removing = item } else { remove(item) } }) { opened = nil }
            } else { list }
        }
        .transition(.opacity)
        .animation(.poserFade, value: opened)
        .animation(reduceMotion ? .poserFade : .poserRise, value: sharing.submissions.map(\.id))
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

    private var list: some View {
        SharePage(title: "Shared poses", symbol: symbol, onClose: onClose) {
            if sharing.submissions.isEmpty {
                Text("Nothing shared yet").font(.poser(22, .semibold)).padding(.top, 24)
                Text("Open one of your shots, tap Share, then Add to Poses.")
                    .font(.poser(17)).foregroundStyle(Color.poserSecondary).padding(.top, 6)
            }
            ForEach(sharing.submissions) { row($0).transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.1)))) }
        } footer: {
            if symbol == "close" { FilledAction("Done", action: onClose) }
        }
    }

    private func row(_ item: Submission) -> some View {
        HStack(spacing: 16) {
            if item.status != .removed { SharedThumbnail(id: item.id, duo: item.duo) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title(item)).font(.poser(17, .semibold))
                SmallText(detail(item))
                if item.status.needsExplaining {
                    TextAction("See what happened", size: 15) { opened = item.id }
                } else {
                    TextAction(item.status == .live ? "Remove from Poses" : "Remove", size: 15) {
                        if item.status == .live { removing = item } else { remove(item) }
                    }
                    .disabled(busy != nil)
                    .opacity(busy == item.id ? 0.4 : 1)
                }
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
        case .removed: "Taken down"
        }
    }

    private func detail(_ item: Submission) -> String {
        switch item.status {
        case .waiting: "Sent \(item.createdAt.formatted(.relative(presentation: .named)))"
        case .live: "\(SharedPlace.title(item.place))\(item.duo == nil ? "" : ", duo"). \(item.username.map { "Showing @\($0)" } ?? "Shared without your name")"
        case .rejected: item.reason ?? "It didn’t fit the community rules"
        case .hidden: "We’re checking it after a report"
        case .removed: item.reason ?? "It didn’t fit the community rules"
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

private extension Submission.Status {
    var needsExplaining: Bool { self == .rejected || self == .hidden || self == .removed }
}

/// Why a pose isn't in Poses and what they can do about it. Never says who reported it or that it was someone in the photo,
/// because with two people in it that names them.
private struct PoseStatusPage: View {
    let item: Submission
    let busy: Bool
    let onRemove: () -> Void
    let onClose: () -> Void
    @EnvironmentObject private var sharing: SharingStore
    @State private var reading = false

    private var words: (title: String, text: String) {
        switch item.status {
        case .rejected: ("Your pose wasn’t added", "\(reason). Nobody else saw it. You can share a different take any time.")
        case .hidden: ("Your pose is hidden for now", "Someone reported it, so nobody can see it while a person checks. If nothing is wrong, it goes back by itself.")
        default: ("Your pose was taken down", "\(reason). We deleted the photo you shared, and the shot on your phone is still yours. People who keep breaking the rules can’t share anymore.")
        }
    }

    private var reason: String { item.reason ?? "It didn’t fit the community rules" }

    var body: some View {
        SharePage(title: "Shared poses", symbol: "back", onClose: onClose) {
            if item.status != .removed {
                Color.poserTile
                    .aspectRatio(item.duo == .wide ? 168 / 99 : 200 / 270, contentMode: .fit)
                    .overlay { if let image = sharing.image(for: item.id) { Image(uiImage: image).resizable().scaledToFill() } }
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .overlay(alignment: .bottomTrailing) {
                        if item.status == .hidden {
                            PigeonView(.check, height: 116).modifier(PopsIn()).offset(x: item.duo == .wide ? -8 : 40, y: 10)
                        }
                    }
                    .frame(maxWidth: item.duo == .wide ? .infinity : 200)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 20)
                    .accessibilityHidden(true)
                    .task { await sharing.load(item.id) }
            }
            SharingStop(pigeon: item.status == .removed ? .blank : nil, title: words.title, text: words.text)
            VStack(alignment: .leading, spacing: 0) {
                TextAction("Read the community rules") { reading = true }
                ContactLink(pose: item.id)
            }
            .padding(.top, 6)
        } footer: {
            FilledAction("Done", action: onClose)
            TextAction(item.status == .hidden ? "Delete it for good" : "Remove from this list", color: .poserDelete, action: onRemove)
                .disabled(busy)
                .opacity(busy ? 0.4 : 1)
        }
        .sheet(isPresented: $reading) { NavigationStack { SharingTextPage(text: .rules) } }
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
                LazyVStack(spacing: 60) {
                    ForEach(rows, id: \.self) { row in
                        if row.count == 1, poses[row[0]].duo == .wide || textSize.isAccessibilitySize {
                            card(poses[row[0]])
                        } else {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 14, alignment: .top), count: 2), spacing: 60) {
                                ForEach(row, id: \.self) { card(poses[$0]) }
                            }
                        }
                    }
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

    private var rows: [[Int]] {
        textSize.isAccessibilitySize ? poses.indices.map { [$0] } : PoseWall.rows(poses.map { $0.duo == .wide })
    }

    private func card(_ pose: SharedPose) -> some View {
        Color.clear.aspectRatio(168 / (pose.duo == .wide ? 99 : 214), contentMode: .fit)
            .overlay {
                if let choice = sharing.choice(for: pose) {
                    Button { onPick(choice) } label: {
                        PopoutCard(image: choice.image).contentShape(.interaction, RoundedRectangle(cornerRadius: 20))
                    }
                    .buttonStyle(.poser)
                    .accessibilityLabel("Try \(pose.title)")
                } else {
                    SharedPosePlaceholder(id: pose.id)
                }
            }
            .animation(.poserFade, value: sharing.image(for: pose.id) != nil)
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
        ZStack {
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
        .sensoryFeedback(.impact(weight: .light), trigger: sent?.id)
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
        .modifier(RisesIn())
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
    @EnvironmentObject private var sharing: SharingStore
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
                if let pose { SharedThumbnail(id: pose, duo: sharing.pose(pose)?.duo) }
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

            The same rules go for photos you send to a friend. Nobody else sees those, unless your friend reports one.
            """
        case .terms: """
            You have to be 18 or older to share a pose.

            You keep the rights to your photos. When you share one, you let Poser store it, show it to people using the app, and let them use it as a guide for their own photos. That ends when you remove it. A photo you send to a friend is only shown to them, until one of you deletes it.

            You’re responsible for having the right to share a photo and a yes from everyone in it.

            We can turn down or remove any photo, and stop anyone from sharing who breaks the community rules.

            Questions go to \(contact).
            """
        case .reporting: """
            Hold a photo in Poses and tap Report. While the camera is open, tap the small sticker at the top and then Report. You don’t need an account, and nobody finds out who reported it.

            To report a photo a friend sent you, open it in Friends and tap Report. It’s taken away from both of you and we get a copy.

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
