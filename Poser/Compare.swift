import SwiftUI

/// The pose photo next to what they just shot, and the one thing to change. For the person posing, who hasn't seen any of it yet.
struct CompareView: View {
    let shotID: UUID
    /// The print it grows out of and goes back to, on screen.
    let pile: CGRect?
    /// Nil when there is no other pose to go to.
    let onNext: (() -> Void)?
    /// The pose in these photos, which isn't always the one the camera is on by now. Comes before `onClose`, so the camera is ready underneath.
    let onAgain: (PoseChoice, CoachInstruction?) -> Void
    let onDone: () -> Void
    let onClose: () -> Void

    @EnvironmentObject private var store: ShootStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var active: UUID?
    @State private var photo: [ShotSpec] = []
    @State private var people: [UUID: [ShotSpec]] = [:]
    @State private var verdicts: [UUID: TakeVerdict] = [:]
    @State private var hasRead = false
    /// Someone went to a take themselves, so it stays there.
    @State private var hasChosen = false
    @State private var hidesFix = false
    @State private var saveFailed = false
    @State private var isOpen = false
    /// The photo from the pile is in place, so the real one takes over.
    @State private var hasLanded = false
    /// Takes whose arm already showed where to go.
    @State private var swung: Set<UUID> = []
    @State private var footer: CGFloat = 250
    @ScaledMetric(relativeTo: .title2) private var twoLines: CGFloat = 54

    /// Oldest first.
    private var pose: ShotPose? {
        store.outings.first { $0.shots.contains { $0.id == shotID } }?.poses.first { $0.takes.contains { $0.id == shotID } }
            .map { ShotPose(id: $0.id, takes: $0.takes.sorted { $0.createdAt < $1.createdAt }) }
    }

    var body: some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets, full = geometry.size.height + insets.top + insets.bottom
            if let pose, let shot = pose.takes.first(where: { $0.id == active }) ?? pose.takes.last {
                let stage = Stage(size: CGSize(width: geometry.size.width, height: max(300, full - footer)), top: insets.top,
                                  reference: CompareSubject(store.referenceThumbnail(for: shot), photo.compactMap(\.body)))
                ZStack(alignment: .topLeading) {
                    ScrollView {
                        VStack(spacing: 0) {
                            photos(shot, pose: pose, stage: stage)
                            controls(shot, pose: pose)
                                .padding(.top, 16)
                                .padding(.bottom, 34)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.down) } action: { footer = $0 }
                                .opacity(isOpen ? 1 : 0)
                                // Never on top of the camera's own line and buttons.
                                .animation(isOpen ? .easeOut(duration: 0.25).delay(0.08) : .easeOut(duration: 0.08), value: isOpen)
                                .offset(y: isOpen || !flies ? 0 : 28)
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    if flies, let pile { flight(shot, from: pile, stage: stage) }
                }
                .ignoresSafeArea()
            }
        }
        .background(Color.poserPage.opacity(isOpen ? 1 : 0).ignoresSafeArea().animation(.easeOut(duration: isOpen ? 0.12 : 0.3), value: isOpen))
        .foregroundStyle(Color.poserInk)
        .overlay(alignment: .topLeading) {
            ReviewCircle("Back to camera", symbol: "close", overPhoto: true) { leave(onClose) }
                .padding(.leading, 16)
                .padding(.top, 9)
                .opacity(isOpen ? 1 : 0)
        }
        .allowsHitTesting(isOpen)
        .onAppear {
            guard active == nil else { return }
            guard let pose else { return onClose() }
            active = (pose.closest ?? pose.takes.last)?.id
        }
        .task {
            // How tall the text is takes a moment. Library poses are known by then, and they decide which way the photo goes.
            // An import can take seconds, so it doesn't wait for those.
            for tick in 0..<10 where tick < 3 || photo.isEmpty { try? await Task.sleep(for: .milliseconds(16)) }
            withAnimation(slide, completionCriteria: .logicallyComplete) { isOpen = true } completion: { if isOpen { hasLanded = true } }
        }
        .task(id: active) { await read() }
        // The last few are often still being read when this opens.
        .onChange(of: hasRead ? pose?.closest?.id : nil) { _, closest in
            if let closest, !hasChosen { withAnimation(slide) { active = closest } }
        }
        .sensoryFeedback(.selection, trigger: active) { _, _ in hasChosen }
        .alert("Couldn’t save your pick", isPresented: $saveFailed) { Button("OK", role: .cancel) { } }
    }

    private var slide: Animation { reduceMotion ? .poserFade : .poserRise }
    private var flies: Bool { pile != nil && !reduceMotion }

    private func leave(_ next: @escaping () -> Void) {
        guard isOpen else { return }
        hasLanded = false
        withAnimation(slide, completionCriteria: .logicallyComplete) { isOpen = false } completion: { next() }
    }

    private func read() async {
        guard let active, let takes = pose?.takes, let shot = takes.first(where: { $0.id == active }), let image = store.reference(for: shot) else { return }
        let pose = PoseChoice(id: shot.poseID, image: image, pair: shot.pair)
        let wanted = await PoseReadings.read(pose).value?.people ?? []
        // Before anything slower, because it decides how the photos are laid out.
        if photo.isEmpty { photo = wanted }
        let details = await PoseReadings.details(of: pose).value
        guard !Task.isCancelled else { return }
        for take in [shot] + takes where verdicts[take.id] == nil {
            let found = await PoseReadings.take(take, photo: store.photo(for: take)).value?.people ?? []
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : slide) {
                people[take.id] = found
                verdicts[take.id] = TakeVerdict(photo: wanted, take: found, details: details, isClose: BodyReader.readsClosely)
            }
        }
        hasRead = true
    }

    /// How the two photos share the screen.
    private struct Stage {
        let size: CGSize
        let reference: CompareSubject
        let isStacked: Bool
        let tile: CGSize
        /// Clear of the status bar and the button, except in the lower one of two.
        let room: CGFloat
        /// The half for the take.
        var half: CGRect { CGRect(origin: isStacked ? CGPoint(x: 0, y: tile.height + 2) : CGPoint(x: tile.width + 2, y: 0), size: tile) }

        init(size: CGSize, top: CGFloat, reference: CompareSubject) {
            self.size = size
            self.reference = reference
            isStacked = reference.isWide(in: size)
            tile = isStacked ? CGSize(width: size.width, height: (size.height - 2) / 2) : CGSize(width: (size.width - 2) / 2, height: size.height)
            room = top + (isStacked ? 9 : 60)
        }
    }

    private func places(_ take: CompletedShot, on stage: Stage) -> [CGRect] {
        // With room for the arm where it should be.
        let bodies = people[take.id]?.compactMap(\.body) ?? [], moved = if case .fix(let fix) = verdicts[take.id] { [fix.body] } else { [Body3D]() }
        return CompareSubject.places([stage.reference, CompareSubject(store.photoThumbnail(for: take), bodies + moved)], in: stage.tile, top: stage.room)
    }

    /// The print from the pile on its way to its half. It stays there unseen, ready for the way back.
    private func flight(_ shot: CompletedShot, from pile: CGRect, stage: Stage) -> some View {
        let window = isOpen ? stage.half : pile, corner: CGFloat = isOpen ? 0 : 7
        let shape = UnevenRoundedRectangle(topLeadingRadius: corner, bottomLeadingRadius: isOpen && stage.isStacked ? 30 : corner,
                                           bottomTrailingRadius: isOpen ? 30 : corner, topTrailingRadius: corner)
        return ZStack {
            if let thumbnail = store.photoThumbnail(for: shot) {
                CoverPhoto(thumbnail: thumbnail, url: store.photoURL(for: shot), place: isOpen ? places(shot, on: stage)[1] : nil)
            }
        }
        .overlay(alignment: .bottom) { label("You").opacity(isOpen ? 1 : 0) }
        .frame(width: window.width, height: window.height)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.white, lineWidth: isOpen ? 0 : 4) }
        .rotationEffect(.degrees(isOpen ? 0 : -1))
        .position(x: window.midX, y: window.midY)
        .id(shot.id)
        .opacity(hasLanded ? 0 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func photos(_ shot: CompletedShot, pose: ShotPose, stage: Stage) -> some View {
        let tile = stage.tile, isStacked = stage.isStacked, away = isOpen || !flies
        let layout = isStacked ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        return layout {
            Group {
                if let original = store.referenceThumbnail(for: shot) {
                    let place = places(shot, on: stage)[0]
                    CoverPhoto(thumbnail: original, url: store.referenceURL(for: shot), place: place)
                        // Swiping doesn't animate anything by itself, and each take can need another size.
                        .animation(reduceMotion ? nil : slide, value: shot.id)
                } else { Color.poserTile }
            }
            .overlay(alignment: .bottom) { label("The photo") }
            .frame(width: tile.width, height: tile.height)
            .clipped()
            .offset(x: away || isStacked ? 0 : -tile.width, y: away || !isStacked ? 0 : -tile.height)
            .accessibilityElement()
            .accessibilityLabel("The pose photo")
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(pose.takes) { take in
                        let place = places(take, on: stage)[1]
                        ZStack {
                            if let thumbnail = store.photoThumbnail(for: take) {
                                CoverPhoto(thumbnail: thumbnail, url: store.photoURL(for: take), place: place)
                            }
                            if case .fix(let fix) = verdicts[take.id], !fix.limbs.isEmpty, take.isBest != true, let spec = people[take.id]?[fix.person], let own = spec.body {
                                FixedLimb(fix: fix, own: own, aspect: spec.imageAspect, place: place, isWaiting: take.id != shot.id || !hasLanded,
                                          swings: !reduceMotion && !swung.contains(take.id)) { swung.insert(take.id) }
                                    .opacity(hidesFix ? 0 : 0.88)
                            }
                        }
                        .frame(width: tile.width, height: tile.height)
                        .clipped()
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
            .scrollPosition(id: Binding(get: { active }, set: { if let id = $0, id != active { hasChosen = true; active = id } }))
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .overlay(alignment: .bottom) { label("You") }
            .frame(width: tile.width, height: tile.height)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.poserFade) { hidesFix.toggle() } }
            .accessibilityElement()
            .opacity(hasLanded || !flies ? 1 : 0)
            .accessibilityLabel("Your photo, \((pose.takes.firstIndex { $0.id == shot.id } ?? 0) + 1) of \(pose.takes.count)")
        }
        .frame(width: stage.size.width, height: stage.size.height)
        .clipShape(.rect(bottomLeadingRadius: 30, bottomTrailingRadius: 30))
        .opacity(away && !isOpen ? 0 : 1)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.poser(15, .semibold)).foregroundStyle(.white)
            // Any bigger and it covers the people.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.top, 36).padding(.bottom, 14)
            .frame(maxWidth: .infinity)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
            .allowsHitTesting(false)
    }

    private func controls(_ shot: CompletedShot, pose: ShotPose) -> some View {
        let isBest = shot.isBest == true, verdict = verdicts[shot.id]
        let line = if isBest { "Your best take" } else {
            switch verdict {
            case nil: "Comparing"
            case .fix(let fix): fix.text
            case .matches: "This one matches"
            case .unclear: pose.takes.count > 1 ? "Which one do you like?" : "Do you like this one?"
            }
        }
        return VStack(spacing: 12) {
            Text(line)
                .font(.poser(22, .semibold)).tracking(-0.4)
                .foregroundStyle(verdict == nil && !isBest ? Color.poserSecondary : Color.poserInk)
                .multilineTextAlignment(.center)
                .id(line)
                .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.1))))
                // Keeps the photos still when a longer line comes in.
                .frame(minHeight: twoLines)
                .padding(.horizontal, 20)
                .accessibilityAddTraits(.isHeader)
            if pose.takes.count > 1 { strip(pose, active: shot.id) }
            // They stay where they are, because the answer can come in just as someone reaches for one. Only the blue moves.
            (textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))) {
                FilledAction(!isBest ? "I like this one" : onNext == nil ? "Go again" : "Done", quiet: isBest || verdict != .matches) {
                    if !isBest { like(shot) } else if onNext == nil { again(shot) } else { onDone() }
                }
                FilledAction(!isBest ? "Go again" : onNext == nil ? "Done" : "Next pose", quiet: !isBest && verdict == .matches) {
                    if !isBest { again(shot) } else if let onNext { leave(onNext) } else { onDone() }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
        }
        .animation(slide, value: shot.id)
        .sensoryFeedback(.impact(weight: .light), trigger: isBest) { _, now in now }
    }

    private func again(_ shot: CompletedShot) {
        guard let image = store.reference(for: shot) else { return leave(onClose) }
        // Nothing is wrong with one they like.
        let fix = if case .fix(let fix) = verdicts[shot.id], shot.isBest != true { fix.tip } else { nil as CoachInstruction? }
        guard isOpen else { return }
        onAgain(PoseChoice(id: shot.poseID, image: image, pair: shot.pair), fix)
        leave(onClose)
    }

    private func like(_ shot: CompletedShot) {
        hasChosen = true
        do { try withAnimation(reduceMotion ? .poserFade : .poserSlap) { try store.pickBest(shot) } } catch { saveFailed = true }
    }

    private func strip(_ pose: ShotPose, active id: UUID) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Array(pose.takes.enumerated()), id: \.element.id) { index, take in
                        Button {
                            hasChosen = true
                            withAnimation(slide) { active = take.id }
                        } label: {
                            Color.poserTile
                                .overlay { if let image = store.photoThumbnail(for: take) { Image(uiImage: image).resizable().scaledToFill() } }
                                .frame(width: 44, height: 58)
                                .clipShape(.rect(cornerRadius: 9))
                                .overlay { RoundedRectangle(cornerRadius: 12.5).stroke(Color.poserBlue, lineWidth: 3).padding(-3.5).opacity(take.id == id ? 1 : 0) }
                                .overlay(alignment: .topTrailing) { if take.isBest == true { PickedMark().scaleEffect(0.8).transition(.mark(reduceMotion)).offset(x: 9, y: -9) } }
                        }
                        .buttonStyle(.poser)
                        .id(take.id)
                        .accessibilityLabel("Photo \(index + 1) of \(pose.takes.count)")
                        .accessibilityValue(take.isBest == true ? "Best take" : "")
                        .accessibilityAddTraits(take.id == id ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 20)
                .frame(height: 72)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollClipDisabled()
            .onChange(of: id, initial: true) { withAnimation(slide) { reader.scrollTo(id, anchor: .center) } }
        }
    }
}

/// Just the arm or leg to move, on their own body. It starts where theirs is and swings to where it should be, once.
private struct FixedLimb: View {
    let fix: TakeFix
    let own: Body3D
    let aspect: CGFloat
    /// Where the whole photo is in this view.
    let place: CGRect
    /// Nobody is looking at this take yet.
    let isWaiting: Bool
    let swings: Bool
    let onSwung: () -> Void
    @Environment(\.displayScale) private var displayScale
    @State private var size = CGSize.zero
    @State private var drawn: (image: CGImage, frame: CGRect)?

    private struct Drawing: Equatable { let fix: TakeFix, place: CGRect, size: CGSize, isWaiting: Bool }

    var body: some View {
        ZStack {
            if let drawn {
                Image(decorative: drawn.image, scale: displayScale).resizable()
                    .frame(width: drawn.frame.width, height: drawn.frame.height)
                    .position(x: drawn.frame.midX, y: drawn.frame.midY)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { size = $0 }
        .task(id: Drawing(fix: fix, place: place, size: size, isWaiting: isWaiting)) { await draw() }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw() async {
        guard !isWaiting, size.width > 0, size.height > 0 else { return }
        if swings {
            // The photo is still gliding into place when the answer comes in.
            try? await Task.sleep(for: .milliseconds(380))
            await show(0, fading: true)
            try? await Task.sleep(for: .milliseconds(220))
            let start = ContinuousClock.now, length = Duration.milliseconds(650)
            while !Task.isCancelled, case let share = (ContinuousClock.now - start) / length, share < 1 {
                await show(UnitCurve.easeInOut.value(at: share))
                // About one picture per refresh. Slower phones skip some, but take as long.
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
        await show(1, fading: !swings)
        if swings, !Task.isCancelled { onSwung() }
    }

    private func show(_ share: Double, fading: Bool = false) async {
        guard !Task.isCancelled else { return }
        let fix = fix, own = own, aspect = aspect, place = place, size = size, scale = displayScale
        let result = await Task.detached(priority: .userInitiated) {
            let there = BodyShape(fix.body, aspect: aspect)
            let body = fix.limbs.reduce(own) { $0.bent($1.joints, like: there, aspect: aspect, share: Float(share)) }
                .moved { CGPoint(x: place.minX + $0.x * place.width, y: place.minY + $0.y * place.height) }
            return PoseBodyRenderer.shared?.render([body], focus: fix.limbs, pink: fix.person == 1 ? [0] : [], alone: true, in: size, scale: scale)
        }.value
        guard !Task.isCancelled else { return }
        withAnimation(fading ? .easeOut(duration: 0.16) : nil) { drawn = result }
    }
}

/// One of the two photos, and who is in it.
struct CompareSubject {
    let size: CGSize
    /// Around everyone, as a share of the photo. Nil when nobody could be read.
    private var box: CGRect?
    private var middle = CGPoint.zero
    /// Photo heights in a meter.
    private var meter: CGFloat = 1

    init(size: CGSize, bodies: [Body3D]) {
        self.size = size
        guard !bodies.isEmpty, size.width > 0, size.height > 0 else { return }
        let count = CGFloat(bodies.count)
        let whole = bodies.map { $0.boxInFrame(aspect: size.width / size.height) }.reduce(CGRect.null) { $0.union($1) }
        guard !whole.isNull, whole.width > 0, whole.height > 0 else { return }
        box = whole
        middle = CGPoint(x: whole.midX, y: bodies.map(\.middle.y).reduce(0, +) / count)
        meter = bodies.map(\.pointsPerMeter).reduce(0, +) / count
    }

    init(_ photo: UIImage?, _ bodies: [Body3D]) {
        self.init(size: photo?.size ?? CGSize(width: 3, height: 4), bodies: bodies)
    }

    /// Sitting, lying and most duo poses are bigger with one photo above the other.
    func isWide(in room: CGSize) -> Bool {
        guard let box else { return size.width > size.height }
        let width = box.width * size.width, height = box.height * size.height
        return min(room.height / 2 / height, room.width / width) > min(room.height / height, room.width / 2 / width)
    }

    /// Where both photos go in a frame of this size, so the people in them are as big as each other and at the same height.
    static func places(_ subjects: [CompareSubject], in tile: CGSize, top: CGFloat) -> [CGRect] {
        func filling(_ subject: CompareSubject) -> CGFloat { max(tile.height, tile.width * subject.size.height / subject.size.width) }
        guard subjects.allSatisfy({ $0.box != nil }) else {
            return subjects.map { subject in
                let height = filling(subject), width = height * subject.size.width / subject.size.height
                return CGRect(x: (tile.width - width) / 2, y: (tile.height - height) / 2, width: width, height: height)
            }
        }
        // The names over the photos need the bottom.
        let room = max(tile.height - top - 44, 1)
        let fitting = subjects.map { min(room / $0.box!.height, tile.width / ($0.box!.width * $0.size.width / $0.size.height)) * $0.meter }.min()!
        let meter = max(fitting, subjects.map { filling($0) * $0.meter }.max()!)
        let heights = subjects.map { meter / $0.meter }
        let above = zip(subjects, heights).map { ($0.middle.y - $0.box!.minY) * $1 }.max()!
        let below = zip(subjects, heights).map { ($0.box!.maxY - $0.middle.y) * $1 }.max()!
        // Heads stay in when not everything fits.
        var line = top + above + max(room - above - below, 0) / 2
        let lowest = zip(subjects, heights).map { tile.height - $1 + $0.middle.y * $1 }.max()!, highest = zip(subjects, heights).map { $0.middle.y * $1 }.min()!
        if lowest <= highest { line = min(max(line, lowest), highest) }
        return zip(subjects, heights).map { subject, height in
            let width = height * subject.size.width / subject.size.height
            return CGRect(x: min(max(tile.width / 2 - subject.middle.x * width, tile.width - width), 0),
                          y: min(max(line - subject.middle.y * height, tile.height - height), 0), width: width, height: height)
        }
    }
}
