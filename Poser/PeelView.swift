import CoreMotion
import MetalKit
import SwiftUI

/// How a sticker behaves while it is pulled: it follows the finger, sticks back down if let go early, and comes off past halfway.
struct Peel {
    typealias Point = SIMD2<Float>

    static let rest: Float = 40
    static let restPull = simd_normalize(Point(-0.55, -0.83))
    private static let dragThreshold: Float = 16
    private static let give: Float = 1.25

    let edge: [Point]
    let stuck: CGRect
    let home: CGRect
    let photo: CGRect
    var drag: Point?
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

    mutating func skipToOff() {
        isOff = true
        (fly, flySpeed, fold, foldSpeed) = (1, 0, 0, 0)
    }

    mutating func step(_ time: Float) {
        if isOff { return settle(time) }

        if let drag, !pulling, simd_length(drag) > Self.dragThreshold {
            let heading = atan2(pull.y, pull.x)
            let turn = (atan2(drag.y, drag.x) - heading).remainder(dividingBy: 2 * .pi)
            let angle = heading + turn * (1 - exp(-time * 20))
            pull = Point(cos(angle), sin(angle))
            let before = travel
            let target = travelTarget(for: drag)
            travel += (target - travel) * (1 - exp(-time * 45))
            speed = max(0, (travel - before) / max(time, 0.001))
        } else if pulling {
            speed += time * 2600
            travel += speed * time
        } else {
            speed += ((Self.rest - travel) * 230 - speed * 19) * time
            travel = max(0, travel + speed * time)
        }

        let span = span(stuck, visibleOnly: true)
        if pulling, travel >= span.high - span.low {
            isOff = true
            fold = (span.low + (travel + .pi * radius) / 2 - self.span(stuck, visibleOnly: false).low) / Float(stuck.width)
        }
    }

    private func travelTarget(for translation: Point) -> Float {
        Self.rest + max(0, simd_dot(translation, pull) - Self.dragThreshold) * Self.give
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
        look.turn = -0.05 * fly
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
    fileprivate weak var view: MTKView?
    private let motion = CMMotionManager()
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private var tilt = SIMD2<Float>(0, 0)
    private var last: CFTimeInterval = 0
    private var notch = 0

    func wake() {
        last = 0
        view?.isPaused = false
    }

    func followMotion() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1 / 60
        motion.startDeviceMotionUpdates()
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        view?.isPaused = true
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
            let reached = Int(max(0, peel.travel - Peel.rest * 1.2) / 34)
            if reached != notch, peel.drag != nil { haptic.impactOccurred(intensity: 0.4) }
            notch = reached
        }
        ink.draw(peel.look(in: view.bounds.size, tilt: tilt), texture, into: pass, showing: drawable)
        if peel.isSettled { stop() }
    }
}

private struct PeelCanvas: UIViewRepresentable {
    let stage: PeelStage

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: StickerInk.shared?.device)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 120
        view.isUserInteractionEnabled = false
        view.delegate = stage
        stage.view = view
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {}
}

struct PeelView: View {
    let shot: CompletedShot
    @EnvironmentObject private var store: ShootStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var stage = PeelStage()
    @State private var photo: UIImage?
    @State private var sticker: Sticker?
    @State private var data: Data?
    @State private var shown = false
    @State private var off = false
    @State private var failed = false

    var body: some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let full = CGSize(width: geometry.size.width, height: geometry.size.height + insets.top + insets.bottom)
            let frame = CGRect(x: 0, y: 0, width: full.width, height: max(245, full.height - 264))
            ZStack(alignment: .top) {
                Color.poserPage
                photoLayer(frame)
                    .opacity(off ? 0 : 1)
                VStack(spacing: 0) {
                    Color.clear.frame(height: frame.height)
                    controls
                        .padding(.horizontal, 20)
                        .frame(maxWidth: 540)
                }
                if sticker != nil {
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

    private func photoLayer(_ frame: CGRect) -> some View {
        ZStack {
            Color.poserTile
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill()
                    .frame(width: frame.width, height: frame.height)
            }
            if let sticker {
                let place = Self.place(sticker, in: frame)
                Image(uiImage: sticker.image).resizable().renderingMode(.template)
                    .foregroundStyle(Color(white: 0.9).shadow(.inner(color: .black.opacity(0.28), radius: 5, y: 2)))
                    .frame(width: place.width, height: place.height)
                    .position(x: place.midX, y: place.midY)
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
                Text("No one to peel here").font(.poser(22, .semibold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
                Text("This photo has no person to cut out.").font(.poser(17)).foregroundStyle(Color.poserSecondary)
                FilledAction("Close", action: close).padding(.top, 18)
            }
            .padding(.top, 26)
            .transition(.opacity)
        } else if off {
            VStack(spacing: 10) {
                if let sticker, let data {
                    ShareImageButton(title: "Send as a sticker", data: data, image: sticker.image)
                    SaveButton(image: sticker.image, title: "Save to Photos", transparentData: data)
                } else {
                    ProgressView().frame(height: 118)
                }
            }
            .padding(.top, 44)
            .transition(reduceMotion ? .opacity : .offset(y: 24).combined(with: .opacity))
        } else {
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

    private static func place(_ sticker: Sticker, in frame: CGRect) -> CGRect {
        let scale = max(frame.width / sticker.source.width, frame.height / sticker.source.height)
        return CGRect(x: frame.midX + (sticker.frame.minX - sticker.source.width / 2) * scale,
                      y: frame.midY + (sticker.frame.minY - sticker.source.height / 2) * scale,
                      width: sticker.frame.width * scale, height: sticker.frame.height * scale)
    }

    private func prepare(_ frame: CGRect, top: CGFloat) async {
        guard photo == nil, let image = store.photo(for: shot) else { return }
        photo = image
        withAnimation(.easeOut(duration: 0.18)) { shown = true }
        let made = await StickerRenderer.cutout(at: store.photoURL(for: shot))
        let ready = await Task.detached(priority: .userInitiated) { () -> (MTLTexture, [Peel.Point])? in
            guard let art = made?.image.cgImage, let texture = StickerInk.shared?.texture(art) else { return nil }
            return (texture, Peel.edge(of: art))
        }.value
        guard !Task.isCancelled else { return }
        guard let made, let ready else {
            withAnimation(.poserFade) { failed = true }
            return
        }
        let area = CGRect(x: 40, y: top + 66, width: frame.width - 80, height: frame.height - top - 86)
        stage.texture = ready.0
        stage.peel = Peel(edge: ready.1, stuck: Self.place(made, in: frame), home: made.image.size.fitted(in: area), photo: frame)
        stage.onOff = finishPeel
        if !reduceMotion { stage.followMotion() }
        withAnimation(.poserFade) { sticker = made }
        data = await Task.detached(priority: .userInitiated) { made.image.pngData() }.value
    }

    private func finishPeel() {
        withAnimation(reduceMotion ? .poserFade : .poserRise) { off = true }
        AccessibilityNotification.Announcement("Sticker peeled").post()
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
