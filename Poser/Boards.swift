import SwiftUI

/// An open board on its way into the camera, with its poses looked up.
struct BoardShoot {
    let id: UUID
    let name: String
    let poses: [UUID]
    /// Set when the only poses left are for the other number of people.
    var isDuo: Bool?

    /// A photo of several people is one pose on a board, whoever in it gets copied.
    static func everyone(in pose: UUID) -> Set<UUID> {
        guard let asset = ReferenceCatalog.asset(id: pose), asset.sharedPhoto == nil else { return [pose] }
        return Set(ReferenceCatalog.withEveryone([pose]))
    }

    func has(_ pose: UUID) -> Bool { poses.contains { Self.everyone(in: $0).contains(pose) } }

    static func summary(poses: Int, shot: Int) -> String {
        let count = poses == 1 ? "1 pose" : "\(poses) poses"
        if shot == 0 { return count }
        return count + (shot < poses ? ", \(shot) shot" : poses == 1 ? ", shot" : ", all shot")
    }
}

/// Up to three people from a board, standing together.
struct BoardCover: View {
    struct Face: Identifiable {
        let id: UUID
        let image: UIImage
        let asset: ReferenceAsset?
    }

    let name: String
    let summary: String
    let faces: [Face]
    var picked = false
    /// Whether everyone jumps in when it shows up.
    var greets = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RoundedRectangle(cornerRadius: 20).fill(Color.poserAvatar)
                .frame(height: 128)
                .overlay(alignment: .bottom) {
                    HStack(alignment: .bottom, spacing: -10) {
                        ForEach(Array(faces.prefix(3).enumerated()), id: \.element.id) { index, face in
                            sticker(face, index)
                                .frame(maxWidth: .infinity)
                                .frame(height: index == 1 || faces.count == 1 ? 132 : 108, alignment: .bottom)
                                .zIndex(index == 1 ? 1 : 0)
                                .transition(.pop(reduceMotion))
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .overlay(alignment: .topTrailing) { if picked { PickedMark().padding(8) } }
            Text(name).font(.poser(17, .semibold)).lineLimit(2).padding(.top, 9)
            Text(summary).font(.poser(15)).foregroundStyle(Color.poserSecondary)
                .contentTransition(reduceMotion ? .opacity : .numericText())
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func sticker(_ face: Face, _ index: Int) -> some View {
        let sticker = StickerView(image: face.image, asset: face.asset)
        if greets { sticker.arrives(after: 0.12 + Double(index) * 0.06) } else { sticker }
    }
}

struct NewBoardCover: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            RoundedRectangle(cornerRadius: 20).fill(Color.poserSheetTile)
                .frame(height: 128)
                .overlay { Icon(name: "plus", size: 28) }
            Text("New board").font(.poser(17, .semibold))
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Stands where the boards go until there is one.
struct FirstBoardRow: View {
    var body: some View {
        HStack(spacing: 14) {
            Icon(name: "plus", size: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text("New board").font(.poser(17, .semibold))
                Text("Collect poses for a trip").font(.poser(15)).foregroundStyle(Color.poserSecondary)
            }
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 18).padding(.vertical, 16)
        .background(Color.poserTile, in: .rect(cornerRadius: 20))
        .contentShape(.rect(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }
}

/// The name of a board, and the places it is for.
struct BoardForm: View {
    let title: String
    let action: String
    let places: [(id: String, title: String, art: String)]
    let onSave: (String, [String]) -> Void

    @State private var name: String
    @State private var picked: [String]
    @State private var height: CGFloat = 340
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize

    init(title: String, action: String, name: String = "", picked: [String] = [],
         places: [(id: String, title: String, art: String)], onSave: @escaping (String, [String]) -> Void) {
        self.title = title
        self.action = action
        self.places = places
        self.onSave = onSave
        _name = State(initialValue: name)
        _picked = State(initialValue: picked)
    }

    private var cleaned: String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.poser(20, .semibold)).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity)
                TextField("Italy, summer", text: $name)
                    .font(.poser(20, .medium))
                    .focused($typing)
                    .submitLabel(.done)
                    .onSubmit(save)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 56)
                    .background(Color.poserSheetTile, in: RoundedRectangle(cornerRadius: 18))
                    .contentShape(Rectangle())
                    .onTapGesture { typing = true }
                    .padding(.top, 20)
                    .accessibilityLabel("Board name")
                if !places.isEmpty {
                    Text("What will be there? You can skip this.")
                        .font(.poser(15)).foregroundStyle(Color.poserSecondary)
                        .padding(.top, 20)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: textSize.isAccessibilitySize ? 2 : 4), spacing: 12) {
                        ForEach(places, id: \.id) { place($0.id, $0.title, $0.art) }
                    }
                    .padding(.top, 12)
                }
                FilledAction(action, action: save).disabled(cleaned.isEmpty).padding(.top, 22)
                    .animation(.poserFade, value: cleaned.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.top, 32)
            .padding(.bottom, 14)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Color.poserInk)
        .sensoryFeedback(.selection, trigger: picked)
        .presentationBackground(Color.poserSheet)
        .presentationCornerRadius(36)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .onAppear { typing = true }
    }

    private func save() {
        guard !cleaned.isEmpty else { return }
        onSave(cleaned, picked)
    }

    private func place(_ id: String, _ title: String, _ art: String) -> some View {
        let on = picked.contains(id)
        return Button {
            withAnimation(reduceMotion ? .poserFade : .poserSlap) {
                if on { picked.removeAll { $0 == id } } else { picked.append(id) }
            }
        } label: {
            VStack(spacing: 6) {
                Image(art).resizable().scaledToFit()
                    .stickerShadow()
                    .frame(height: 58)
                    .overlay(alignment: .bottomTrailing) { if on { PickedMark().transition(.mark(reduceMotion)) } }
                    .scaleEffect(on && !reduceMotion ? 1.07 : 1, anchor: .bottom)
                    .rotationEffect(.degrees(on && !reduceMotion ? -5 : 0))
                    .hops(12, when: on)
                Text(title).font(.poser(15, on ? .semibold : .medium))
                    .foregroundStyle(on ? Color.poserLink : Color.poserSecondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.poser)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Not picked yet. Sits where the check goes.
struct AddMark: View {
    var body: some View {
        Icon(name: "plus", size: 16).foregroundStyle(.black)
            .frame(width: 30, height: 30)
            .background(.white, in: Circle())
            .shadow(color: .black.opacity(0.3), radius: 2.5, y: 1)
            .accessibilityHidden(true)
    }
}
