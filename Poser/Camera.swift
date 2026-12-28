import SwiftUI
import AVFoundation
import CoreMotion
import Photos
import Vision
import ImageIO

/// Reads each pose once and remembers it, so an imported photo can be read before its camera opens.
@MainActor
enum PoseReadings {
    private static var tasks: [(id: UUID, task: Task<PhotoAnalysis?, Never>)] = []

    @discardableResult
    static func read(_ pose: PoseChoice) -> Task<PhotoAnalysis?, Never> {
        if let known = tasks.first(where: { $0.id == pose.id }) { return known.task }
        let task = Task {
            let result = try? await AnalysisService.analyze(pose.image, body: ReferenceCatalog.asset(id: pose.id)?.body)
            if result == nil { tasks.removeAll { $0.id == pose.id } }
            return result
        }
        tasks.append((pose.id, task))
        if tasks.count > 24 { tasks.removeFirst() }
        return task
    }
}

final class CameraModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "poser.camera")
    private let videoQueue = DispatchQueue(label: "poser.camera.vision")
    private let motion = CMMotionManager()
    private let targetLock = NSLock()
    private var target: (id: UUID, x: CGFloat)?
    private var analyzer = LiveFrameAnalyzer(minimumInterval: 0.3)
    private var analyzedTargetID: UUID?
    private var coach: LiveCoach?
    private var pose: PoseSkeleton?
    private var expiry: Task<Void, Never>?
    private var lastSwing = Date.distantPast
    private var wantsToRun = false
    private var isConfigured = false
    private var onPhoto: ((UIImage) -> Void)?
    private var photoID: Int64?
    private var frameAspect: CGFloat = 0.75
    private var framesSeen = 0
    var preparation: (id: UUID, task: Task<Void, Never>)?
    /// Belongs to the camera so it can be running before there is a screen to show it on.
    @MainActor private(set) lazy var preview: PreviewView = {
        let view = PreviewView()
        view.layer.videoGravity = .resizeAspectFill
        view.layer.session = session
        return view
    }()

    /// Gets the picture and the pose ready so the camera opens with nothing left to load.
    @MainActor func warm(_ pose: PoseChoice?) async {
        start()
        var posed = pose == nil
        if let pose {
            isReadingPose = true
            preparation = (pose.id, Task {
                configure(await PoseReadings.read(pose).value)
                posed = true
            })
        }
        let limit = Date().addingTimeInterval(0.9)
        while Date() < limit, !(posed && (isLive || isDemo)) {
            try? await Task.sleep(for: .milliseconds(16))
        }
    }
    @Published var isReady = false
    /// Frames are arriving and the exposure has settled.
    @Published var isLive = false
    @Published var isDemo = false
    @Published var isCapturing = false
    @Published var isReadingPose = false
    @Published var isPermissionDenied = false
    @Published var message: String?
    @Published var instruction: CoachInstruction = .checkSetup
    @Published var live: [PoseJoint: CGPoint] = [:]
    @Published var guide: Body3D?
    @Published var aspect: CGFloat = 0.75

    func configure(_ analysis: PhotoAnalysis?) {
        expiry?.cancel()
        isReadingPose = false
        instruction = .checkSetup
        live = [:]
        guide = nil
        coach = nil
        pose = analysis?.poseSkeleton
        targetLock.withLock { target = nil }
        guard let analysis else { return }
        let spec = analysis.shotSpec.withSubjectBox(analysis.subjectBox)
        let coach = LiveCoach(spec: spec, referencePose: pose, liveAspect: aspect, switchAfter: 2)
        guide = coach.guideBody
        guard let pose, PoseMatcher.compare(reference: pose, live: pose) != nil else { return }
        self.coach = coach
        instruction = .findSubject
        targetLock.withLock { target = (UUID(), coach.targetBox?.midX ?? 0.5) }
    }

    private func loseSubject() {
        guard let coach, !live.isEmpty || instruction.kind != .findSubject else { return }
        live = [:]
        instruction = .findSubject
        self.coach = LiveCoach(spec: coach.spec, referencePose: pose, liveAspect: aspect, switchAfter: 2)
    }

    private func receive(_ reading: LiveReading) {
        guard let coach else { return }
        guard reading.subjectBox != nil, reading.pose != nil else {
            loseSubject()
            return
        }
        let gravity = motion.deviceMotion?.gravity
        let roll = gravity.map { atan2($0.x, -$0.y) * 180 / .pi } ?? 0
        let next = coach.update(reading: reading, pitchDegrees: 0, rollDegrees: roll)
        if let ratio = reading.frameAspect, ratio != aspect {
            aspect = ratio
            guide = coach.guideBody
        }
        var joints = reading.joints
        for (joint, point) in reading.joints {
            if let previous = live[joint] {
                joints[joint] = CGPoint(x: previous.x + (point.x - previous.x) * 0.55,
                                        y: previous.y + (point.y - previous.y) * 0.55)
            }
        }
        live = joints
        instruction = next.kind == .hold && coach.poseMatch == nil ? .checkSetup : next
        guard !isDemo else { return }
        expiry?.cancel()
        expiry = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            self?.loseSubject()
        }
    }

    @MainActor func analyzeSample(_ image: UIImage) async {
        guard isDemo, coach != nil, let pixels = image.cgImage else { return }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        let size = image.size
        let targetX = coach?.targetBox?.midX ?? 0.5
        let reading = await Task.detached(priority: .userInitiated) {
            let handler = VNImageRequestHandler(cgImage: pixels, orientation: orientation)
            return LiveFrameAnalyzer.reading(using: handler, frameSize: size,
                                             focalPixels: LensModel.focalLengthPixels(imageSize: size, equivalentMM: LensModel.phoneMainEquivalentMM),
                                             subjectHeightMeters: ShotSpecEstimator.defaultSubjectHeight, targetX: targetX)
        }.value
        guard !Task.isCancelled, isReady else { return }
        receive(reading)
    }

    @MainActor func start() {
        #if targetEnvironment(simulator)
        isDemo = true
        isReady = true
        isPermissionDenied = false
        message = nil
        #else
        let layer = preview.layer
        queue.async { self.wantsToRun = true }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            guard let self else { return }
            guard allowed else {
                DispatchQueue.main.async {
                    self.isReady = false
                    self.isPermissionDenied = true
                    self.message = "Allow camera access in Settings to use live guidance."
                }
                return
            }
            DispatchQueue.main.async {
                self.isPermissionDenied = false
                self.message = nil
            }
            self.queue.async {
                guard self.wantsToRun else { return }
                if !self.isConfigured {
                    self.session.beginConfiguration()
                    self.session.sessionPreset = .photo
                    guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                          let input = try? AVCaptureDeviceInput(device: camera),
                          self.session.canAddInput(input), self.session.canAddOutput(self.output),
                          self.session.canAddOutput(self.videoOutput) else {
                        self.session.commitConfiguration()
                        DispatchQueue.main.async { self.message = "A camera is not available on this device." }
                        return
                    }
                    self.session.addInput(input)
                    self.session.addOutput(self.output)
                    self.videoOutput.alwaysDiscardsLateVideoFrames = true
                    self.videoOutput.setSampleBufferDelegate(self, queue: self.videoQueue)
                    self.session.addOutput(self.videoOutput)
                    if let connection = self.videoOutput.connection(with: .video),
                       connection.isCameraIntrinsicMatrixDeliverySupported {
                        connection.isCameraIntrinsicMatrixDeliveryEnabled = true
                    }
                    self.session.commitConfiguration()
                    if let connection = layer.connection, connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
                    self.isConfigured = true
                }
                if !self.session.isRunning { self.session.startRunning() }
                let running = self.session.isRunning && !self.session.isInterrupted
                DispatchQueue.main.async {
                    self.isReady = running
                    if !running { self.message = "Couldn’t start the camera. Try again." }
                }
            }
        }
        if motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive {
            motion.deviceMotionUpdateInterval = 0.12
            motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
                if let spin = data?.rotationRate, hypot(hypot(spin.x, spin.y), spin.z) > 1.5 {
                    self?.lastSwing = Date()
                }
            }
        }
        #endif
    }

    func stop() {
        expiry?.cancel()
        loseSubject()
        #if targetEnvironment(simulator)
        isReady = false
        #else
        motion.stopDeviceMotionUpdates()
        queue.async {
            self.wantsToRun = false
            if self.session.isRunning { self.session.stopRunning() }
            self.videoQueue.async { self.framesSeen = 0 }
            DispatchQueue.main.async {
                self.isReady = false
                self.isLive = false
            }
        }
        #endif
    }

    func capture(aspect: CGFloat, sample: UIImage?, completion: @escaping (UIImage) -> Void) {
        guard isReady, !isCapturing else { return }
        message = nil
        isCapturing = true
        frameAspect = aspect
        onPhoto = completion
        #if targetEnvironment(simulator)
        finish(sample)
        #else
        let settings = AVCapturePhotoSettings()
        photoID = settings.uniqueID
        queue.async {
            guard self.session.isRunning, let connection = self.output.connection(with: .video), connection.isActive else {
                DispatchQueue.main.async { self.finish(nil) }
                return
            }
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            self.output.capturePhoto(with: settings, delegate: self)
        }
        #endif
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let image = error == nil ? photo.fileDataRepresentation().flatMap(UIImage.init(data:)) : nil
        let id = photo.resolvedSettings.uniqueID
        DispatchQueue.main.async {
            guard self.photoID == id else { return }
            self.finish(image)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?) {
        guard error != nil else { return }
        let id = settings.uniqueID
        DispatchQueue.main.async {
            guard self.photoID == id else { return }
            self.finish(nil)
        }
    }

    private func finish(_ image: UIImage?) {
        let completion = onPhoto
        onPhoto = nil
        photoID = nil
        guard let image else {
            isCapturing = false
            message = "Couldn’t take the photo. Try again."
            return
        }
        let ratio = frameAspect
        queue.async {
            let cropped = Self.crop(image, aspect: ratio)
            DispatchQueue.main.async {
                self.isCapturing = false
                completion?(cropped)
            }
        }
    }

    static func crop(_ image: UIImage, aspect: CGFloat) -> UIImage {
        guard aspect.isFinite, aspect > 0 else { return image }
        let size = image.size
        let width = min(size.width, size.height * aspect)
        let height = width / aspect
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
            image.draw(at: CGPoint(x: (width - size.width) / 2, y: (height - size.height) / 2))
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if framesSeen < 6 {
            framesSeen += 1
            if framesSeen == 6 { DispatchQueue.main.async { self.isLive = true } }
        }
        guard let current = targetLock.withLock({ target }) else { return }
        if analyzedTargetID != current.id {
            analyzer = LiveFrameAnalyzer(minimumInterval: 0.3)
            analyzedTargetID = current.id
        }
        guard let reading = analyzer.analyze(sampleBuffer, targetX: current.x) else { return }
        DispatchQueue.main.async {
            guard self.isReady, self.targetLock.withLock({ self.target?.id }) == current.id,
                  Date().timeIntervalSince(self.lastSwing) >= 0.3 else { return }
            self.receive(reading)
        }
    }
}

struct CameraPreview: UIViewRepresentable {
    let view: PreviewView

    func makeUIView(context: Context) -> PreviewView { view }
    func updateUIView(_ uiView: PreviewView, context: Context) { }
}

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    override var layer: AVCaptureVideoPreviewLayer { super.layer as! AVCaptureVideoPreviewLayer }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let connection = layer.connection, connection.videoRotationAngle != 90,
           connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }
}

struct ShootView: View {
    @EnvironmentObject private var shoots: ShootStore
    @EnvironmentObject private var inspiration: InspirationStore
    @EnvironmentObject private var likes: ReferenceLikeStore
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("poser.autoSave") private var autoSave = false
    @StateObject private var camera: CameraModel

    @State private var pose: PoseChoice?
    @State private var scene: UIImage?
    @State private var matches: [SceneMatch] = []
    @State private var isScanning = false
    @State private var showSwap = false
    @State private var nextPose: PoseOption?
    @State private var showReference = false
    @State private var review: CompletedShot?
    @State private var pile: [CompletedShot] = []
    @State private var pileSticker: UIImage?
    @State private var pileAppearance = 0
    @State private var dropping: UIImage?
    @State private var frames = ScreenFrames()
    @State private var matchesShown = false
    @State private var pending: PendingTake?
    @State private var saveFailed = false
    @State private var confirmDiscard = false
    @State private var photosFailed = false
    @State private var matchedPoseID: UUID?
    @State private var savedBanner = false
    @State private var bannerTask: Task<Void, Never>?
    @State private var scoring = false
    @State private var viewfinderSize: CGSize = .zero

    private let waiting: Bool
    private let onBrowse: () -> Void
    private let onClose: (UUID?) -> Void

    init(pose: PoseChoice?, scanImage: UIImage?, camera: CameraModel? = nil, waiting: Bool = false, onBrowse: @escaping () -> Void, onClose: @escaping (UUID?) -> Void) {
        self.waiting = waiting
        _camera = StateObject(wrappedValue: camera ?? CameraModel())
        _pose = State(initialValue: pose)
        _scene = State(initialValue: scanImage)
        _isScanning = State(initialValue: scanImage != nil)
        self.onBrowse = onBrowse
        self.onClose = onClose
    }

    private struct PendingTake {
        let image: UIImage
        let reference: PoseChoice
        let date: Date
        let matched: Bool
    }

    private struct PoseOption: Identifiable {
        let id: UUID
        let title: String
        let preview: () -> UIImage?
        let fullImage: () -> UIImage?
    }

    private var showsScene: Bool { pose == nil && scene != nil }
    private var showsViewfinder: Bool { !showsScene && review == nil }
    private var matched: Bool { camera.instruction.kind == .hold }
    private var sample: UIImage? { UIImage(named: "InspirationPortrait") }
    private var latestTake: CompletedShot? {
        pile.first { take in shoots.shots.contains { $0.id == take.id } }
    }

    var body: some View {
        GeometryReader { screen in
            Group {
                if showsScene, let scene {
                    results(scene, top: screen.safeAreaInsets.top)
                } else if camera.isPermissionDenied {
                    accessOff(top: screen.safeAreaInsets.top)
                } else {
                    viewfinder(top: screen.safeAreaInsets.top)
                }
            }
            .ignoresSafeArea()
        }
        .background(Color.poserPage.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
        .task(id: pose?.id) {
            nextPose = swapOptions.dropFirst().first
            let ready = camera.preparation
            camera.preparation = nil
            if let ready, ready.id == pose?.id {
                await ready.task.value
                guard !Task.isCancelled else { return }
            } else {
                camera.configure(nil)
                guard let pose else { return }
                camera.isReadingPose = true
                let result = await PoseReadings.read(pose).value
                guard !Task.isCancelled else { return }
                camera.configure(result)
            }
            if let sample { await camera.analyzeSample(sample) }
        }
        .task(id: scene) {
            guard let scene else { return }
            await scan(scene)
        }
        .task(id: latestTake?.id) {
            pileSticker = nil
            guard let latestTake, let photo = shoots.photoThumbnail(for: latestTake) else { return }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            let sticker = await StickerRenderer.sticker(from: photo)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? .poserFade : .poserSlap) { pileSticker = sticker }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { pileSticker = nil }
        }
        .onAppear { updateCamera() }
        .onDisappear { camera.stop() }
        #if !targetEnvironment(simulator)
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.runtimeErrorNotification, object: camera.session).receive(on: RunLoop.main)) { _ in
            guard showsViewfinder, scenePhase == .active else { return }
            camera.isReady = false
            camera.message = "Couldn’t start the camera. Try again."
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.wasInterruptedNotification, object: camera.session).receive(on: RunLoop.main)) { _ in
            guard showsViewfinder, scenePhase == .active else { return }
            camera.isReady = false
            camera.message = "The camera was interrupted."
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.interruptionEndedNotification, object: camera.session).receive(on: RunLoop.main)) { _ in
            updateCamera()
        }
        #endif
        .onChange(of: showsViewfinder) { _, _ in updateCamera() }
        .onChange(of: scenePhase) { _, _ in updateCamera() }
        .onChange(of: camera.instruction.kind) { _, kind in
            if kind != .hold { matchedPoseID = nil }
            if kind == .findSubject { savedBanner = false }
        }
        .onChange(of: instruction) { _, text in
            if pose != nil, !waiting, showsViewfinder, UIAccessibility.isVoiceOverRunning {
                AccessibilityNotification.Announcement(text).post()
            }
        }
        .sheet(isPresented: $showSwap) { swapSheet }
        .fullScreenCover(isPresented: $showReference) {
            if let pose { referencePreview(pose.image) }
        }
        .fullScreenCover(item: $review) { take in
            ShotReviewView(shotID: take.id, fromCamera: true, onShoot: { choice in
                select(choice)
                review = nil
            }, onClose: { review = nil })
            .preferredColorScheme(.dark)
        }
        .alert("Couldn’t save to Photos", isPresented: $photosFailed) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Your shot is still in Poser.")
        }
        .alert("Discard this unsaved take?", isPresented: $confirmDiscard) {
            Button("Keep take", role: .cancel) { }
            Button("Discard", role: .destructive) {
                pending = nil
                saveFailed = false
                close()
            }
        } message: {
            Text("You can keep it here and try saving again.")
        }
        .sensoryFeedback(.impact(weight: .light), trigger: pileAppearance)
        .sensoryFeedback(.impact(weight: .light), trigger: matched) { _, now in now && !waiting }
        .overlay {
            if let dropping, let from = frames["finder"], let to = frames["pile"] {
                ShotDrop(photo: dropping, from: from,
                         to: CGRect(x: to.midX - 30, y: to.midY - 39, width: 60, height: 78)) { self.dropping = nil }
                    .id(pileAppearance)
            }
        }
    }

    private func viewfinder(top: CGFloat) -> some View {
        VStack(spacing: 0) {
            GeometryReader { frame in
                ZStack(alignment: .bottom) {
                    ZStack {
                        if saveFailed, let pending {
                            fill(pending.image, size: frame.size)
                        } else if camera.isDemo, let sample {
                            fill(sample, size: frame.size)
                        } else {
                            CameraPreview(view: camera.preview)
                                .opacity(camera.isLive ? 1 : 0)
                                .animation(.easeOut(duration: 0.15), value: camera.isLive)
                        }
                        if pose != nil, !saveFailed, let guide = camera.guide {
                            PoseFigure(target: guide, live: camera.live, aspect: camera.aspect,
                                       correction: camera.instruction.correction, framing: camera.instruction.kind)
                                .opacity(matched ? 0 : 1)
                                .animation(.easeOut(duration: 0.16), value: matched)
                        }
                    }
                    if camera.isDemo && !saveFailed {
                        Text("Sample preview")
                            .font(.poser(13, .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.black.opacity(reduceTransparency ? 1 : 0.65), in: .capsule)
                            .padding(.bottom, 10)
                    }
                }
                .frame(width: frame.size.width, height: frame.size.height)
                .background(.black)
                .clipShape(.rect(bottomLeadingRadius: 32, bottomTrailingRadius: 32))
                .overlay(alignment: .top) { frameControls(top: top) }
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { viewfinderSize = $0 }
                .tracked("finder", in: frames)
            }
            footer
        }
    }

    private var footer: some View {
        let controls = pose != nil && !saveFailed && (camera.message == nil || camera.isReady || camera.isPermissionDenied)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                if showsReading { ProgressView().tint(.white).accessibilityHidden(true) }
                Text(instruction)
                    .font(.poser(22, .semibold)).tracking(-0.4)
                    .multilineTextAlignment(.center)
            }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 27)
                .padding(.horizontal, 20)
                .accessibilityIdentifier("shootInstruction")
            Spacer(minLength: 6)
            if saveFailed {
                mainButton("Retry save") { savePending() }.padding(.horizontal, 20)
            } else if camera.message != nil, !camera.isReady, !camera.isPermissionDenied {
                mainButton("Try again") { camera.start() }.padding(.horizontal, 20)
            } else if pose != nil {
                HStack(spacing: 0) {
                    takesButton.tracked("pile", in: frames).frame(maxWidth: .infinity)
                    shutter.frame(width: 104, height: 104)
                    swapButton.frame(maxWidth: .infinity)
                }
            } else {
                mainButton("Scan this place", disabled: !camera.isReady || camera.isCapturing) { takePhoto() }
                    .padding(.horizontal, 20)
            }
        }
        .padding(.top, controls ? 16 : 18)
        .padding(.bottom, controls ? 18 : 38)
        .frame(minHeight: controls ? 204 : 176)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Library poses are worked out ahead of time, so only imported photos are worth mentioning.
    private var showsReading: Bool {
        guard camera.isReadingPose, let pose, !saveFailed, camera.message == nil, !savedBanner else { return false }
        return ReferenceCatalog.asset(id: pose.id) == nil
    }

    private var instruction: String {
        if saveFailed { return "Couldn’t save this take" }
        if let message = camera.message { return message }
        if pose == nil { return "Point at where you want to shoot" }
        if matched, matchedPoseID == pose?.id { return "Saved. Take a few more" }
        if savedBanner { return "Saved in Shots" }
        if showsReading { return "Getting your pose ready" }
        return camera.instruction.shootText
    }

    private func frameControls(top: CGFloat) -> some View {
        HStack(alignment: .top) {
            roundButton("close", label: showsScene ? "Close scan" : "Close camera", action: close)
                .disabled(camera.isCapturing)
            if let pose, let asset = ReferenceCatalog.asset(id: pose.id) {
                let saved = likes.isLiked(asset.assetName)
                roundButton(saved ? "bookmark-on" : "bookmark", label: saved ? "Remove from Saved" : "Save pose") { likes.toggle(asset.assetName) }
                    .sensoryFeedback(.selection, trigger: saved)
                    .padding(.leading, 4)
            }
            Spacer()
            if let pose {
                Button { showReference = true } label: {
                    StickerView(image: pose.image, asset: ReferenceCatalog.asset(id: pose.id)).id(pose.id)
                        .frame(width: 84, height: 126)
                        .rotationEffect(.degrees(4))
                        .contentShape(.rect)
                }
                .buttonStyle(.poser)
                .accessibilityLabel("See reference photo")
                .opacity(waiting ? 0 : 1)
            } else if showsScene, !isScanning {
                roundButton("again", label: "Scan again", action: scanAgain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, top + 9)
    }

    private var shutter: some View {
        Button(action: takePhoto) {
            ZStack {
                Circle().fill(.white).padding(11)
                    .scaleEffect(camera.isCapturing && !reduceMotion ? 0.84 : 1)
                    .animation(.poserPress, value: camera.isCapturing)
                Circle().strokeBorder(matched ? Color.poserBlue : .white, lineWidth: matched ? 6 : 5)
                if matched {
                    Circle().stroke(.white, lineWidth: 2.5).padding(-1.25)
                        .transition(reduceMotion ? .opacity : .scale(scale: 1.25).combined(with: .opacity))
                }
            }
            .animation(.poserSlap, value: matched)
            .frame(width: 88, height: 88)
            .opacity(camera.isCapturing ? 0.68 : 1)
        }
        .buttonStyle(.poser(depth: 0.93))
        .disabled(!camera.isReady || camera.isCapturing)
        .accessibilityLabel("Take photo")
        .accessibilityIdentifier("takePhoto")
    }

    @ViewBuilder private var takesButton: some View {
        if let latestTake, let thumbnail = shoots.photoThumbnail(for: latestTake) {
            Button { review = latestTake } label: {
                ZStack {
                    let recent = Array(pile.filter { take in shoots.shots.contains { $0.id == take.id } }.prefix(3))
                    if let pileSticker {
                        Image(uiImage: pileSticker).resizable().scaledToFit()
                            .stickerShadow()
                            .frame(width: 110, height: 132)
                            .rotationEffect(.degrees(-7))
                            .offset(x: -8, y: -58)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
                    } else {
                        ForEach(Array(recent.enumerated().reversed()), id: \.element.id) { index, take in
                            Image(uiImage: shoots.photoThumbnail(for: take) ?? thumbnail).resizable().scaledToFill()
                                .frame(width: 60, height: 78)
                                .clipShape(.rect(cornerRadius: 7))
                                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.white, lineWidth: 4) }
                                .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                                .rotationEffect(.degrees([-1, 6, -8][index]))
                                .opacity(index == 0 && dropping != nil ? 0 : 1)
                        }
                    }
                }
                .frame(width: 76, height: 78)
                .id(latestTake.id)
                .transition(.opacity)
                .contentShape(.rect)
            }
            .buttonStyle(.poser)
            .disabled(camera.isCapturing)
            .accessibilityLabel("Review takes")
        } else {
            Color.clear.frame(width: 76, height: 76).accessibilityHidden(true)
        }
    }

    private var swapButton: some View {
        Button { showSwap = true } label: {
            VStack(spacing: 4) {
                Group {
                    if let nextPose, let image = nextPose.preview() {
                        StickerView(image: image, asset: ReferenceCatalog.asset(id: nextPose.id)).id(nextPose.id)
                    }
                }
                .frame(width: 80, height: 66)
                Text("Swap pose").font(.poser(13, .medium)).multilineTextAlignment(.center)
            }
            .frame(minWidth: 46, minHeight: 76)
            .contentShape(.rect)
        }
        .buttonStyle(.poser)
        .disabled(camera.isCapturing)
        .accessibilityLabel("Swap pose")
    }

    private var swapSheet: some View {
        VStack(spacing: 14) {
            Text("Swap pose")
                .font(.poser(20, .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 34)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 28) {
                    ForEach(swapOptions) { option in
                        poseButton(option, width: nil, height: 206, showsTitle: false)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 22)
                .padding(.bottom, 20)
            }
        }
        .presentationDragIndicator(.visible)
        .presentationDetents([.height(556), .large])
        .presentationCornerRadius(36)
        .presentationBackground(Color.poserTile)
        .environment(\.colorScheme, .dark)
    }

    private func referencePreview(_ image: UIImage) -> some View {
        Image(uiImage: image).resizable().scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel("Reference photo")
            .background(.black)
            .overlay(alignment: .topLeading) {
                roundButton("close", label: "Close reference photo") { showReference = false }
                    .padding(16)
            }
            .preferredColorScheme(.dark)
    }

    private func results(_ image: UIImage, top: CGFloat) -> some View {
        VStack(spacing: 0) {
            GeometryReader { frame in
                fill(image, size: frame.size)
                    .clipShape(.rect(bottomLeadingRadius: 32, bottomTrailingRadius: 32))
                    .overlay(alignment: .top) { frameControls(top: top) }
                    .overlay(alignment: .bottom) {
                        if isScanning { lookingAround.padding(.bottom, 126) }
                    }
            }
            if isScanning {
                message("Looking around", "Finding poses that fit this place.").frame(minHeight: 144, alignment: .top)
            } else if matches.isEmpty {
                PigeonView(.peck, height: 128)
                    .padding(.top, -74).accessibilityHidden(true)
                message("Nothing fits this place yet", "Try another angle, or\npick any pose you like.")
                    .frame(minHeight: 162, alignment: .top)
                buttons("Scan again", action: scanAgain)
            } else {
                Color.clear.frame(height: 324)
            }
        }
        .overlay(alignment: .bottom) {
            if !isScanning, !matches.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .bottom, spacing: 8) {
                        ForEach(Array(matches.compactMap { option(for: $0.id) }.enumerated()), id: \.element.id) { index, option in
                            poseButton(option, width: 114, height: 344, showsTitle: true)
                                .offset(y: matchesShown || reduceMotion ? 0 : 380)
                                .animation(.poserFly.delay(Double(min(index, 4)) * 0.06), value: matchesShown)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 42)
                .onAppear { matchesShown = true }
                .onDisappear { matchesShown = false }
            }
        }
    }

    private var lookingAround: some View {
        PigeonView(.look, height: 146)
    }

    private func scanAgain() {
        scene = nil
        matches = []
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.poser(22, .semibold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
            Text(detail).font(.poser(17)).foregroundStyle(Color.poserSecondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 326)
        .padding(.top, 26)
    }

    private func buttons(_ title: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            mainButton(title, action: action)
            Button(action: onBrowse) {
                Text("Browse poses").font(.poser(17, .semibold))
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.poser)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 24)
    }

    private func accessOff(top: CGFloat) -> some View {
        VStack(spacing: 0) {
            Color.black
                .clipShape(.rect(bottomLeadingRadius: 32, bottomTrailingRadius: 32))
                .overlay(alignment: .top) { frameControls(top: top) }
            SleepyPigeon(height: 150)
                .padding(.top, -124).accessibilityHidden(true)
            message("Camera access is off", "Turn it on in Settings to take shots here.")
                .padding(.top, 8)
                .frame(minHeight: 126, alignment: .top)
            buttons("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        }
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(name: symbol)
                .frame(width: 46, height: 46)
                .background(.black.opacity(reduceTransparency ? 1 : 0.50), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.poser)
        .accessibilityLabel(label)
    }

    private func mainButton(_ title: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.poser(17, .semibold))
                .multilineTextAlignment(.center)
                .padding(.vertical, 8).padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Color.poserBlue, in: .capsule)
        }
        .buttonStyle(.poser)
        .opacity(disabled ? 0.52 : 1)
        .disabled(disabled)
    }

    private func fill(_ image: UIImage, size: CGSize) -> some View {
        Image(uiImage: image).resizable().scaledToFill()
            .frame(width: size.width, height: size.height).clipped()
            .accessibilityHidden(true)
    }

    private func option(for id: UUID) -> PoseOption? {
        if let asset = ReferenceCatalog.asset(id: id) {
            return PoseOption(id: id, title: asset.pose?.capitalized ?? "Reference pose",
                              preview: { asset.preview }, fullImage: { asset.image ?? asset.preview })
        }
        guard let item = inspiration.items.first(where: { $0.id == id }) else { return nil }
        return PoseOption(id: id, title: item.title, preview: { inspiration.image(for: item) },
                          fullImage: { inspiration.poseImage(for: item) })
    }

    private var swapOptions: [PoseOption] {
        guard let pose else { return [] }
        let current = PoseOption(id: pose.id, title: option(for: pose.id)?.title ?? "Current pose",
                                 preview: { pose.image }, fullImage: { pose.image })
        let catalog = ReferenceCatalog.feedItems
        let place = ReferenceCatalog.asset(id: pose.id)?.setting
        let matching = place.map { value in catalog.filter { $0.setting == value } } ?? []
        let saved = catalog.filter { likes.isLiked($0.assetName) }
        let ids = matches.map(\.id) + matching.map(\.id) + inspiration.items.map(\.id) + saved.map(\.id) + catalog.map(\.id)
        var visited: Set<UUID> = [pose.id]
        return [current] + ids.compactMap { visited.insert($0).inserted ? option(for: $0) : nil }
    }

    private func poseButton(_ option: PoseOption, width: CGFloat?, height: CGFloat, showsTitle: Bool) -> some View {
        Button {
            guard let image = option.fullImage() else { return }
            select(PoseChoice(id: option.id, image: image))
        } label: {
            VStack(spacing: 12) {
                Group {
                    if let preview = option.preview() {
                        StickerView(image: preview, asset: ReferenceCatalog.asset(id: option.id))
                    }
                    else { Image(systemName: "photo").foregroundStyle(Color.poserSecondary) }
                }
                .frame(maxWidth: .infinity).frame(height: height, alignment: showsTitle ? .bottom : .center)
                .padding(.horizontal, showsTitle ? -12 : 0)
                if showsTitle {
                    Text(option.title).font(.poser(15, .medium)).multilineTextAlignment(.center)
                }
            }
            .frame(width: width)
            .contentShape(.rect)
            .overlay(alignment: .topTrailing) {
                if pose?.id == option.id {
                    Icon(name: "check", size: 16)
                        .frame(width: 26, height: 26)
                        .background(Color.poserBlue, in: .circle)
                        .background(Circle().fill(.white).padding(-2))
                }
            }
        }
        .buttonStyle(.poser)
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(pose?.id == option.id ? .isSelected : [])
    }

    private func updateCamera() {
        if scenePhase == .active, showsViewfinder { camera.start() }
        else { camera.stop() }
    }

    private func select(_ choice: PoseChoice) {
        showSwap = false
        guard pose?.id != choice.id else { return }
        camera.configure(nil)
        matchedPoseID = nil
        savedBanner = false
        pose = choice
    }

    private func close() {
        guard !camera.isCapturing else { return }
        if pending != nil { confirmDiscard = true }
        else if pose != nil, scene != nil {
            pose = nil
            matchedPoseID = nil
        } else {
            onClose(latestTake?.id)
        }
    }

    private func takePhoto() {
        guard viewfinderSize.width > 0, viewfinderSize.height > 0 else { return }
        let selected = pose
        let date = Date()
        let wasMatched = matched
        camera.capture(aspect: viewfinderSize.width / viewfinderSize.height, sample: sample) { image in
            if let selected {
                pending = PendingTake(image: image, reference: selected, date: date, matched: wasMatched)
                savePending()
            } else {
                isScanning = true
                scene = image
            }
        }
    }

    private func savePending() {
        guard let take = pending else { return }
        do {
            let shot = try shoots.add(photo: take.image, reference: take.reference.image,
                                      referenceID: take.reference.id, createdAt: take.date)
            pending = nil
            saveFailed = false
            if reduceMotion {
                withAnimation(.easeOut(duration: 0.15)) { pile.insert(shot, at: 0) }
            } else {
                dropping = shoots.photoThumbnail(for: shot)
                pile.insert(shot, at: 0)
            }
            pileAppearance += 1
            matchedPoseID = take.matched ? take.reference.id : nil
            savedBanner = true
            bannerTask?.cancel()
            bannerTask = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(1.15)) } catch { return }
                savedBanner = false
            }
            if !scoring {
                scoring = true
                Task {
                    var latestID: UUID?
                    repeat {
                        latestID = pile.first?.id
                        await shoots.scoreMissingMatches()
                    } while latestID != pile.first?.id
                    scoring = false
                }
            }
            if autoSave {
                PhotoLibrarySaver.save(take.image) { success in photosFailed = !success }
            }
        } catch {
            saveFailed = true
        }
    }

    private func scan(_ image: UIImage) async {
        isScanning = true
        var candidates: [SceneCandidate] = []
        for (index, item) in inspiration.items.enumerated() {
            guard !Task.isCancelled else { return }
            autoreleasepool {
                if let photo = inspiration.image(for: item) {
                    candidates.append(SceneCandidate(id: item.id, image: photo.resized(maxDimension: 320)))
                }
            }
            if index % 16 == 15 { await Task.yield() }
        }
        let result = await ReferenceSearch.sceneMatches(for: image, inspiration: candidates)
        guard !Task.isCancelled else { return }
        matches = result.filter { $0.score >= 0.22 }
        isScanning = false
    }
}

enum PhotoLibrarySaver {
    static func save(_ image: UIImage, completion: @escaping (Bool) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }) { success, _ in
                DispatchQueue.main.async { completion(success) }
            }
        }
    }
}
