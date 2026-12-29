import PhotosUI
import SwiftUI
import Vision

/// Blocking Vision work, one piece at a time and off Swift's shared threads.
enum VisionLine {
    private static let queue = DispatchQueue(label: "poser.vision", qos: .userInitiated)

    static func run<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work()) } }
    }
}

/// The circle's color behind a sticker or initials.
enum AvatarTint: String, Codable, CaseIterable {
    case plain, blue, yellow, orange, green, pink

    var color: Color {
        switch self {
        case .plain: .poserAvatar
        case .blue: .poserBlue
        case .yellow: Color(red: 1, green: 0.84, blue: 0.29)
        case .orange: Color(red: 1, green: 0.58, blue: 0.38)
        case .green: Color(red: 0.62, green: 0.87, blue: 0.67)
        case .pink: Color(red: 1, green: 0.73, blue: 0.82)
        }
    }

    var ink: Color {
        switch self {
        case .plain: .poserInk
        case .blue: .white
        default: Color(red: 0.07, green: 0.07, blue: 0.075)
        }
    }
}

/// Where a picture sits in its circle. Everything is a share of the circle's width, measured from its center.
struct AvatarPlace: Codable, Equatable {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var width: CGFloat = 1
    var angle: Double = 0

    /// Without a face to go by, a photo fills the circle and a sticker starts at its head.
    static func filling(_ image: CGSize, sticker: Bool) -> AvatarPlace {
        let tall = tall(image)
        return sticker ? AvatarPlace(x: -0.03, y: 1.05 * tall / 2 - 0.66, width: 1.05) : AvatarPlace(width: max(1, 1 / tall))
    }

    /// A sticker's head sits on top of the circle, about the same size in every picture, with the body reaching the bottom.
    /// Tuned on the bundled stickers. Boxes are shares of the image from its top left, and someone turned away only has a body.
    static func framing(face: CGRect?, body: CGRect?, in image: CGSize, sticker: Bool) -> AvatarPlace {
        guard let box = face ?? body else { return filling(image, sticker: sticker) }
        let tall = tall(image)
        guard sticker else {
            let width = face.map { 0.36 / max(tall * $0.height, 0.01) } ?? 1 / max(box.width, 0.01)
            let y = face.map { (0.5 - $0.midY) * width * tall - 0.05 } ?? (0.5 - box.minY) * width * tall - 0.5
            return AvatarPlace(x: (0.5 - box.midX) * width, y: y, width: width).kept(image, sticker: false)
        }
        // Hair is outside the face's box.
        var top = face.map { max(0, $0.minY - $0.height * 0.75) } ?? box.minY
        var width = face.map { 0.32 / max(tall * $0.height, 0.01) } ?? 0.95 / max(box.width, 0.01)
        width = max(width, 0.8, 1.12 / (tall * (1 - top)))
        // Raised arms can stay outside, but anything smaller is more hair or a hat.
        if top * width * tall < 0.3 {
            top = 0
            width = max(width, 1.12 / tall)
        }
        return AvatarPlace(x: (0.5 - box.midX) * width, y: (0.5 - top) * width * tall - 0.62, width: width).kept(image, sticker: true)
    }

    func adjusted(move: CGSize = .zero, zoom: CGFloat = 1, turn: Double = 0, _ image: CGSize, sticker: Bool) -> AvatarPlace {
        let limits = Self.widths(image, sticker: sticker)
        let zoom = min(max(width * zoom, limits.lowerBound), limits.upperBound) / width
        let turned = CGPoint(x: x * zoom, y: y * zoom).applying(CGAffineTransform(rotationAngle: sticker ? turn * .pi / 180 : 0))
        return AvatarPlace(x: turned.x + move.width, y: turned.y + move.height, width: width * zoom, angle: angle + turn).kept(image, sticker: sticker)
    }

    /// A photo always covers the circle. A sticker can go anywhere that keeps some of it inside.
    func kept(_ image: CGSize, sticker: Bool) -> AvatarPlace {
        let limits = Self.widths(image, sticker: sticker)
        var kept = self
        kept.width = min(max(width, limits.lowerBound), limits.upperBound)
        let height = kept.width * Self.tall(image)
        let room = sticker ? CGSize(width: kept.width / 2, height: height / 2) : CGSize(width: (kept.width - 1) / 2, height: (height - 1) / 2)
        kept.x = min(max(x, -room.width), room.width)
        kept.y = min(max(y, -room.height), room.height)
        kept.angle = sticker ? angle : 0
        return kept
    }

    /// A head may rise out of the circle, but not so far that it has to be cut off flat, and neither may an arm at the side.
    func popsOut(_ image: CGSize, outline: [CGPoint] = []) -> Bool {
        let turn = angle * .pi / 180
        let height = width * Self.tall(image) * abs(cos(turn)) + width * abs(sin(turn))
        guard y - height / 2 >= -0.5 - ProfileAvatar.pop else { return false }
        return outline.allSatisfy { point in
            let spot = CGPoint(x: (point.x - 0.5) * width, y: (point.y - 0.5) * width * Self.tall(image)).applying(CGAffineTransform(rotationAngle: turn))
            return spot.y + y > 0 || abs(spot.x + x) <= 0.505
        }
    }

    /// Makes a wide pose small enough that its arms stay inside, with the head still at the top. One that would end up tiny stays as it was.
    func fittingSides(_ image: CGSize, outline: [CGPoint]) -> AvatarPlace {
        let head = y - width * Self.tall(image) / 2
        for step in 0...12 {
            let scale = 1 - CGFloat(step) * 0.03
            let smaller = AvatarPlace(x: x * scale, y: head + width * scale * Self.tall(image) / 2, width: width * scale, angle: angle)
            if smaller.popsOut(image, outline: outline) { return smaller }
        }
        return self
    }

    private static func tall(_ image: CGSize) -> CGFloat { image.height / max(image.width, 1) }

    private static func widths(_ image: CGSize, sticker: Bool) -> ClosedRange<CGFloat> {
        let fill = max(1, 1 / max(tall(image), 0.01))
        return sticker ? 0.4...12 : fill...fill * 8
    }

    static func finding(in image: UIImage, sticker: Bool) async -> AvatarPlace {
        let size = image.size
        // On gray, because a clear background reads as black and hides dark hair.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let shrink = min(1, 1000 / max(size.width, size.height, 1))
        let small = CGSize(width: max(1, size.width * shrink), height: max(1, size.height * shrink))
        let flat = UIGraphicsImageRenderer(size: small, format: format).image { page in
            UIColor(white: 0.6, alpha: 1).setFill()
            page.fill(CGRect(origin: .zero, size: small))
            image.draw(in: CGRect(origin: .zero, size: small))
        }
        guard let picture = flat.cgImage else { return filling(size, sticker: sticker) }
        let place = await VisionLine.run {
            let faces = VNDetectFaceRectanglesRequest()
            let bodies = VNDetectHumanRectanglesRequest()
            let handler = VNImageRequestHandler(cgImage: picture)
            for request in [faces, bodies] { try? handler.perform([request]) }
            func largest(_ found: [VNDetectedObjectObservation]?) -> CGRect? {
                found?.map(\.boundingBox).max { $0.width * $0.height < $1.width * $1.height }
                    .map { CGRect(x: $0.minX, y: 1 - $0.maxY, width: $0.width, height: $0.height) }
            }
            return framing(face: largest(faces.results), body: largest(bodies.results), in: size, sticker: sticker)
        }
        return sticker ? place.fittingSides(size, outline: StickerOutline.points(of: image)) : place
    }
}

/// The left and right end of the person in every row, as shares of the picture.
enum StickerOutline {
    private final class Entry {
        let points: [CGPoint]
        init(_ points: [CGPoint]) { self.points = points }
    }

    private static let cache = NSCache<UIImage, Entry>()

    static func points(of image: UIImage) -> [CGPoint] {
        if let entry = cache.object(forKey: image) { return entry.points }
        let side = 64
        var alpha = [UInt8](repeating: 0, count: side * side)
        guard let picture = image.cgImage,
              let context = CGContext(data: &alpha, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return [] }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
        var points: [CGPoint] = []
        for row in 0..<side {
            let filled = (0..<side).filter { alpha[row * side + $0] > 127 }
            guard let first = filled.first, let last = filled.last else { continue }
            let y = (CGFloat(row) + 0.5) / CGFloat(side)
            points.append(CGPoint(x: CGFloat(first) / CGFloat(side), y: y))
            points.append(CGPoint(x: CGFloat(last + 1) / CGFloat(side), y: y))
        }
        cache.setObject(Entry(points), forKey: image)
        return points
    }
}

struct ProfileAvatar: View {
    static let pop: CGFloat = 0.2

    /// The usual edge would swallow a very small picture.
    static func edge(_ size: CGFloat) -> CGFloat { min(StickerEdge.width, size * 0.04) }

    let image: UIImage?
    var sticker = false
    var place: AvatarPlace?
    var tint = AvatarTint.plain
    let initials: String
    let size: CGFloat
    var selected = false

    var body: some View {
        Circle().fill(tint.color)
            .overlay {
                if let image, !sticker {
                    picture(image).frame(width: size, height: size).clipShape(Circle())
                } else if image == nil {
                    Text(initials).font(.poser(size > 150 ? 64 : size > 60 ? 28 : 17, .semibold))
                        .foregroundStyle(tint.ink)
                        .minimumScaleFactor(0.3).lineLimit(1)
                        .padding(size * 0.1)
                }
            }
            .frame(width: size, height: size)
            .overlay {
                if selected { Circle().stroke(Color.poserLink, lineWidth: 3).padding(-4.5) }
            }
            .overlay(alignment: .bottom) {
                if let image, sticker {
                    let pops = spot(image).popsOut(image.size, outline: StickerOutline.points(of: image))
                    let top = pops ? 0 : size / 2
                    let height = size * (pops ? 1 + Self.pop : 1)
                    picture(image)
                        .frame(width: size, height: size)
                        .frame(width: size, height: height, alignment: .bottom)
                        .clipShape(.rect(topLeadingRadius: top, bottomLeadingRadius: size / 2, bottomTrailingRadius: size / 2, topTrailingRadius: top))
                        .animation(.poserFade, value: pops)
                }
            }
            .accessibilityHidden(true)
    }

    private func spot(_ image: UIImage) -> AvatarPlace { place ?? .filling(image.size, sticker: sticker) }

    private func picture(_ image: UIImage) -> some View {
        let place = spot(image)
        let width = place.width * size
        return Group {
            if sticker { StickerArt(image: image, width: width, edge: Self.edge(size)) } else { Image(uiImage: image).resizable().interpolation(.high) }
        }
            .frame(width: width, height: width * image.size.height / max(1, image.size.width))
            .shadow(color: .black.opacity(sticker ? 0.32 : 0), radius: 2.5, y: 3)
            .rotationEffect(.degrees(place.angle))
            .offset(x: place.x * size, y: place.y * size)
    }
}

extension ProfileAvatar {
    @MainActor init(_ store: UserProfileStore, size: CGFloat) {
        self.init(image: store.avatarImage, sticker: store.avatarIsSticker, place: store.profile.look?.place,
                  tint: store.profile.look?.tint ?? .plain, initials: store.initials, size: size)
    }
}

struct ProfileEditor: View {
    private enum Choice: Equatable { case initials, saved, library, shot(UUID) }

    let shots: [CompletedShot]
    @EnvironmentObject private var profile: UserProfileStore
    @EnvironmentObject private var store: ShootStore
    @EnvironmentObject private var accounts: AccountStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var username: String
    @State private var status = UsernameField.Status.idle
    @State private var saving = false
    @State private var choice: Choice
    @State private var image: UIImage?
    @State private var sticker: Bool
    @State private var place: AvatarPlace?
    @State private var tint: AvatarTint
    @State private var changed = false
    @State private var library: UIImage?
    @State private var picked: PhotosPickerItem?
    @State private var request: UUID?
    @State private var problem: String?
    @FocusState private var naming: Bool

    init(shots: [CompletedShot], profile: UserProfileStore, username: String?) {
        self.shots = shots
        _username = State(initialValue: username ?? "")
        let look = profile.profile.look
        _name = State(initialValue: profile.profile.displayName)
        _image = State(initialValue: profile.avatarImage)
        _sticker = State(initialValue: profile.avatarIsSticker)
        _place = State(initialValue: look?.place)
        _tint = State(initialValue: look?.tint ?? .plain)
        let source = look?.shot.flatMap { id in shots.first { $0.id == id } }
        _choice = State(initialValue: profile.avatarImage == nil ? .initials : source.map { .shot($0.id) } ?? .saved)
    }

    private var blankName: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var badUsername: Bool {
        guard let account = accounts.account else { return false }
        return username.isEmpty ? account.username != nil : !UsernameField.allows(username, status)
    }
    private var savedIsListed: Bool {
        guard profile.avatarImage != nil else { return true }
        return profile.profile.look?.shot.map { id in shots.contains { $0.id == id } } ?? false
    }
    private var hasBoth: Bool {
        switch choice {
        case .shot, .library: true
        case .initials, .saved: false
        }
    }

    var body: some View {
        GeometryReader { screen in
            let size = min(220, screen.size.height * 0.3)
            VStack(spacing: 16) {
                preview(size)
                nameField
                ScrollView {
                    VStack(spacing: 22) {
                        if accounts.account != nil {
                            VStack(spacing: 18) {
                                UsernameField(text: $username, status: $status, centered: true)
                                    .font(.poser(17, .medium))
                                    .padding(.horizontal, 18).frame(minHeight: 54)
                                    .background(Color.poserTile, in: RoundedRectangle(cornerRadius: 16))
                                if username != accounts.account?.username ?? "" { UsernameNote(text: username, status: status) }
                            }
                        }
                        if hasBoth { kinds }
                        if image == nil || sticker { tints }
                        choices
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .frame(maxWidth: 540)
                    .frame(maxWidth: .infinity)
                    .animation(.poserFade, value: hasBoth)
                    .animation(.poserFade, value: sticker)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                ReviewCircle("Close", symbol: "close") { dismiss() }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 9)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            BusyAction(title: "Done", busy: saving, ready: request == nil && !blankName && !badUsername, action: save)
                .modifier(StickerBar())
        }
        .disabled(saving)
        .foregroundStyle(Color.poserInk)
        .background(Color.poserPage.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: choice)
        .sensoryFeedback(.selection, trigger: tint)
        .task(id: picked) { await importPicked() }
        .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        }
    }

    private func preview(_ size: CGFloat) -> some View {
        ProfileAvatar(image: image, sticker: sticker, place: place, tint: tint,
                      initials: UserProfile.initials(blankName ? profile.profile.displayName : name), size: size)
            .overlay { if request != nil { ProgressView().controlSize(.large) } }
            .overlay(alignment: .bottom) {
                if image != nil {
                    StickerTouch { move, zoom, turn in adjust(CGSize(width: move.width / size, height: move.height / size), zoom, turn) }
                        .frame(width: size + 80, height: size * 1.2)
                        .allowsHitTesting(request == nil)
                }
            }
            .padding(.top, size * ProfileAvatar.pop)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Your picture")
            .accessibilityActions {
                if image != nil {
                    Button("Move up") { adjust(CGSize(width: 0, height: -0.1)) }
                    Button("Move down") { adjust(CGSize(width: 0, height: 0.1)) }
                    Button("Move left") { adjust(CGSize(width: -0.1, height: 0)) }
                    Button("Move right") { adjust(CGSize(width: 0.1, height: 0)) }
                    Button("Bigger") { adjust(zoom: 1.2) }
                    Button("Smaller") { adjust(zoom: 1 / 1.2) }
                }
            }
    }

    private var nameField: some View {
        TextField("Name", text: $name)
            .textContentType(.name)
            .submitLabel(.done)
            .focused($naming)
            .font(.poser(20, .semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18).frame(minHeight: 54)
            .background(Color.poserTile, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 20)
            .frame(maxWidth: 540)
            .onChange(of: name) { if name.count > UserProfile.nameLimit { name = String(name.prefix(UserProfile.nameLimit)) } }
    }

    private var kinds: some View {
        HStack(spacing: 8) {
            ForEach([true, false], id: \.self) { kind in
                Button { choose(choice, asSticker: kind) } label: {
                    Text(kind ? "Sticker" : "Photo").font(.poser(15, .semibold))
                        .foregroundStyle(sticker == kind ? .white : Color.poserInk)
                        .padding(.horizontal, 16).frame(minHeight: 34)
                        .background(sticker == kind ? Color.poserBlue : .poserTile, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.poser)
                .accessibilityAddTraits(sticker == kind ? .isSelected : [])
            }
        }
        .disabled(request != nil)
    }

    private var tints: some View {
        HStack(spacing: 0) {
            ForEach(AvatarTint.allCases, id: \.self) { option in
                Button { withAnimation(.poserFade) { tint = option } } label: {
                    Circle().fill(option.color)
                        .frame(width: 34, height: 34)
                        .overlay { if tint == option { Circle().stroke(Color.poserLink, lineWidth: 3).padding(-4.5) } }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.poser)
                .accessibilityLabel(option == .plain ? "Plain background" : "\(option.rawValue.capitalized) background")
                .accessibilityAddTraits(tint == option ? .isSelected : [])
            }
        }
    }

    private var choices: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 12)], spacing: 22) {
            option(.initials, "Use your initials") {
                ProfileAvatar(image: nil, tint: tint, initials: UserProfile.initials(name), size: 72, selected: choice == .initials)
            }
            PhotosPicker(selection: $picked, matching: .images) {
                Icon(name: "plus")
                    .frame(width: 72, height: 72).background(Color.poserTile, in: Circle())
            }
            .buttonStyle(.poser)
            .accessibilityLabel("Choose a photo from your library")
            if let library {
                option(.library, "Use the photo from your library") {
                    AvatarOption(image: library, tint: tint, selected: choice == .library) { await StickerRenderer.sticker(from: library) }
                }
            }
            if !savedIsListed {
                option(.saved, "Use your current picture") {
                    ProfileAvatar(image: profile.avatarImage, sticker: profile.avatarIsSticker, place: profile.profile.look?.place,
                                  tint: tint, initials: "", size: 72, selected: choice == .saved)
                }
            }
            ForEach(shots) { shot in
                if let thumbnail = store.photoThumbnail(for: shot) {
                    let url = store.photoURL(for: shot)
                    option(.shot(shot.id), "Use sticker from \(shotDay(shot.createdAt))") {
                        AvatarOption(image: thumbnail, tint: tint, selected: choice == .shot(shot.id)) { await StickerRenderer.cutout(at: url)?.image }
                    }
                }
            }
        }
    }

    private func option(_ option: Choice, _ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        Button { if option != choice { choose(option) } } label: { content() }
            .buttonStyle(.poser)
            .accessibilityLabel(label)
            .accessibilityAddTraits(choice == option ? .isSelected : [])
    }

    private func adjust(_ move: CGSize = .zero, _ zoom: CGFloat = 1, _ turn: Double = 0) {
        guard let image else { return }
        place = (place ?? .filling(image.size, sticker: sticker)).adjusted(move: move, zoom: zoom, turn: turn, image.size, sticker: sticker)
    }

    private func adjust(zoom: CGFloat) { adjust(.zero, zoom) }

    private func choose(_ next: Choice, asSticker: Bool = true) {
        let switching = next == choice
        guard !switching || asSticker != sticker else { return }
        naming = false
        request = nil
        switch next {
        case .initials:
            show(next, nil, sticker: false, at: nil)
        case .saved:
            show(next, profile.avatarImage, sticker: profile.avatarIsSticker, at: profile.profile.look?.place)
            changed = false
        case .library, .shot:
            let shot = shots.first { next == .shot($0.id) }
            guard let plain = shot.map({ store.photo(for: $0) }) ?? library else {
                problem = "This photo couldn’t be opened. Choose another photo."
                return
            }
            let previous = choice
            choice = next
            let id = UUID()
            request = id
            Task {
                var art: UIImage?
                if asSticker {
                    if let shot { art = await StickerRenderer.cutout(at: store.photoURL(for: shot))?.image }
                    else { art = await StickerRenderer.sticker(from: plain) }
                }
                guard request == id else { return }
                if asSticker, art == nil, switching {
                    request = nil
                    choice = previous
                    problem = "This photo couldn’t be made into a sticker."
                    return
                }
                let spot = await AvatarPlace.finding(in: art ?? plain, sticker: art != nil)
                guard request == id else { return }
                request = nil
                show(next, art ?? plain, sticker: art != nil, at: spot)
            }
        }
    }

    private func show(_ next: Choice, _ picture: UIImage?, sticker isSticker: Bool, at spot: AvatarPlace?) {
        withAnimation(.poserFade) {
            choice = next
            image = picture
            sticker = isSticker
            place = spot
        }
        changed = true
    }

    private func importPicked() async {
        guard let picked else { return }
        let id = UUID()
        request = id
        let data = try? await picked.loadTransferable(type: Data.self)
        // Drawn upright and smaller, because camera photos are huge and carry a rotation.
        let photo = await data.flatMap(UIImage.init(data:))?.byPreparingThumbnail(ofSize: CGSize(width: 1600, height: 1600))
        guard !Task.isCancelled, request == id else { return }
        request = nil
        self.picked = nil
        guard let photo else {
            problem = "This photo couldn’t be opened. Choose another photo."
            return
        }
        if choice == .library { choice = .saved }
        library = photo
        choose(.library)
    }

    private func save() {
        let shot: UUID? = switch choice {
        case .shot(let id): id
        case .saved: profile.profile.look?.shot
        case .initials, .library: nil
        }
        let picture: UserProfileStore.Picture = if !changed { .keep } else if let image { sticker ? .sticker(image) : .photo(image) } else { .initials }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await accounts.save(name: name.trimmingCharacters(in: .whitespacesAndNewlines), username: username.isEmpty ? nil : username)
                try profile.edit(name: name, picture: picture, look: AvatarLook(place: place, tint: tint, shot: shot))
                dismiss()
            } catch AccountError.usernameTaken {
                status = .taken
            } catch let error as AccountError {
                problem = error.message
            } catch {
                problem = "Your profile couldn’t be saved. Try again."
            }
        }
    }
}

private struct AvatarOption: View {
    let image: UIImage
    let tint: AvatarTint
    let selected: Bool
    let cutout: () async -> UIImage?
    @State private var sticker: UIImage?
    @State private var place: AvatarPlace?
    @State private var ready = false

    var body: some View {
        ProfileAvatar(image: ready ? sticker ?? image : nil, sticker: sticker != nil, place: place, tint: tint, initials: "", size: 72, selected: selected)
            .task(id: image) {
                let art = await cutout()
                let spot = await AvatarPlace.finding(in: art ?? image, sticker: art != nil)
                guard !Task.isCancelled else { return }
                withAnimation(.poserFade) { (sticker, place, ready) = (art, spot, true) }
            }
    }
}

/// Every pose that isn't on the page yet.
struct StickerSource: View {
    let shots: [CompletedShot]
    let onPick: (CompletedShot) -> Void
    let onBrowse: () -> Void
    @EnvironmentObject private var store: ShootStore

    var body: some View {
        VStack(spacing: 18) {
            Text(shots.isEmpty ? "All your shots are on your page" : "Pick a photo to peel")
                .font(.poser(20, .semibold)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            if shots.isEmpty {
                Text("Take another one to get more stickers.").font(.poser(17)).foregroundStyle(Color.poserSecondary)
                    .multilineTextAlignment(.center)
                FilledAction("Pick a pose", action: onBrowse).padding(.top, 6)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                        ForEach(shots) { shot in
                            Button { onPick(shot) } label: {
                                ShotPicture(shot: shot, wide: false)
                                    .aspectRatio(ShotRows.aspect(3), contentMode: .fit)
                                    .clipped()
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.poser)
                            .accessibilityLabel("Photo from \(shotDay(shot.createdAt))")
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .padding(.bottom, 20)
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 34)
        .frame(maxWidth: 650)
        .frame(maxWidth: .infinity)
        .foregroundStyle(Color.poserInk)
        .presentationBackground(Color.poserSheet)
        .presentationCornerRadius(36)
        .presentationDetents(shots.isEmpty ? [.height(260)] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
