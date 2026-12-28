import CoreMotion
import MetalKit
import SwiftUI

/// How a sticker behaves while it is pulled: it follows the finger, sticks back down if let go early, and comes off past halfway.
struct Peel {
    typealias Point = SIMD2<Float>

    static let rest: Float = 40
    static let turn: Float = -0.05
    static let restPull = simd_normalize(Point(-0.55, -0.83))
    private static let dragThreshold: Float = 20
    private static let adjustmentThreshold: Float = 8
    private static let give: Float = 1.25

    let edge: [Point]
    let stuck: CGRect
    let home: CGRect
    let photo: CGRect
    /// How far the corner stays lifted when no one is pulling.
    var restingTravel = rest
    var drag: Point?
    private var steadyDrag: Point?
    private(set) var isOff = false
    private(set) var pull = restPull
    private(set) var travel: Float = 0
    private var speed: Float = 0
    private var pulling = false
    private var fold: Float = 0
    private var foldSpeed: Float = 0
    private var fly: Float = 0
    private var flySpeed: Float = 0

    /// `edge` is the sticker's outline from 0 to 1. Only the part inside the photo can be grabbed.
    init(edge: [Point], stuck: CGRect, home: CGRect, photo: CGRect) {
        self.edge = edge
        self.stuck = stuck
        self.home = home
        self.photo = photo
    }

    private var frame: CGRect {
        let t = CGFloat(fly)
        return CGRect(x: stuck.minX + (home.minX - stuck.minX) * t, y: stuck.minY + (home.minY - stuck.minY) * t,
                      width: stuck.width + (home.width - stuck.width) * t, height: stuck.height + (home.height - stuck.height) * t)
    }

    private func span(_ frame: CGRect, visibleOnly: Bool) -> (low: Float, high: Float) {
        let size = Point(Float(frame.width), Float(frame.height))
        var low = Float.infinity, high = -Float.infinity
        for point in edge {
            let p = point * size
            if visibleOnly, !photo.contains(CGPoint(x: frame.minX + CGFloat(p.x), y: frame.minY + CGFloat(p.y))) { continue }
            let along = simd_dot(p, pull)
            low = min(low, along)
            high = max(high, along)
        }
        return low < high ? (low, high) : (0, 1)
    }

    var progress: Float {
        let span = span(stuck, visibleOnly: true)
        return isOff ? 1 : min(1, travel / (span.high - span.low))
    }

    var isSettled: Bool {
        isOff && abs(fly - 1) < 0.001 && abs(flySpeed) < 0.01 && fold == 0
    }

    mutating func letGo(predicted: Point) {
        let releasedDrag = drag
        drag = nil
        steadyDrag = nil
        guard !isOff, let releasedDrag, simd_length(releasedDrag) > Self.dragThreshold else { return }
        let span = span(stuck, visibleOnly: true), reach = span.high - span.low
        let ahead = travelTarget(for: predicted)
        if travel > reach * 0.42 || (travel > reach * 0.14 && ahead > reach * 0.8) { pullOff() }
    }

    mutating func pullOff() {
        guard !isOff, !pulling else { return }
        pulling = true
        speed = max(speed, 500)
    }

    /// Lifts the corner a little further and lets it fall back, to show it is loose.
    mutating func nudge() {
        guard !isOff, !pulling, drag == nil else { return }
        speed += 1500
    }

    /// The tip of the curl at rest, which is where a finger goes to pull.
    var corner: CGPoint {
        let size = Point(Float(stuck.width), Float(stuck.height))
        let inside = edge.map { CGPoint(x: stuck.minX + CGFloat($0.x * size.x), y: stuck.minY + CGFloat($0.y * size.y)) }
            .filter(photo.contains)
        return inside.min { $0.x * CGFloat(Self.restPull.x) + $0.y * CGFloat(Self.restPull.y) < $1.x * CGFloat(Self.restPull.x) + $1.y * CGFloat(Self.restPull.y) }
            ?? CGPoint(x: stuck.midX, y: stuck.midY)
    }

    mutating func skipToOff() {
        isOff = true
        (fly, flySpeed, fold, foldSpeed) = (1, 0, 0, 0)
    }

    mutating func step(_ time: Float) {
        if isOff { return settle(time) }

        let minimumDrag = steadyDrag == nil ? Self.dragThreshold : Self.dragThreshold - Self.adjustmentThreshold
        if let drag, !pulling, simd_length(drag) > minimumDrag {
            let previous = steadyDrag ?? drag
            let targetDrag = simd_distance(drag, previous) > Self.adjustmentThreshold ? drag : previous
            steadyDrag = targetDrag
            let heading = atan2(pull.y, pull.x)
            let turn = (atan2(targetDrag.y, targetDrag.x) - heading).remainder(dividingBy: 2 * .pi)
            let angle = heading + turn * (1 - exp(-time * 20))
            pull = Point(cos(angle), sin(angle))
            let before = travel
            let target = travelTarget(for: targetDrag)
            travel += (target - travel) * (1 - exp(-time * 45))
            speed = max(0, (travel - before) / max(time, 0.001))
        } else if pulling {
            speed += time * 2600
            travel += speed * time
        } else {
            steadyDrag = nil
            speed += ((restingTravel - travel) * 230 - speed * 19) * time
            travel = max(0, travel + speed * time)
        }

        let span = span(stuck, visibleOnly: true)
        if pulling, travel >= span.high - span.low {
            isOff = true
            fold = (span.low + (travel + .pi * radius) / 2 - self.span(stuck, visibleOnly: false).low) / Float(stuck.width)
        }
    }

    private func travelTarget(for translation: Point) -> Float {
        restingTravel + max(0, simd_dot(translation, pull) - Self.dragThreshold) * Self.give
    }

    private mutating func settle(_ time: Float) {
        flySpeed += ((1 - fly) * 150 - flySpeed * 17) * time
        fly += flySpeed * time
        foldSpeed += (-fold * 170 - foldSpeed * 24) * time
        fold += foldSpeed * time
        if fold < 0.004 { (fold, foldSpeed) = (0, 0) }
    }

    private var radius: Float { min(travel * 0.16, 26) }

    func look(in view: CGSize, tilt: Point) -> StickerInk.Look {
        let frame = frame
        var look = StickerInk.Look()
        look.view = Point(Float(view.width), Float(view.height))
        look.origin = Point(Float(frame.minX), Float(frame.minY))
        look.size = Point(Float(frame.width), Float(frame.height))
        let open = Float(max(0, fly)) * 1500
        look.clip = SIMD4(Float(photo.minX - frame.minX) - open, Float(photo.minY - frame.minY) - open,
                          Float(photo.maxX - frame.minX) + open, Float(photo.maxY - frame.minY) + open)
        look.pull = pull
        if isOff {
            let distance = fold * look.size.x
            look.radius = min(max(0, distance) * 0.3, 26)
            look.fold = span(frame, visibleOnly: false).low + distance
        } else {
            look.radius = radius
            look.fold = span(stuck, visibleOnly: true).low + (travel + .pi * radius) / 2
        }
        look.turn = Self.turn * fly
        look.lift = min(1, max(0, fly))
        look.tilt = tilt
        return look
    }

    /// The outline of a picture's solid part, from 0 to 1.
    static func edge(of image: CGImage) -> [Point] {
        let width = 64, height = 96
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return [] }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var points: [Point] = []
        for y in 0..<height {
            let solid = (0..<width).filter { pixels[(y * width + $0) * 4 + 3] > 127 }
            guard let first = solid.first, let last = solid.last else { continue }
            // Every solid pixel counts, because the photo's edge can cut through the middle of a row.
            for x in stride(from: first, through: last, by: 3) where pixels[(y * width + x) * 4 + 3] > 127 {
                points.append(Point((Float(x) + 0.5) / Float(width), (Float(y) + 0.5) / Float(height)))
            }
            points.append(Point(Float(first) / Float(width), (Float(y) + 0.5) / Float(height)))
            points.append(Point(Float(last + 1) / Float(width), (Float(y) + 0.5) / Float(height)))
        }
        return points
    }
}

/// Runs the peel every frame and draws it.
@MainActor final class PeelStage: NSObject, MTKViewDelegate {
    var peel: Peel?
    var texture: MTLTexture?
    var onOff: () -> Void = {}
    var onSettled: () -> Void = {}
    /// Kept here so the picture never blinks when the peel moves from the take to its own screen.
    fileprivate lazy var view: MTKView = {
        let view = MTKView(frame: .zero, device: StickerInk.shared?.device)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 120
        view.isUserInteractionEnabled = false
        view.delegate = self
        return view
    }()
    private let motion = CMMotionManager()
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private var tilt = SIMD2<Float>(0, 0)
    private var last: CFTimeInterval = 0
    private var notch = 0

    /// Cuts the person out and lays the sticker over them. Nil when there is no one to cut out.
    func load(_ url: URL, in frame: CGRect, top: CGFloat) async -> Sticker? {
        guard let made = await StickerRenderer.cutout(at: url) else { return nil }
        let ready = await Task.detached(priority: .userInitiated) { () -> (MTLTexture, [Peel.Point])? in
            guard let art = made.image.cgImage, let texture = StickerInk.shared?.texture(art) else { return nil }
            return (texture, Peel.edge(of: art))
        }.value
        guard let ready else { return nil }
        let area = CGRect(x: 40, y: top + 66, width: frame.width - 80, height: frame.height - top - 86)
        texture = ready.0
        peel = Peel(edge: ready.1, stuck: made.place(in: frame), home: made.image.size.fitted(in: area), photo: frame)
        return made
    }

    func wake() {
        last = 0
        view.isPaused = false
    }

    func followMotion() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1 / 60
        motion.startDeviceMotionUpdates()
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        view.isPaused = true
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard var peel, let texture, let ink = StickerInk.shared, let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable else { return }
        let now = CACurrentMediaTime()
        var time = Float(min(0.05, last == 0 ? 1 / 60 : now - last))
        last = now
        let wasOff = peel.isOff
        while time > 0 {
            peel.step(min(time, 1 / 240))
            time -= 1 / 240
        }
        self.peel = peel
        if let gravity = motion.deviceMotion?.gravity {
            tilt += (SIMD2(Float(gravity.x) * 0.9, Float(gravity.y + 0.7) * 0.9) - tilt) * 0.14
        }
        if peel.isOff, !wasOff {
            haptic.impactOccurred(intensity: 1)
            onOff()
        } else if !peel.isOff {
            let reached = Int(max(0, peel.travel - peel.restingTravel * 1.2) / 34)
            if reached != notch, peel.drag != nil { haptic.impactOccurred(intensity: 0.4) }
            notch = reached
        }
        ink.draw(peel.look(in: view.bounds.size, tilt: tilt), texture, into: pass, showing: drawable)
        if peel.isSettled {
            stop()
            onSettled()
        }
    }
}

private struct PeelCanvas: UIViewRepresentable {
    let stage: PeelStage

    func makeUIView(context: Context) -> MTKView { stage.view }
    func updateUIView(_ view: MTKView, context: Context) {}
}

extension Sticker {
    /// Where it was in the photo, when the photo fills this frame.
    func place(in area: CGRect) -> CGRect {
        let scale = max(area.width / source.width, area.height / source.height)
        return CGRect(x: area.midX + (frame.minX - source.width / 2) * scale, y: area.midY + (frame.minY - source.height / 2) * scale,
                      width: frame.width * scale, height: frame.height * scale)
    }
}

/// What the sticker leaves behind on the photo.
private struct PeelBed: View {
    let sticker: Sticker
    let frame: CGRect

    var body: some View {
        let place = sticker.place(in: frame)
        Image(uiImage: sticker.image).resizable().renderingMode(.template)
            .foregroundStyle(Color(white: 0.9).shadow(.inner(color: .black.opacity(0.28), radius: 5, y: 2)))
            .frame(width: place.width, height: place.height)
            .position(x: place.midX, y: place.midY)
    }
}

/// A sticker that already came off its photo on the take screen.
struct PulledSticker: Identifiable {
    let shot: CompletedShot
    let stage: PeelStage
    let sticker: Sticker
    let photo: UIImage?
    var id: UUID { shot.id }
}

/// The best take is a sticker with one loose corner. Pulling the corner peels it, tapping it peels it for you.
struct PeelCorner: View {
    let shot: CompletedShot
    let url: URL
    let size: CGSize
    let photoHeight: CGFloat
    let top: CGFloat
    let onReady: (Bool) -> Void
    let onPulled: (PulledSticker) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage = PeelStage()
    @State private var sticker: Sticker?
    @State private var photo: UIImage?
    @State private var pulled = false
    @State private var bare = false
    @GestureState private var touching = false

    var body: some View {
        let frame = CGRect(x: 0, y: 0, width: size.width, height: photoHeight)
        ZStack(alignment: .topLeading) {
            if let sticker, let corner = stage.peel?.corner {
                if bare {
                    PeelBed(sticker: sticker, frame: frame)
                        .frame(width: frame.width, height: frame.height)
                        .clipShape(.rect(bottomLeadingRadius: 32, bottomTrailingRadius: 32))
                        .allowsHitTesting(false)
                        .transition(.identity)
                }
                PeelCanvas(stage: stage).allowsHitTesting(false)
                Color.clear.contentShape(Rectangle())
                    .frame(width: 110, height: 110)
                    .onTapGesture(perform: pullOff)
                    .highPriorityGesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                        .updating($touching) { _, touching, _ in touching = true }
                        .onChanged { stage.peel?.drag = SIMD2(Float($0.translation.width), Float($0.translation.height)) }
                        .onEnded { stage.peel?.letGo(predicted: SIMD2(Float($0.predictedEndTranslation.width), Float($0.predictedEndTranslation.height))) })
                    .accessibilityElement()
                    .accessibilityLabel("Peel sticker")
                    .accessibilityHint("Takes the sticker off the photo so you can put it on your page")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default, pullOff)
                    .position(x: min(max(corner.x - 20, 55), frame.width - 55), y: min(corner.y - 30, frame.height - 55))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .transition(.identity)
        .onChange(of: touching) { _, touching in
            // A cancelled drag never ends on its own, so the sticker would hang in the air.
            if !touching, let drag = stage.peel?.drag { stage.peel?.letGo(predicted: drag) }
        }
        .task {
            guard let made = await stage.load(url, in: frame, top: top), !Task.isCancelled else { return }
            let url = url
            photo = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: url.path)?.preparingForDisplay() }.value
            guard !Task.isCancelled else { return }
            stage.onOff = { handOver(made) }
            stage.peel?.restingTravel = 66
            sticker = made
            onReady(true)
            // The drawn sticker has to cover the photo's before the gap goes underneath it.
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            bare = true
            guard !reduceMotion else { return }
            stage.followMotion()
            for wait in [0.7, 2.6, 4] {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                stage.peel?.nudge()
            }
        }
        .onDisappear {
            if !pulled { stage.stop() }
        }
    }

    private func pullOff() {
        guard reduceMotion else { stage.peel?.pullOff(); return }
        guard let sticker, !pulled else { return }
        stage.peel?.skipToOff()
        handOver(sticker)
    }

    private func handOver(_ sticker: Sticker) {
        pulled = true
        onPulled(PulledSticker(shot: shot, stage: stage, sticker: sticker, photo: photo))
    }
}

struct PeelView: View {
    let shot: CompletedShot
    private let alreadyPulled: Bool
    @EnvironmentObject private var store: ShootStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var stage: PeelStage
    @State private var photo: UIImage?
    @State private var sticker: Sticker?
    @AppStorage("poser.hasPeeled") private var hasPeeled = false
    @State private var held: HeldSticker?
    @State private var landed = false
    @State private var shown: Bool
    @State private var off = false
    @State private var failed = false

    init(shot: CompletedShot) {
        self.shot = shot
        alreadyPulled = false
        _stage = State(initialValue: PeelStage())
        _shown = State(initialValue: false)
    }

    init(_ pulled: PulledSticker) {
        shot = pulled.shot
        alreadyPulled = true
        _stage = State(initialValue: pulled.stage)
        _photo = State(initialValue: pulled.photo)
        _sticker = State(initialValue: pulled.sticker)
        _shown = State(initialValue: true)
    }

    var body: some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let full = CGSize(width: geometry.size.width, height: geometry.size.height + insets.top + insets.bottom)
            let frame = CGRect(x: 0, y: 0, width: full.width, height: max(245, full.height - 264))
            ZStack(alignment: .top) {
                Color.poserPage
                page
                    .padding(.top, insets.top + 62)
                    .padding(.bottom, insets.bottom)
                    .opacity(off ? 1 : 0)
                    .allowsHitTesting(off)
                    .accessibilityHidden(!off)
                photoLayer(frame)
                    .offset(y: off && !reduceMotion ? full.height : 0)
                    .opacity(off && reduceMotion ? 0 : 1)
                VStack(spacing: 0) {
                    Color.clear.frame(height: frame.height)
                    controls
                        .padding(.horizontal, 20)
                        .frame(maxWidth: 540)
                }
                .allowsHitTesting(!off)
                if sticker != nil, !landed {
                    PeelCanvas(stage: stage)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
                HStack {
                    ReviewCircle("Close", symbol: "close", overPhoto: !off, action: close)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, insets.top + 8)
            }
            .frame(width: full.width, height: full.height)
            .ignoresSafeArea()
            .task { await prepare(frame, top: insets.top) }
        }
        .foregroundStyle(Color.poserInk)
        .opacity(shown ? 1 : 0)
        .accessibilityAction(.escape, close)
        .presentationBackground(.clear)
        .onDisappear { stage.stop() }
    }

    private var page: some View {
        StickerBoard(held: $held, peeling: landed ? nil : shot.id) {
            ProfileHeader()
        } blank: {
            EmptyView()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if landed, held == nil, let sticker {
                HStack(spacing: 12) {
                    FilledAction("Done", action: close)
                    ShareStickerCircle(image: sticker.image)
                }
                .modifier(StickerBar())
            }
        }
    }

    private func photoLayer(_ frame: CGRect) -> some View {
        ZStack {
            Color.poserTile
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill()
                    .frame(width: frame.width, height: frame.height)
            }
            if let sticker {
                PeelBed(sticker: sticker, frame: frame)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .clipShape(.rect(bottomLeadingRadius: 32, bottomTrailingRadius: 32))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2)
            .onChanged { stage.peel?.drag = SIMD2(Float($0.translation.width), Float($0.translation.height)) }
            .onEnded { stage.peel?.letGo(predicted: SIMD2(Float($0.predictedEndTranslation.width), Float($0.predictedEndTranslation.height))) },
                 isEnabled: sticker != nil && !off)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var controls: some View {
        if failed {
            VStack(spacing: 6) {
                Text("Couldn’t make a sticker").font(.poser(22, .semibold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
                Text("Try another photo with one person in clear view.").font(.poser(17)).foregroundStyle(Color.poserSecondary)
                FilledAction("Close", action: close).padding(.top, 18)
            }
            .padding(.top, 26)
            .transition(.opacity)
        } else if !off, !alreadyPulled {
            VStack(spacing: 6) {
                Text("Pull the sticker off").font(.poser(22, .semibold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
                Text("Drag it from any edge.").font(.poser(17)).foregroundStyle(Color.poserSecondary)
                FilledAction("Peel it for me", quiet: true) {
                    if reduceMotion { skip() } else { stage.peel?.pullOff() }
                }
                .disabled(sticker == nil)
                .padding(.top, 18)
            }
            .padding(.top, 26)
            .transition(.opacity)
        }
    }

    private func prepare(_ frame: CGRect, top: CGFloat) async {
        if let sticker {
            guard !off else { return }
            stage.onSettled = { handOver(sticker) }
            stage.wake()
            finishPeel()
            return
        }
        guard photo == nil, let image = store.photo(for: shot) else { return }
        photo = image
        withAnimation(.easeOut(duration: 0.18)) { shown = true }
        let made = await stage.load(store.photoURL(for: shot), in: frame, top: top)
        guard !Task.isCancelled else { return }
        guard let made else {
            withAnimation(.poserFade) { failed = true }
            return
        }
        stage.onOff = finishPeel
        stage.onSettled = { handOver(made) }
        if !reduceMotion { stage.followMotion() }
        withAnimation(.poserFade) { sticker = made }
    }

    private func finishPeel() {
        withAnimation(reduceMotion ? .poserFade : .poserRise) { off = true }
        AccessibilityNotification.Announcement("Sticker peeled").post()
    }

    /// The drawn sticker is swapped for one the page can move, in the same place.
    private func handOver(_ sticker: Sticker) {
        hasPeeled = true
        guard !landed, let home = stage.peel?.home else { return }
        landed = true
        held = HeldSticker(shot: store.shots.first { $0.id == shot.id } ?? shot, image: sticker.image, center: CGPoint(x: home.midX, y: home.midY),
                           size: CGSize(width: home.width / HeldSticker.raise, height: home.height / HeldSticker.raise),
                           angle: Double(Peel.turn) * 180 / .pi, justPeeled: true)
    }

    private func skip() {
        stage.peel?.skipToOff()
        stage.wake()
        finishPeel()
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.15)) { shown = false } completion: { withoutSlide { dismiss() } }
    }
}
