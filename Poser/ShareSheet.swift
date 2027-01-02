import SwiftUI

private struct SharePhoto: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .jpeg) { value in value.data }
    }
}

/// The pose someone copied next to the shot they took, on the paper from their own sticker page.
struct SideBySide: View {
    /// A photo with whoever steps out of it, or no one when they couldn't be cut out.
    struct Half {
        let photo: UIImage
        let sticker: Sticker?
    }

    let pose: Half
    let shot: Half
    let paper: PagePaper
    var isDuo = false

    static let side: CGFloat = 360
    private static let card = CGSize(width: 160, height: 216)

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            half(pose, "The pose")
            half(shot, isDuo ? "Our shot" : "My shot")
        }
        .padding(.top, 54)
        .frame(width: Self.side, height: Self.side, alignment: .top)
        .overlay(alignment: .bottomTrailing) { PoserLogo(height: 27, isDuo: isDuo).padding(18) }
        .foregroundStyle(Color.poserInk)
        .background { PaperSheet(paper: paper) }
        .clipped()
    }

    private func half(_ half: Half, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Group {
                if let sticker = half.sticker {
                    Popout(photo: half.photo, sticker: sticker, card: Self.card)
                } else {
                    Image(uiImage: half.photo).resizable().scaledToFill()
                        .frame(width: Self.card.width, height: Self.card.height)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                }
            }
            .frame(width: Self.card.width, height: Self.card.height)
            Text(title).font(.poser(13, .semibold)).padding(.leading, 3)
        }
    }

    /// Light or dark like the app, the same as the shared sticker page.
    @MainActor func picture(in scheme: ColorScheme) async -> UIImage? {
        // The picture is drawn in one go, so every edge has to be ready first.
        for sticker in [pose.sticker, shot.sticker].compactMap({ $0 }) {
            _ = await StickerEdge.draw(sticker.image, width: sticker.frame.width * PopoutCard.placement(sticker, in: Self.card).scale)
        }
        let renderer = ImageRenderer(content: environment(\.colorScheme, scheme).environment(\.dynamicTypeSize, .large))
        renderer.scale = 3
        renderer.isOpaque = true
        return renderer.uiImage
    }
}

struct ShotSharePreview: View {
    let photo: UIImage
    let url: URL
    let exportURL: URL
    /// The photo that was copied. Without it there is nothing to put next to the shot.
    let pose: UIImage?
    var reference: UUID?
    /// The pair that was copied, when it was a duo pose.
    var pair: [Body3D]?
    private var isDuo: Bool { pair != nil }
    @EnvironmentObject private var sharing: SharingStore
    @EnvironmentObject private var accounts: AccountStore
    @EnvironmentObject private var profile: UserProfileStore
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var sending = false
    @State private var wantsAnotherTake = false
    @State private var choice: Choice?
    @State private var ready: [Choice: Ready] = [:]
    @State private var loaded = false

    private enum Choice: String, CaseIterable {
        case sideBySide = "Side by side", photo = "Photo", sticker = "Sticker"
    }

    private struct Ready {
        let image: UIImage
        let data: Data
    }

    /// Everything that is ready or still on its way.
    private var choices: [Choice] {
        Choice.allCases.filter { ready[$0] != nil || !loaded && ($0 != .sideBySide || pose != nil) }
    }

    private var picked: Choice {
        if let choice, choices.contains(choice) { return choice }
        return choices.first ?? .photo
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Text("Share").font(.poser(20, .semibold)).accessibilityAddTraits(.isHeader)
                preview
                HStack(alignment: .top, spacing: 0) {
                    ForEach(choices, id: \.self) { option($0) }
                }
                VStack(spacing: 10) {
                    share
                    SaveButton(data: ready[picked]?.data, title: "Save to Photos").id(picked)
                }
                if sharing.on, accounts.offered {
                    VStack(spacing: 10) {
                        row("Add to Poses", "Let other people copy this one", icon: "pose") { adding = true }
                        row("Send to a friend", "Only they can see it", icon: "share") { sending = true }
                    }
                    .padding(.top, -8)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 34)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Color.poserInk)
        .presentationBackground(Color.poserSheet)
        .presentationCornerRadius(36)
        .presentationDetents(textSize.isAccessibilitySize ? [.large] : [.height(sharing.on && accounts.offered ? 758 : 664)])
        .presentationDragIndicator(.visible)
        .fullScreenCover(isPresented: $adding, onDismiss: { if wantsAnotherTake { dismiss() } }) {
            ShareFlow(photo: photo, guess: SharedPlace.guess(from: reference, shared: sharing.poses), pair: pair) { wantsAnotherTake = true }
        }
        .fullScreenCover(isPresented: $sending) { SendToFriend(photo: photo) { sending = false } }
        .task(id: scheme) { await prepare() }
    }

    private func prepare() async {
        let file = exportURL
        if let data = await Task.detached(priority: .userInitiated, operation: { try? Data(contentsOf: file) }).value {
            ready[.photo] = Ready(image: photo, data: data)
        }
        let cutout = await StickerRenderer.cutout(at: url)
        guard !Task.isCancelled else { return }
        if let image = cutout?.image, let data = image.pngData() { ready[.sticker] = Ready(image: image, data: data) }
        if let pose {
            let person: Sticker? = if let asset = reference.flatMap(ReferenceCatalog.asset(id:)) { asset.sticker }
                else { await StickerRenderer.cutout(from: pose) }
            let image = await SideBySide(pose: .init(photo: pose, sticker: person), shot: .init(photo: photo, sticker: cutout), paper: profile.paper, isDuo: isDuo).picture(in: scheme)
            guard !Task.isCancelled else { return }
            if let image, let data = image.jpegData(compressionQuality: 0.92) { ready[.sideBySide] = Ready(image: image, data: data) }
        }
        loaded = true
    }

    private var preview: some View {
        ZStack {
            if let made = ready[picked] {
                switch picked {
                case .sideBySide:
                    // The shadow keeps plain white paper from melting into the sheet.
                    Image(uiImage: made.image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 20))
                        .shadow(color: .black.opacity(0.18), radius: 11, y: 4)
                case .photo: Image(uiImage: made.image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 20))
                case .sticker: StickerArt(image: made.image).scaledToFit().stickerShadow()
                }
            } else {
                RoundedRectangle(cornerRadius: 20).fill(Color.poserInk.opacity(0.06)).overlay { ProgressView() }
            }
        }
        .id(picked)
        .transition(.opacity)
        // Smaller when there are more ways to share, so they all fit without scrolling.
        .frame(maxWidth: sharing.on && accounts.offered ? 264 : 344)
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(ready[picked] == nil ? "Preparing \(picked.rawValue.lowercased())" : "\(picked.rawValue) preview")
    }

    private func option(_ option: Choice) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18)
        return Button { withAnimation(.poserFade) { choice = option } } label: {
            VStack(spacing: 8) {
                Color.poserInk.opacity(0.06)
                    .overlay {
                        if let image = ready[option]?.image {
                            switch option {
                            case .sideBySide: Image(uiImage: image).resizable().scaledToFill()
                            case .photo: Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 6)).padding(7)
                            case .sticker: StickerArt(image: image, edge: 1).scaledToFit().padding(7)
                            }
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(width: 66, height: 66)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(Color.poserInk.opacity(0.08), lineWidth: 1) }
                    .overlay { if picked == option { RoundedRectangle(cornerRadius: 22).stroke(Color.poserLink, lineWidth: 3).padding(-4.5) } }
                Text(option.rawValue).font(.poser(13, .semibold))
                    .foregroundStyle(picked == option ? Color.poserInk : Color.poserSecondary)
            }
            .padding(.top, 6)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.poser)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(option.rawValue)
        .accessibilityAddTraits(picked == option ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var share: some View {
        if let made = ready[picked] {
            let preview = SharePreview(picked.rawValue, image: Image(uiImage: made.image))
            if picked == .sticker {
                ShareLink(item: ShareImage(data: made.data), preview: preview) { FilledActionLabel(title: "Share") }.buttonStyle(.poser)
            } else {
                ShareLink(item: SharePhoto(data: made.data), preview: preview) { FilledActionLabel(title: "Share") }.buttonStyle(.poser)
            }
        } else {
            FilledAction("Share") {}.disabled(true)
        }
    }

    private func row(_ title: String, _ detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Icon(name: icon, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.poser(17, .semibold))
                    Text(detail).font(.poser(15)).foregroundStyle(Color.poserSecondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Icon(name: "next", size: 18).foregroundStyle(Color.poserSecondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 72)
            // Stands out from the sheet, which is the tile color in dark mode.
            .background(Color.poserInk.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))
            .contentShape(Rectangle())
        }
        .buttonStyle(.poser)
    }
}
