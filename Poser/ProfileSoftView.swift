import Charts
import PhotosUI
import SwiftUI

// A test profile with a cute, clean, calm look: warm paper background, soft cards,
// cream pills, gentle springs, and a handwritten accent used only for small notes.
// It reads the same stores as `ProfileView`; nothing here changes stored data
// except likes and comments, which use the shared `ShootStore` methods.

enum SoftPalette {
    static let canvas = tone(0xF2F2F0, 0x1B1A19)
    static let card = tone(0xFFFFFF, 0x292725)
    static let cream = tone(0xF0EDE8, 0x33302D)
    static let ink = tone(0x1A1A1A, 0xF3EFE9)
    static let muted = tone(0x696967, 0xC4BEB6)
    static let soft = tone(0x8A8A8A, 0x9C968F)
    static let line = ink.opacity(0.1)
    static let shadow = Color.black.opacity(0.07)

    static let blush = tone(0xF6D6D6, 0x5E3F42)
    static let sage = tone(0xD8E6D3, 0x43533F)
    static let sky = tone(0xD6E4F0, 0x3B4C5C)
    static let butter = tone(0xF5E9C8, 0x5A4E33)
    static let lilac = tone(0xE3DAF0, 0x4C4360)
    static let pastels = [blush, sage, sky, butter, lilac]

    static let heart = tone(0xE37385, 0xEE8C9B)
    static let chartLine = tone(0x8CAD8F, 0xA5C7A7)

    private static func tone(_ light: Int, _ dark: Int) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

enum SoftType {
    /// The handwritten grace note. Noteworthy ships with iOS and scales with Dynamic Type.
    static func hand(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("Noteworthy-Light", size: size, relativeTo: style)
    }
    static let name = Font.system(.title2, design: .rounded, weight: .semibold)
    static let title = Font.system(.headline, design: .rounded, weight: .semibold)
    static let body = Font.system(.subheadline, design: .rounded)
    static let caption = Font.system(.caption, design: .rounded, weight: .medium)
}

private extension View {
    func softCard(radius: CGFloat = 16) -> some View {
        background(SoftPalette.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .shadow(color: SoftPalette.shadow, radius: 14, x: 0, y: 6)
    }
}

struct ProfileSoftView: View {
    @ObservedObject var profileStore: UserProfileStore
    @ObservedObject var shootStore: ShootStore
    @ObservedObject var inspirationStore: InspirationStore
    let onOpenReference: (InspirationItem) -> Void
    let onAddPoses: ([PhotosPickerItem]) -> Void
    let shareCard: UIImage?
    let onClose: () -> Void

    @AppStorage("poser.softLookDark") private var isDark = false
    @State private var editingProfile = false
    @State private var tab: SoftTab = ProcessInfo.processInfo.arguments.contains("-PoserSoftProgress") ? .progress : .shots
    @State private var openShot: CompletedShot?
    @State private var posePicks: [PhotosPickerItem] = []
    @State private var tappedCharm: String?
    @State private var appeared = false
    @Namespace private var tabSpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum SoftTab: String, CaseIterable {
        case shots, poses, progress

        var symbol: String {
            switch self {
            case .shots: "square.grid.3x3"
            case .poses: "figure.stand"
            case .progress: "chart.line.uptrend.xyaxis"
            }
        }
    }

    private var insights: ProfileInsights {
        ProfileInsights(shots: shootStore.shots, savedPoses: inspirationStore.items.count)
    }

    private var calm: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.86)
    }

    var body: some View {
        let insights = self.insights
        ScrollView(showsIndicators: false) {
            VStack(spacing: 22) {
                topBar
                header(insights)
                tabSwitcher
                Group {
                    switch tab {
                    case .shots: shotsGrid
                    case .poses: posesGrid
                    case .progress: progress(insights)
                    }
                }
                .transition(.opacity)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 48)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared || reduceMotion ? 0 : 8)
        }
        .foregroundStyle(SoftPalette.ink)
        .background(SoftPalette.canvas.ignoresSafeArea())
        .preferredColorScheme(isDark ? .dark : .light)
        .onAppear { withAnimation(.easeOut(duration: 0.6)) { appeared = true } }
        .onChange(of: posePicks) { _, items in
            guard !items.isEmpty else { return }
            posePicks = []
            onAddPoses(items)
        }
        .sheet(isPresented: $editingProfile) {
            EditProfileView(profile: profileStore.profile) { name, bio in
                profileStore.updateDisplayName(name)
                profileStore.updateBio(bio)
                editingProfile = false
            } onCancel: {
                editingProfile = false
            }
            .preferredColorScheme(.dark)
        }
        .sheet(item: $openShot) { shot in
            SoftPostView(shotID: shot.id, shootStore: shootStore, profileStore: profileStore)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
    }

    // MARK: Header

    private var topBar: some View {
        HStack {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SoftPalette.muted)
                    .frame(width: 36, height: 36)
                    .background(SoftPalette.card, in: Circle())
                    .shadow(color: SoftPalette.shadow, radius: 8, y: 3)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close soft look")
            Spacer()
            Text("soft look · test")
                .font(SoftType.caption)
                .foregroundStyle(SoftPalette.soft)
            Spacer()
            Button { isDark.toggle() } label: {
                Image(systemName: isDark ? "sun.max" : "moon")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SoftPalette.muted)
                    .frame(width: 36, height: 36)
                    .background(SoftPalette.card, in: Circle())
                    .shadow(color: SoftPalette.shadow, radius: 8, y: 3)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isDark ? "Switch to light" : "Switch to dark")
        }
        .padding(.top, 4)
    }

    private func header(_ insights: ProfileInsights) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 20) {
                softAvatar(size: 84)
                    .padding(4)
                    .background(SoftPalette.cream, in: Circle())
                    .shadow(color: SoftPalette.shadow, radius: 12, y: 5)
                HStack(spacing: 0) {
                    stat(value: "\(insights.shotCount)", label: "shots")
                    stat(value: insights.bestMatch.map { "\($0)%" } ?? "—", label: "best match")
                    stat(value: "\(insights.posesTried)", label: "poses tried")
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(profileStore.profile.displayName)
                    .font(SoftType.name)
                if let bio = profileStore.profile.bio {
                    Text(bio.lowercased())
                        .font(SoftType.body)
                        .foregroundStyle(SoftPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(insights.currentStreak > 0
                     ? "on a \(insights.currentStreak)-day streak ✿"
                     : "take a shot today to start a streak ✿")
                    .font(SoftType.hand(17, relativeTo: .callout))
                    .foregroundStyle(SoftPalette.soft)
            }

            HStack(spacing: 8) {
                Button { editingProfile = true } label: { headerButton("edit profile") }
                if let shareCard {
                    let image = Image(uiImage: shareCard)
                    ShareLink(item: image, preview: SharePreview("\(profileStore.profile.displayName) on Poser", image: image)) {
                        headerButton("share profile", symbol: "square.and.arrow.up")
                    }
                }
            }
            .buttonStyle(SoftPressStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headerButton(_ title: String, symbol: String? = nil) -> some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            Text(title).lineLimit(1).minimumScaleFactor(0.85)
        }
        .font(.system(.subheadline, design: .rounded, weight: .semibold))
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(SoftPalette.cream, in: Capsule())
    }

    private func softAvatar(size: CGFloat) -> some View {
        Group {
            if let image = profileStore.avatarImage {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Text(profileStore.initials)
                    .font(.system(size: size * 0.34, weight: .semibold, design: .rounded))
                    .foregroundStyle(SoftPalette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(SoftPalette.sky)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func stat(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(.headline, design: .rounded, weight: .semibold))
                .monospacedDigit()
            Text(label)
                .font(SoftType.caption)
                .foregroundStyle(SoftPalette.soft)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var tabSwitcher: some View {
        HStack(spacing: 0) {
            ForEach(SoftTab.allCases, id: \.self) { item in
                let selected = item == tab
                Button {
                    withAnimation(calm) { tab = item }
                } label: {
                    Label(item.rawValue, systemImage: item.symbol)
                        .font(.system(.subheadline, design: .rounded, weight: selected ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(selected ? SoftPalette.ink : SoftPalette.soft)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .overlay(alignment: .bottom) {
                            if selected {
                                Capsule()
                                    .fill(SoftPalette.ink)
                                    .frame(height: 2)
                                    .matchedGeometryEffect(id: "softTab", in: tabSpace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .background(alignment: .bottom) { SoftPalette.line.frame(height: 1) }
    }

    // MARK: Shots

    @ViewBuilder
    private var shotsGrid: some View {
        if shootStore.shots.isEmpty {
            softEmpty(symbol: "camera", title: "nothing here yet",
                      note: "your recreations will land here, soft and sorted")
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)],
                      spacing: 22) {
                ForEach(Array(shootStore.shots.enumerated()), id: \.element.id) { index, shot in
                    Button { openShot = shot } label: {
                        SoftShotCard(shot: shot, shootStore: shootStore, tilt: index.isMultiple(of: 2) ? -6 : 5)
                    }
                    .buttonStyle(SoftPressStyle())
                    .accessibilityLabel("Shot from \(shot.createdAt.formatted(date: .abbreviated, time: .omitted))"
                        + (shot.matchScore.map { ", \($0) percent match" } ?? ""))
                }
            }
            .padding(.top, 6)
        }
    }

    // MARK: Poses

    @ViewBuilder
    private var posesGrid: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("\(inspirationStore.items.count) saved")
                    .font(SoftType.caption)
                    .foregroundStyle(SoftPalette.soft)
                Spacer()
                PhotosPicker(selection: $posePicks, maxSelectionCount: 10,
                             selectionBehavior: .ordered, matching: .images) {
                    Label("add pose", systemImage: "plus")
                        .font(.system(.footnote, design: .rounded, weight: .semibold))
                        .foregroundStyle(SoftPalette.ink)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .background(SoftPalette.card, in: Capsule())
                        .shadow(color: SoftPalette.shadow, radius: 6, y: 2)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add poses from your photos")
            }
            if inspirationStore.items.isEmpty {
                softEmpty(symbol: "figure.stand", title: "no poses saved",
                          note: "add a few you love so they're one tap away")
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(inspirationStore.items) { item in
                        if let image = inspirationStore.image(for: item) {
                            Button { onOpenReference(item) } label: {
                                Color.clear
                                    .aspectRatio(3 / 4, contentMode: .fit)
                                    .overlay { Image(uiImage: image).resizable().scaledToFill() }
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .padding(4)
                                    .softCard(radius: 15)
                            }
                            .buttonStyle(SoftPressStyle())
                            .accessibilityLabel("Try this pose")
                        }
                    }
                }
            }
        }
    }

    // MARK: Progress

    private func progress(_ insights: ProfileInsights) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                progressFact(value: "\(insights.currentStreak)", label: "day streak", tint: SoftPalette.butter)
                progressFact(value: "\(insights.longestStreak)", label: "longest", tint: SoftPalette.sky)
                progressFact(value: insights.averageScore.map { "\($0)%" } ?? "—", label: "average", tint: SoftPalette.sage)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("how it's going")
                    .font(SoftType.title)
                Text(insights.trendHeadline.lowercased())
                    .font(SoftType.hand(16, relativeTo: .callout))
                    .foregroundStyle(SoftPalette.muted)
                if insights.recentScores.count >= 2 {
                    Chart {
                        ForEach(Array(insights.recentScores.enumerated()), id: \.offset) { index, score in
                            AreaMark(x: .value("Shot", index + 1), y: .value("Match", score))
                                .foregroundStyle(LinearGradient(colors: [SoftPalette.sage.opacity(0.8), SoftPalette.sage.opacity(0)],
                                                                startPoint: .top, endPoint: .bottom))
                                .interpolationMethod(.catmullRom)
                            LineMark(x: .value("Shot", index + 1), y: .value("Match", score))
                                .foregroundStyle(SoftPalette.chartLine)
                                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                                .interpolationMethod(.catmullRom)
                        }
                    }
                    .chartYScale(domain: 0...100)
                    .chartXAxis(.hidden)
                    .chartYAxis {
                        AxisMarks(values: [0, 50, 100]) { _ in
                            AxisGridLine().foregroundStyle(SoftPalette.line)
                            AxisValueLabel().foregroundStyle(SoftPalette.soft)
                        }
                    }
                    .frame(height: 140)
                    .accessibilityLabel("Match trend over your last \(insights.recentScores.count) scored shots")
                } else {
                    Text("a couple more scored shots and your little chart appears here")
                        .font(SoftType.body)
                        .foregroundStyle(SoftPalette.soft)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .softCard(radius: 20)

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("charms")
                        .font(SoftType.title)
                    Spacer()
                    Text("\(insights.earnedCount) of \(insights.milestones.count)")
                        .font(SoftType.caption)
                        .foregroundStyle(SoftPalette.soft)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 16) {
                    ForEach(Array(insights.milestones.enumerated()), id: \.element.id) { index, milestone in
                        charm(milestone, tint: SoftPalette.pastels[index % SoftPalette.pastels.count])
                    }
                }
                if let id = tappedCharm, let milestone = insights.milestones.first(where: { $0.id == id }) {
                    Text(milestone.isEarned ? "\(milestone.detail) ✿" : "\(milestone.detail) · \(milestone.progress)/\(milestone.goal)")
                        .font(SoftType.hand(16, relativeTo: .callout))
                        .foregroundStyle(SoftPalette.muted)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                        .transition(.opacity)
                }
            }
            .padding(18)
            .softCard(radius: 20)
        }
    }

    private func progressFact(value: String, label: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(.title3, design: .rounded, weight: .semibold))
                .monospacedDigit()
            Text(label)
                .font(SoftType.caption)
                .foregroundStyle(SoftPalette.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 70)
        .background(tint.opacity(0.7), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func charm(_ milestone: ProfileInsights.Milestone, tint: Color) -> some View {
        Button {
            withAnimation(calm) { tappedCharm = tappedCharm == milestone.id ? nil : milestone.id }
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(milestone.isEarned ? tint : SoftPalette.card)
                    if !milestone.isEarned {
                        Circle().strokeBorder(SoftPalette.soft.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                    }
                    Image(systemName: milestone.symbol)
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(milestone.isEarned ? SoftPalette.ink : SoftPalette.soft)
                        .symbolEffect(.bounce, value: tappedCharm == milestone.id)
                        .symbolEffectsRemoved(reduceMotion)
                }
                .frame(width: 62, height: 62)
                .shadow(color: milestone.isEarned ? SoftPalette.shadow : .clear, radius: 8, y: 3)
                .scaleEffect(tappedCharm == milestone.id && !reduceMotion ? 1.08 : 1)
                Text(milestone.title.lowercased())
                    .font(SoftType.caption)
                    .foregroundStyle(milestone.isEarned ? SoftPalette.ink : SoftPalette.soft)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(milestone.title), \(milestone.isEarned ? "earned" : "\(milestone.progress) of \(milestone.goal)")")
        .accessibilityHint(milestone.detail)
    }

    private func softEmpty(symbol: String, title: String, note: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(SoftPalette.soft)
                .frame(width: 64, height: 64)
                .background(SoftPalette.cream, in: Circle())
            Text(title)
                .font(SoftType.title)
            Text(note)
                .font(SoftType.hand(16, relativeTo: .callout))
                .foregroundStyle(SoftPalette.soft)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

/// A shot as a soft card, with its reference tucked behind like a polaroid.
private struct SoftShotCard: View {
    let shot: CompletedShot
    @ObservedObject var shootStore: ShootStore
    let tilt: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay {
                    if let photo = shootStore.photoThumbnail(for: shot) {
                        Image(uiImage: photo).resizable().scaledToFill()
                    } else {
                        SoftPalette.cream
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            HStack {
                Text(shot.createdAt.formatted(.dateTime.month(.abbreviated).day()).lowercased())
                    .font(SoftType.hand(15, relativeTo: .footnote))
                    .foregroundStyle(SoftPalette.muted)
                Spacer(minLength: 4)
                if shot.isLiked {
                    Image(systemName: "heart.fill")
                        .font(.caption2)
                        .foregroundStyle(SoftPalette.heart)
                        .accessibilityHidden(true)
                }
                if let score = shot.matchScore {
                    Text("\(score)%")
                        .font(.system(.caption2, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(SoftPalette.cream, in: Capsule())
                }
            }
            .padding(.horizontal, 2)
        }
        .padding(6)
        .softCard()
        .overlay(alignment: .topLeading) {
            if let reference = shootStore.referenceThumbnail(for: shot) {
                Image(uiImage: reference)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 44, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .padding(EdgeInsets(top: 3, leading: 3, bottom: 9, trailing: 3))
                    .background(SoftPalette.card, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .shadow(color: Color.black.opacity(0.14), radius: 5, y: 2)
                    .rotationEffect(.degrees(tilt))
                    .offset(x: -8, y: -10)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// A calm press: a slight shrink instead of a highlight.
private struct SoftPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

/// One post in the soft look: reference and shot as overlapping polaroids, likes, and comments.
struct SoftPostView: View {
    let shotID: UUID
    @ObservedObject var shootStore: ShootStore
    @ObservedObject var profileStore: UserProfileStore

    @AppStorage("poser.softLookDark") private var isDark = false
    @State private var photo: UIImage?
    @State private var reference: UIImage?
    @State private var viewerStart: Int?
    @State private var draft = ""
    @State private var message: String?
    @FocusState private var composing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shot: CompletedShot? { shootStore.shots.first { $0.id == shotID } }

    private var pages: [ShotPhotoViewer.Page] {
        var pages: [ShotPhotoViewer.Page] = []
        if let reference { pages.append(.init(image: reference, label: "REFERENCE")) }
        if let photo { pages.append(.init(image: photo, label: "MY SHOT")) }
        return pages
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                if let shot {
                    VStack(alignment: .leading, spacing: 20) {
                        Text(shot.createdAt.formatted(date: .long, time: .omitted).lowercased())
                            .font(SoftType.hand(18, relativeTo: .body))
                            .foregroundStyle(SoftPalette.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 28)

                        polaroids

                        HStack(alignment: .firstTextBaseline) {
                            if let score = shot.matchScore {
                                Text("\(score)%")
                                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                Text("match")
                                    .font(SoftType.body)
                                    .foregroundStyle(SoftPalette.soft)
                            }
                            Spacer()
                            Button { toggleLike() } label: {
                                Image(systemName: shot.isLiked ? "heart.fill" : "heart")
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundStyle(shot.isLiked ? SoftPalette.heart : SoftPalette.muted)
                                    .contentTransition(.symbolEffect(.replace))
                                    .symbolEffect(.bounce, value: shot.isLiked)
                                    .symbolEffectsRemoved(reduceMotion)
                                    .frame(width: 48, height: 48)
                                    .background(shot.isLiked ? SoftPalette.blush : SoftPalette.cream, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(shot.isLiked ? "Unlike" : "Like")
                        }

                        VStack(alignment: .leading, spacing: 14) {
                            Text(shot.commentList.isEmpty ? "notes" : "notes · \(shot.commentList.count)")
                                .font(SoftType.title)
                            if shot.commentList.isEmpty {
                                Text("leave yourself a little note about this one")
                                    .font(SoftType.hand(16, relativeTo: .callout))
                                    .foregroundStyle(SoftPalette.soft)
                            }
                            ForEach(shot.commentList) { comment in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(comment.text)
                                        .font(SoftType.hand(17, relativeTo: .body))
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text("\(comment.author.lowercased()) · \(comment.createdAt.formatted(.relative(presentation: .named)))")
                                        .font(SoftType.caption)
                                        .foregroundStyle(SoftPalette.soft)
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(SoftPalette.cream, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .contextMenu {
                                    Button("Delete note", systemImage: "trash", role: .destructive) {
                                        do { try withAnimation { try shootStore.removeComment(comment.id, from: shotID) } }
                                        catch { message = "This note could not be deleted. Try again." }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 24)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            composer
        }
        .foregroundStyle(SoftPalette.ink)
        .background(SoftPalette.canvas.ignoresSafeArea())
        .preferredColorScheme(isDark ? .dark : .light)
        .task {
            guard let shot else { return }
            photo = shootStore.photo(for: shot)
            reference = shootStore.reference(for: shot)
        }
        .fullScreenCover(item: Binding(get: { viewerStart.map(ViewerIndex.init) },
                                       set: { viewerStart = $0?.id })) { start in
            ShotPhotoViewer(pages: pages, startIndex: start.id)
        }
        .alert("Poser", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) { message = nil }
        } message: { Text(message ?? "") }
    }

    private struct ViewerIndex: Identifiable { let id: Int }

    private var polaroids: some View {
        HStack(spacing: -18) {
            ForEach(Array(pages.enumerated()), id: \.offset) { index, page in
                Button { viewerStart = index } label: {
                    VStack(spacing: 6) {
                        Color.clear
                            .aspectRatio(3 / 4, contentMode: .fit)
                            .overlay { Image(uiImage: page.image).resizable().scaledToFill() }
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        Text(page.label == "REFERENCE" ? "the inspo" : "my try")
                            .font(SoftType.hand(15, relativeTo: .footnote))
                            .foregroundStyle(SoftPalette.muted)
                    }
                    .padding(EdgeInsets(top: 8, leading: 8, bottom: 6, trailing: 8))
                    .background(SoftPalette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: Color.black.opacity(0.1), radius: 12, y: 5)
                    .rotationEffect(.degrees(index == 0 ? -4 : 3))
                    .offset(y: index == 0 ? 0 : 14)
                    .zIndex(Double(index))
                }
                .buttonStyle(SoftPressStyle())
                .accessibilityLabel(page.label == "REFERENCE" ? "Reference photo" : "My shot")
                .accessibilityHint("Opens full screen")
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
    }

    private var composer: some View {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(alignment: .bottom, spacing: 10) {
            TextField("add a note…", text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .font(SoftType.body)
                .focused($composing)
                .onChange(of: draft) { _, new in
                    if new.count > ShotComment.limit { draft = String(new.prefix(ShotComment.limit)) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(SoftPalette.card, in: Capsule())
                .shadow(color: SoftPalette.shadow, radius: 6, y: 2)
            Button { post() } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(trimmed.isEmpty ? SoftPalette.soft : SoftPalette.canvas)
                    .frame(width: 40, height: 40)
                    .background(trimmed.isEmpty ? SoftPalette.cream : SoftPalette.ink, in: Circle())
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(trimmed.isEmpty)
            .accessibilityLabel("Post note")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(SoftPalette.canvas)
    }

    private func toggleLike() {
        do {
            try withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { try shootStore.toggleLike(shotID) }
        } catch {
            message = "This like could not be saved. Try again."
        }
    }

    private func post() {
        do {
            try withAnimation {
                _ = try shootStore.addComment(draft, author: profileStore.profile.displayName, to: shotID)
            }
            draft = ""
        } catch {
            message = "This note could not be posted. Try again."
        }
    }
}
