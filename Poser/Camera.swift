import SwiftUI
import AVFoundation
import AVKit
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
            let asset = ReferenceCatalog.asset(id: pose.id)
            var result = if let pair = pose.pair { await read(pair, alone: asset?.pairAlone, in: pose.image) }
                else { try? await AnalysisService.analyze(asset?.alone ?? pose.image, body: asset?.body) }
            result?.shotSpec.tilt = asset?.tilt
            result?.partner?.tilt = asset?.tilt
            if result == nil { tasks.removeAll { $0.id == pose.id } }
            return result
        }
        tasks.append((pose.id, task))
        if tasks.count > 24 { tasks.removeFirst() }
        return task
    }

    /// Each of them with the other one blanked out, so what Vision finds can't be about the wrong person.
    private static func read(_ pair: [Body3D], alone known: [UIImage]?, in photo: UIImage) async -> PhotoAnalysis? {
        let alone = if let known { known } else { await ImportInspection.keep([[0], [1]], of: pair, in: photo).map(\.photo) }
        guard alone.count == 2, var left = try? await AnalysisService.analyze(alone[0], body: pair[0]),
              let right = try? await AnalysisService.analyze(alone[1], body: pair[1]) else { return nil }
        var partner = right.shotSpec.withSubjectBox(right.subjectBox)
        // A hand on the other's shoulder is blanked out with them, so look for hands in the whole photo.
        let hands = await Task.detached(priority: .userInitiated) {
            photo.uprightCIImage.map { HandReader.hands(of: pair, aspect: $0.extent.width / $0.extent.height, closely: true, using: VNImageRequestHandler(ciImage: $0)) }
        }.value ?? [[:], [:]]
        left.shotSpec.hands = (left.shotSpec.hands ?? [:]).merging(hands[0]) { $1 }
        partner.hands = (partner.hands ?? [:]).merging(hands[1]) { $1 }
        let placed = await Task.detached(priority: .userInitiated) { Body3D.sideBySide(pair, alone: alone, hands: hands) }.value
        left.shotSpec.body = placed[0].withoutHiddenArm(seen: left.shotSpec.seenJoints, hands: left.shotSpec.hands,
                                                             outline: left.shotSpec.silhouette, aspect: left.shotSpec.imageAspect)
        partner.body = placed[1].withoutHiddenArm(seen: partner.seenJoints, hands: partner.hands,
                                                 outline: partner.silhouette, aspect: partner.imageAspect)
        left.partner = partner
        return left
    }

    private static var takes: [UUID: Task<PhotoAnalysis?, Never>] = [:]

    /// A finished photo, read like the pose it copies. Scoring and comparing both need it.
    static func take(_ shot: CompletedShot, photo: @autoclosure () -> UIImage?) -> Task<PhotoAnalysis?, Never> {
        if let known = takes[shot.id] { return known }
        guard let photo = photo() else { return Task { nil } }
        let task = Task<PhotoAnalysis?, Never> {
            let result: PhotoAnalysis?
            if shot.isDuo {
                let found = try? await ImportInspection.inspect(photo, includeStickers: false)
                let pair = found.flatMap { $0.pair(of: Set($0.people.sorted { $0.size > $1.size }.prefix(2).map(\.id))) }
                result = if let pair { await read(pair, alone: nil, in: photo) } else { nil }
            } else {
                result = try? await AnalysisService.analyze(photo)
            }
            if result == nil { takes[shot.id] = nil }
            return result
        }
        takes[shot.id] = task
        return task
    }

    private static var details: [(id: UUID, task: Task<PhotoDetails?, Never>)] = []

    static func details(of pose: PoseChoice) -> Task<PhotoDetails?, Never> {
        if let known = details.first(where: { $0.id == pose.id }) { return known.task }
        let task = Task<PhotoDetails?, Never> {
            if let name = ReferenceCatalog.asset(id: pose.id)?.assetName, let known = PhotoDetails.bundled[name] { return known }
            let body = await read(pose).value?.shotSpec.body
            let result = await PhotoDetails.read(ReferenceCatalog.asset(id: pose.id)?.alone ?? pose.image, body: body)
            if result == nil { details.removeAll { $0.id == pose.id } }
            return result
        }
        details.append((pose.id, task))
        if details.count > 24 { details.removeFirst() }
        return task
    }
}

final class CameraModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, AVCapturePhotoOutputReadinessCoordinatorDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "poser.camera")
    private let videoQueue = DispatchQueue(label: "poser.camera.vision")
    private let photoQueue = DispatchQueue(label: "poser.camera.photos", qos: .userInitiated)
    private lazy var readiness = AVCapturePhotoOutputReadinessCoordinator(photoOutput: output)
    private var device: AVCaptureDevice?
    private let motion = CMMotionManager()
    private let targetLock = NSLock()
    private var target: (id: UUID, boxes: [CGRect])?
    /// Where someone touched the picture, for the next frame. Guarded by `targetLock`.
    private var tapped: CGPoint?
    private var analyzer = LiveFrameAnalyzer()
    private let closeLooker = CloseLooker()
    private var analyzedTargetID: UUID?
    private var coach: LiveCoach?
    private var round = ShootRound()
    /// The people in the photo.
    private var specs: [ShotSpec] = []
    /// Real shoots to replay on a Mac. Only debug builds on a phone keep them.
    #if DEBUG && !targetEnvironment(simulator)
    private let recorder: ShootRecorder? = ShootRecorder()
    private let loadMeter = LoadMeter()
    #else
    private let recorder: ShootRecorder? = nil
    #endif
    private var pose: PoseSkeleton?
    private var expiry: Task<Void, Never>?
    private var lastSwing = Date.distantPast
    private var lastFollow = Date.distantPast
    private var isBrightened = false
    private var referenceDetails: PhotoDetails?
    /// Nobody can copy a mirror selfie without a mirror, so the photo already says who holds the phone.
    var isMirror: Bool { referenceDetails?.isMirror == true }
    private var detailTips = DetailTips()
    private var detailCheck: Task<Void, Never>?
    private var lastHandLook = Date.distantPast
    private var subject: CGRect?
    private var subjectBody: Body3D?
    /// Set to have the next frame checked for details. Guarded by `targetLock`.
    private var wantsFrame = false
    /// Set to get the next frame as a stand-in until the photo is ready. Guarded by `targetLock`.
    private var wantsPrint: (part: CGRect, show: (UIImage) -> Void)?
    private let frameContext = CIContext()
    private var wantsToRun = false
    private var isConfigured = false
    private var developing: [Int64: (part: CGRect, pressed: CMTime, completion: (UIImage) -> Void)] = [:] {
        didSet { photosDeveloping = developing.count }
    }
    /// Where focus follows the person, and nil while someone has tapped to choose it.
    private var followed: CGPoint? = CameraModel.center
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
                readDetails(of: pose)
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
    /// How the big model is doing, in builds that test it.
    @Published private(set) var testNote: String?
    @Published var isCapturing = false
    @Published private(set) var photosDeveloping = 0
    @Published private(set) var zoom: CGFloat = 1
    /// How the picture is enlarged and slid so the person lands on the figure. See `AutoFrame`.
    @Published private(set) var frame = AutoFrame()
    private var isZoomChosen = false
    /// Below 1 only on phones with an ultra wide lens.
    #if targetEnvironment(simulator)
    @Published private(set) var minZoom: CGFloat = 0.5
    #else
    @Published private(set) var minZoom: CGFloat = 1
    #endif
    @Published var isReadingPose = false
    @Published var isPermissionDenied = false
    @Published var message: String?
    @Published var instruction: CoachInstruction = .checkSetup
    /// Where their joints are, while a tip's arrow needs them.
    @Published var live: [PoseJoint: CGPoint] = [:]
    /// One figure for each person to copy, from left to right.
    @Published var guides: [Body3D] = []
    /// Which of two people already match, from left to right. Empty for one person.
    @Published private(set) var matchedSides: [Bool] = []
    @Published var aspect: CGFloat = 0.75
    @Published var finderSize = CGSize.zero {
        didSet {
            guard let coach, finderSize != oldValue else { return }
            coach.visibleRegion = visibleRegion
            guides = coach.guideBodies.compactMap { $0 }
        }
    }
    private var visibleRegion: CGRect { FrameMapping.visibleRegion(frameAspect: aspect, viewSize: finderSize) }

    /// Full-size photos wait in memory, so a long burst pauses until some are saved.
    var canShoot: Bool { isReady && !isCapturing && photosDeveloping < 4 }

    func configure(_ analysis: PhotoAnalysis?) {
        expiry?.cancel()
        isReadingPose = false
        instruction = .checkSetup
        live = [:]
        guides = []
        matchedSides = []
        coach = nil
        specs = []
        frame = AutoFrame()
        isZoomChosen = false
        pose = analysis?.poseSkeleton
        referenceDetails = nil
        forgetDetails()
        targetLock.withLock {
            target = nil
            tapped = nil
        }
        guard let analysis else { return }
        let spec = analysis.shotSpec.withSubjectBox(analysis.subjectBox)
        specs = [spec] + (analysis.partner.map { [$0] } ?? [])
        guard specs.count == 1 || specs.allSatisfy({ $0.body != nil }) else { return }
        let coach = newCoach()
        guides = coach.guideBodies.compactMap { $0 }
        guard coach.canJudgePose else { return }
        self.coach = coach
        instruction = round.line(for: specs.count > 1 ? .lineUp : .start(for: spec))
        matchedSides = specs.count > 1 ? [false, false] : []
        targetLock.withLock { target = (UUID(), coach.targetBoxes) }
    }

    /// Read ahead of time, so only the live frame is left to check once the pose matches.
    @MainActor func readDetails(of pose: PoseChoice) {
        // shortcut: what they hold and where they look is only checked for one person, until the coach takes details for each.
        guard !pose.isDuo, let id = targetLock.withLock({ target?.id }) else { return }
        Task { @MainActor in
            // Opening the camera is busy enough already, unless there is nothing to work out.
            if ReferenceCatalog.asset(id: pose.id).flatMap({ PhotoDetails.bundled[$0.assetName] }) == nil { try? await Task.sleep(for: .seconds(1.5)) }
            guard targetLock.withLock({ target?.id }) == id else { return }
            let details = await PoseReadings.details(of: pose).value
            if targetLock.withLock({ target?.id }) == id {
                referenceDetails = details
                coach?.details = details
                if details?.touches?.contains(where: \.isHeld) == true { PhotoDetails.prepare() }
            }
        }
    }

    private func forgetDetails() {
        detailTips = DetailTips()
        detailCheck?.cancel()
        detailCheck = nil
        targetLock.withLock { wantsFrame = false }
    }

    private func checkDetails(in frame: CGImage) {
        guard detailCheck == nil, let referenceDetails else { return }
        let subject = subject, body = subjectBody
        if let hand = coach?.handToCheck, let body {
            detailCheck = Task { @MainActor [weak self] in
                let start = Date(), isEmpty = await PhotoDetails.handIsEmpty(isLeft: hand == .leftWrist, in: UIImage(cgImage: frame), body: body)
                guard let self else { return }
                self.recorder?.write(.look(tip: isEmpty.map { "\(hand.rawValue) \($0 ? "is empty" : "holds something")" }, saw: nil, seconds: Date().timeIntervalSince(start)))
                guard !Task.isCancelled else { return }
                self.detailCheck = nil
                self.lastHandLook = Date()
                if let isEmpty { self.coach?.handIsEmpty = isEmpty }
            }
            return
        }
        // The closer look already answered for what they hold.
        var wanted = referenceDetails
        if coach?.handIsEmpty != nil { (wanted.prop, wanted.hands) = (nil, nil) }
        detailCheck = Task { @MainActor [weak self] in
            let image = UIImage(cgImage: frame), start = Date()
            let seen = await PhotoDetails.read(image, subject: subject)
            let tip = seen.flatMap { PhotoDetails.tip(reference: wanted, shot: $0) }
            guard let self else { return }
            self.recorder?.write(.look(tip: tip, saw: seen, seconds: Date().timeIntervalSince(start)))
            guard !Task.isCancelled else { return }
            self.detailCheck = nil
            if self.detailTips.found(tip) {
                self.targetLock.withLock { self.wantsFrame = true }
            }
        }
    }

    private func newCoach() -> LiveCoach {
        let coach = LiveCoach(people: specs, referencePose: pose, liveAspect: aspect)
        coach.visibleRegion = visibleRegion
        coach.details = referenceDetails
        coach.framesItself = true
        coach.looksAtHands = specs.count == 1 && PhotoDetails.hasModel
        coach.canEnlarge = !isZoomChosen
        coach.frame = frame
        // shortcut: a recording has room for one person, so duo shoots can't be replayed yet.
        if specs.count == 1 { recorder?.write(.coach(spec: specs[0], pose: pose, aspect: aspect)) }
        return coach
    }

    /// `fix` is what compare said to change.
    func startRound(fix: CoachInstruction? = nil) {
        round = ShootRound(fix: fix)
        guard let coach else { return }
        coach.retry()
        instruction = round.line(for: .lostSubject)
    }

    private func loseSubject() {
        guard coach != nil, !live.isEmpty || instruction.kind != .findSubject else { return }
        live = [:]
        if followed != nil { follow(Self.center) }
        instruction = round.line(for: .lostSubject)
        frame = AutoFrame()
        forgetDetails()
        closeLooker.resetSubject()
        matchedSides = matchedSides.map { _ in false }
        self.coach = newCoach()
    }

    private func receive(_ readings: [LiveReading]) {
        guard let coach else { return }
        // One missed frame isn't an empty scene. The expiry below notices when they are really gone.
        let seen = readings.filter { $0.subjectBox != nil && ($0.body != nil || $0.pose != nil) }
        guard !seen.isEmpty else { return }
        var readings = readings
        // Someone who set the brightness by hand knows how the light looks.
        if followed == nil { for index in readings.indices { readings[index].light = nil } }
        coach.zoom = zoom
        coach.canZoomOut = zoom > minZoom + 0.05
        coach.canZoomIn = zoom < 3
        coach.canBrighten = !isBrightened
        let gravity = motion.deviceMotion?.gravity
        let roll = gravity.map { atan2($0.x, -$0.y) * 180 / .pi } ?? 0
        let pitch = gravity.map { asin(max(-1, min(1, $0.z))) * 180 / .pi }
        let now = Date()
        let next = coach.update(readings: readings, pitchDegrees: pitch, rollDegrees: roll, now: now)
        for (person, look) in coach.matchedLooks.enumerated() { if let look { closeLooker.lookAgain(after: look, person: person) } }
        let region = coach.visibleRegion
        if frame != coach.frame { frame = coach.frame }
        if let ratio = seen[0].frameAspect, ratio != aspect {
            aspect = ratio
            coach.visibleRegion = visibleRegion
            guides = coach.guideBodies.compactMap { $0 }
        }
        let isDuo = specs.count > 1, sides = isDuo ? coach.sides.map(\.isMatched) : []
        if sides != matchedSides { matchedSides = sides }
        var shown = round.line(for: !isDuo && next.kind == .hold && coach.poseMatch == nil ? .checkSetup : next, isOff: coach.isOff, now: now)
        // The small model mixes up the limbs of two people who touch.
        closeLooker.follow(isDuo ? [] : shown.corrections)
        // Readings follow people around, so who is on which side now goes by where they are.
        let across = seen.sorted { ($0.body?.middle.x ?? $0.subjectBox!.midX) < ($1.body?.middle.x ?? $1.subjectBox!.midX) }
        let reading = shown.who == .right ? across[across.count - 1] : across[0]
        subject = reading.subjectBox
        subjectBody = reading.body
        let canCheck = referenceDetails != nil && ![.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
        let looksAtHand = canCheck && coach.handToCheck != nil && detailCheck == nil && Date().timeIntervalSince(lastHandLook) > 2
        if detailTips.shouldCheck(isMatched: shown.kind == .hold && canCheck && coach.handToCheck == nil) || looksAtHand {
            targetLock.withLock { wantsFrame = true }
        }
        if shown.kind == .hold, let detail = detailTips.current() { shown = .detail(detail) }
        if !isDuo { recorder?.write(.frame(.init(time: now, reading: reading, pitch: pitch, roll: roll, zoom: zoom, canZoomOut: coach.canZoomOut,
                                     canZoomIn: coach.canZoomIn, canBrighten: coach.canBrighten, canEnlarge: coach.canEnlarge,
                                     region: region, details: coach.details, tip: next.shootText, shown: shown.shootText,
                                     looksAtHands: coach.looksAtHands, handIsEmpty: coach.handIsEmpty))) }
        if !shown.corrections.isEmpty || shown.kind == .panLeft || shown.kind == .panRight {
            let seen = (reading.body?.visible ?? reading.joints).mapValues(frame.shown)
            var joints = seen
            for (joint, point) in seen {
                if let previous = live[joint] {
                    joints[joint] = CGPoint(x: previous.x + (point.x - previous.x) * 0.55,
                                            y: previous.y + (point.y - previous.y) * 0.55)
                }
            }
            live = joints
        } else if !live.isEmpty {
            live = [:]
        }
        // Between two people is the background, so the focus stays on the one on the left.
        if let box = across[0].subjectBox {
            let face = across[0].body?.head ?? across[0].joints[.nose]
                ?? CGPoint(x: box.midX, y: box.minY + box.height * (across[0].isFaceOnly ? 0.5 : 0.15))
            if let followed, hypot(face.x - followed.x, face.y - followed.y) > 0.08, Date().timeIntervalSince(lastFollow) > 0.3 { follow(face) }
        }
        if shown != instruction { instruction = shown }
        guard !isDemo else { return }
        expiry?.cancel()
        expiry = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            self?.loseSubject()
        }
    }

    @MainActor func analyzeSample(_ image: UIImage) async {
        guard isDemo, coach != nil, let pixels = image.cgImage else { return }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        let size = image.size
        let targets = coach?.targetBoxes ?? [LiveSubjectSelector.anywhere]
        let readings = await Task.detached(priority: .userInitiated) {
            let handler = VNImageRequestHandler(cgImage: pixels, orientation: orientation)
            return LiveFrameAnalyzer.readings(using: handler, image: CIImage(cgImage: pixels).oriented(orientation), frameSize: size,
                                             focalPixels: LensModel.focalLengthPixels(imageSize: size, equivalentMM: LensModel.phoneMainEquivalentMM),
                                             subjectHeightMeters: ShotSpecEstimator.defaultSubjectHeight, targets: targets,
                                              previousBoxes: targets.map { _ in nil }).people
        }.value
        guard !Task.isCancelled, isReady else { return }
        receive(readings)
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
                    let lenses: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera]
                    guard let camera = lenses.lazy.compactMap({ AVCaptureDevice.default($0, for: .video, position: .back) }).first,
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
                    if self.output.isResponsiveCaptureSupported {
                        self.output.isResponsiveCaptureEnabled = true
                        if self.output.isFastCapturePrioritizationSupported { self.output.isFastCapturePrioritizationEnabled = true }
                    }
                    if let connection = self.videoOutput.connection(with: .video),
                       connection.isCameraIntrinsicMatrixDeliverySupported {
                        connection.isCameraIntrinsicMatrixDeliveryEnabled = true
                    }
                    self.session.commitConfiguration()
                    self.turnUpright()
                    if let connection = layer.connection, connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
                    self.isConfigured = true
                    self.device = camera
                    // A camera with an ultra wide lens starts on it, so move to 1x before the first frame.
                    let main = Self.mainLens(camera)
                    if (try? camera.lockForConfiguration()) != nil {
                        camera.videoZoomFactor = main
                        camera.unlockForConfiguration()
                    }
                    let widest = camera.minAvailableVideoZoomFactor / main
                    DispatchQueue.main.async {
                        self.readiness.delegate = self
                        self.minZoom = widest
                        self.setZoom(self.zoom)
                        self.follow(Self.center)
                    }
                }
                if !self.session.isRunning { self.session.startRunning() }
                let running = self.session.isRunning && !self.session.isInterrupted
                DispatchQueue.main.async {
                    self.isReady = running
                    if !running { self.message = "Couldn’t start the camera. Try again." }
                }
            }
        }
        #if DEBUG
        closeLooker.onLook = { [loadMeter] in loadMeter.looked(seconds: $0, big: $1, small: $2) }
        loadMeter.start { [weak self] load in
            self?.recorder?.write(.load(load))
            if let seconds = load.seconds.last { self?.testNote = "\(Int(seconds * 1000)) ms, heat \(load.heat) of 3" }
        }
        #endif
        // To compare how warm the phone gets without it.
        if !ProcessInfo.processInfo.arguments.contains("-PoserCameraOnly") { closeLooker.start() }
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
        closeLooker.stop()
        #if DEBUG
        loadMeter.stop()
        #endif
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

    /// Turning takes a moment, so it is done before the first photo and not while someone waits for it.
    private func turnUpright() {
        guard let connection = output.connection(with: .video), connection.videoRotationAngle != 90, connection.isVideoRotationAngleSupported(90) else { return }
        connection.videoRotationAngle = 90
    }

    /// `print` gets the live picture right away, since the photo takes up to a second or so to be ready.
    func capture(sample: UIImage?, print: @escaping (UIImage) -> Void, completion: @escaping (UIImage) -> Void) {
        guard canShoot else { return }
        recorder?.write(.shot(Date()))
        message = nil
        let settings = AVCapturePhotoSettings()
        let id = settings.uniqueID
        let part = frame.source(of: visibleRegion)
        developing[id] = (part, CMClockGetTime(CMClockGetHostTimeClock()), completion)
        #if targetEnvironment(simulator)
        if let sample { print(Self.crop(sample, to: part)) }
        finish(id, sample)
        #else
        targetLock.withLock { wantsPrint = (part, print) }
        readiness.startTrackingCaptureRequest(using: settings)
        queue.async {
            guard self.session.isRunning, let connection = self.output.connection(with: .video), connection.isActive else {
                DispatchQueue.main.async {
                    self.readiness.stopTrackingCaptureRequest(using: id)
                    self.finish(id, nil)
                }
                return
            }
            self.turnUpright()
            self.output.capturePhoto(with: settings, delegate: self)
        }
        #endif
    }

    func readinessCoordinator(_ coordinator: AVCapturePhotoOutputReadinessCoordinator,
                              captureReadinessDidChange captureReadiness: AVCapturePhotoOutput.CaptureReadiness) {
        isCapturing = captureReadiness != .ready && captureReadiness != .sessionNotRunning
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let image = error == nil ? photo.fileDataRepresentation().flatMap(UIImage.init(data:)) : nil
        let id = photo.resolvedSettings.uniqueID, taken = photo.timestamp
        DispatchQueue.main.async {
            if let pressed = self.developing[id]?.pressed {
                self.recorder?.write(.photo(ready: (CMClockGetTime(CMClockGetHostTimeClock()) - pressed).seconds, moment: taken.isValid ? (taken - pressed).seconds : nil))
            }
            self.finish(id, image)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?) {
        guard error != nil else { return }
        let id = settings.uniqueID
        DispatchQueue.main.async { self.finish(id, nil) }
    }

    private func finish(_ id: Int64, _ image: UIImage?) {
        guard let photo = developing[id] else { return }
        guard let image else {
            developing[id] = nil
            message = "Couldn’t take the photo. Try again."
            return
        }
        photoQueue.async {
            let cropped = Self.crop(image, to: photo.part)
            DispatchQueue.main.async {
                guard self.developing.removeValue(forKey: id) != nil else { return }
                photo.completion(cropped)
            }
        }
    }

    /// The device's own zoom factor that people know as 1x.
    private static func mainLens(_ camera: AVCaptureDevice) -> CGFloat {
        CGFloat(camera.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue ?? 1)
    }

    func setZoom(_ value: CGFloat, smoothly: Bool = false) {
        zoom = min(max(value, minZoom), 5)
        let shown = zoom
        adjust { camera in
            let factor = min(max(shown * Self.mainLens(camera), camera.minAvailableVideoZoomFactor), camera.maxAvailableVideoZoomFactor)
            if smoothly { camera.ramp(toVideoZoomFactor: factor, withRate: 8) }
            else {
                if camera.isRampingVideoZoom { camera.cancelVideoZoomRamp() }
                camera.videoZoomFactor = factor
            }
        }
    }

    /// Someone picked a zoom, so the picture stops enlarging itself until the next pose.
    func chooseZoom(_ value: CGFloat, smoothly: Bool = false) {
        isZoomChosen = true
        coach?.canEnlarge = false
        frame = AutoFrame()
        coach?.frame = frame
        setZoom(value, smoothly: smoothly)
    }

    /// `point` is a share of the finder. If someone is there, the coach follows them from now on.
    @MainActor func focus(at point: CGPoint) {
        followed = nil
        let part = frame.source(of: visibleRegion), size = preview.bounds.size
        let spot = CGPoint(x: part.minX + point.x * part.width, y: part.minY + point.y * part.height)
        targetLock.withLock { tapped = spot }
        aim(at: preview.layer.captureDevicePointConverted(fromLayerPoint: CGPoint(x: spot.x * size.width, y: spot.y * size.height)), chosen: true)
    }

    func brighten(_ stops: Float) {
        isBrightened = true
        adjust { $0.setExposureTargetBias(min(max(stops, $0.minExposureTargetBias), $0.maxExposureTargetBias)) }
    }

    func followPerson() {
        guard followed == nil else { return }
        follow(Self.center)
    }

    private func follow(_ point: CGPoint) {
        followed = point
        lastFollow = Date()
        isBrightened = false
        aim(at: Self.sensorPoint(point), chosen: false)
    }

    private static let center = CGPoint(x: 0.5, y: 0.5)

    /// The sensor lies on its side while the phone is upright.
    static func sensorPoint(_ upright: CGPoint) -> CGPoint {
        CGPoint(x: min(max(upright.y, 0), 1), y: min(max(1 - upright.x, 0), 1))
    }

    private func aim(at point: CGPoint, chosen: Bool) {
        adjust { camera in
            // Faces would otherwise win over the spot someone tapped.
            if camera.isFocusModeSupported(.continuousAutoFocus) {
                camera.automaticallyAdjustsFaceDrivenAutoFocusEnabled = !chosen
                if chosen { camera.isFaceDrivenAutoFocusEnabled = false }
                if camera.isFocusPointOfInterestSupported { camera.focusPointOfInterest = point }
                camera.focusMode = chosen && camera.isFocusModeSupported(.autoFocus) ? .autoFocus : .continuousAutoFocus
            }
            if camera.isExposureModeSupported(.continuousAutoExposure) {
                camera.automaticallyAdjustsFaceDrivenAutoExposureEnabled = !chosen
                if chosen { camera.isFaceDrivenAutoExposureEnabled = false }
                if camera.isExposurePointOfInterestSupported { camera.exposurePointOfInterest = point }
                camera.exposureMode = .continuousAutoExposure
            }
            camera.setExposureTargetBias(0)
            camera.isSubjectAreaChangeMonitoringEnabled = chosen
        }
    }

    private func adjust(_ change: @escaping (AVCaptureDevice) -> Void) {
        queue.async {
            guard let device = self.device, (try? device.lockForConfiguration()) != nil else { return }
            change(device)
            device.unlockForConfiguration()
        }
    }

    /// `part` is a share of the photo from its top left.
    static func crop(_ image: UIImage, to part: CGRect) -> UIImage {
        let size = image.size, width = (size.width * part.width).rounded(), height = (size.height * part.height).rounded()
        guard width >= 1, height >= 1 else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
            image.draw(at: CGPoint(x: -size.width * part.minX, y: -size.height * part.minY))
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if framesSeen < 6 {
            framesSeen += 1
            if framesSeen == 6 { DispatchQueue.main.async { self.isLive = true } }
        }
        let wanted = targetLock.withLock {
            defer { wantsPrint = nil }
            return wantsPrint
        }
        if let wanted, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let image = CIImage(cvPixelBuffer: pixels).oriented(.right), size = image.extent.size, part = wanted.part
            let shown = CGRect(x: part.minX * size.width, y: (1 - part.maxY) * size.height, width: part.width * size.width, height: part.height * size.height)
            let scale = min(1, 1200 / max(shown.height, 1))
            let small = image.cropped(to: shown).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            if let print = frameContext.createCGImage(small, from: small.extent) { DispatchQueue.main.async { wanted.show(UIImage(cgImage: print)) } }
        }
        guard let current = targetLock.withLock({ target }) else { return }
        if analyzedTargetID != current.id {
            analyzer = LiveFrameAnalyzer()
            closeLooker.resetSubject()
            analyzedTargetID = current.id
        }
        targetLock.withLock {
            if let tapped { analyzer.tapped = tapped }
            tapped = nil
        }
        if targetLock.withLock({ wantsFrame }), let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
            targetLock.withLock { wantsFrame = false }
            let image = CIImage(cvPixelBuffer: pixels).oriented(.right)
            if let frame = frameContext.createCGImage(image, from: image.extent) {
                DispatchQueue.main.async {
                    if self.targetLock.withLock({ self.target?.id }) == current.id { self.checkDetails(in: frame) }
                }
            }
        }
        // With several lenses, Apple doesn't say which one the delivered lens data describes.
        let isZoomed = connection.inputPorts.contains {
            guard let camera = ($0.input as? AVCaptureDeviceInput)?.device else { return false }
            return camera.isVirtualDevice || camera.videoZoomFactor > 1
        }
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer),
              let read = analyzer.analyze(sampleBuffer, targets: current.boxes, isZoomed: isZoomed) else { return }
        if analyzer.didSwitch { closeLooker.resetSubject() }
        let readings = closeLooker.refine(read, in: CIImage(cvPixelBuffer: pixels).oriented(.right))
        #if DEBUG && !targetEnvironment(simulator)
        loadMeter.read()
        #endif
        DispatchQueue.main.async {
            guard self.isReady, self.targetLock.withLock({ self.target?.id }) == current.id,
                  Date().timeIntervalSince(self.lastSwing) >= 0.3 else { return }
            self.receive(readings)
        }
    }
}

#if DEBUG && !targetEnvironment(simulator)
extension CameraModel {
    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        loadMeter.dropped()
    }
}

/// Writes down every second what the camera screen costs the phone, for debug builds.
final class LoadMeter: NSObject {
    private let lock = NSLock()
    private var report: (ShootRecorder.Load) -> Void = { _ in }
    private var load = ShootRecorder.Load(time: Date(), isOn: false)
    private var link: CADisplayLink?
    private var lastUpdate: CFTimeInterval?

    /// Both on the main thread, with the camera.
    func start(report: @escaping (ShootRecorder.Load) -> Void) {
        self.report = report
        guard link == nil else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        link = CADisplayLink(target: self, selector: #selector(updated))
        link?.add(to: .main, forMode: .common)
    }

    func stop() {
        link?.invalidate()
        (link, lastUpdate) = (nil, nil)
    }

    func dropped() { lock.withLock { load.framesDropped += 1 } }
    func read() { lock.withLock { load.framesSeen += 1 } }
    func looked(seconds: Double, big: Body3D?, small: Body3D) {
        lock.withLock {
            load.isOn = true
            load.seconds.append(seconds)
            (load.big, load.small) = (big, small)
        }
    }

    @objc private func updated(_ link: CADisplayLink) {
        let gap = lastUpdate.map { link.timestamp - $0 } ?? 0
        lastUpdate = link.timestamp
        let now = Date()
        let done: ShootRecorder.Load? = lock.withLock {
            load.longestUpdate = max(load.longestUpdate, gap)
            if gap > link.duration * 1.5 { load.lateUpdates += 1 }
            guard now.timeIntervalSince(load.time) >= 1 else { return nil }
            defer { load = ShootRecorder.Load(time: now, isOn: false) }
            return load
        }
        guard var done else { return }
        done.heat = ProcessInfo.processInfo.thermalState.rawValue
        done.freeMegabytes = Int(os_proc_available_memory() / 1_000_000)
        done.battery = UIDevice.current.batteryLevel
        report(done)
    }
}
#endif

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
    @EnvironmentObject private var sharing: SharingStore
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("poser.autoSave") private var autoSave = false
    @AppStorage("poser.grid") private var showsGrid = false
    @StateObject private var camera: CameraModel

    @State private var pose: PoseChoice?
    /// Starts on what is being shot, so "Swap pose" offers more of the same.
    @State private var isDuo: Bool
    @State private var scene: UIImage?
    @State private var matches: [SceneMatch] = []
    @State private var isScanning = false
    @State private var showSwap = false
    @State private var nextPose: PoseOption?
    @State private var showReference = false
    @State private var review: CompletedShot?
    @State private var pile: [CompletedShot] = []
    @State private var presses = 0
    @State private var dropping: Drop?
    @State private var frames = ScreenFrames()
    @State private var pending: [PendingTake] = []
    @State private var saveFailed = false
    @State private var confirmDiscard = false
    @State private var photosFailed = false
    @State private var matchedPoseID: UUID?
    @State private var savedBanner = false
    @State private var bannerTask: Task<Void, Never>?
    @State private var scoring = false
    /// Photos since the phone was last handed over.
    @State private var roundPhotos = 0
    /// The first line after the phone changes hands, so the friend knows what the figure is for.
    @State private var introducing: Bool
    @State private var focusMark: FocusMark?
    @State private var pinchStart: CGFloat?

    /// The board this was opened from.
    private let board: BoardShoot?
    @State private var swapsOnBoard = true
    @Namespace private var tabLine
    private let waiting: Bool
    private let onBrowse: () -> Void
    /// Goes up when something else needs the screen.
    private let interruptions: Int
    private let onClose: (UUID?) -> Void

    init(pose: PoseChoice?, scanImage: UIImage?, board: BoardShoot? = nil, camera: CameraModel? = nil, waiting: Bool = false, interruptions: Int = 0, onBrowse: @escaping () -> Void, onClose: @escaping (UUID?) -> Void) {
        self.board = board
        self.waiting = waiting
        _camera = StateObject(wrappedValue: camera ?? CameraModel())
        _introducing = State(initialValue: waiting)
        _pose = State(initialValue: pose)
        _isDuo = State(initialValue: pose?.isDuo ?? board?.isDuo ?? UserDefaults.standard.bool(forKey: SoloDuoSwitch.key))
        _scene = State(initialValue: scanImage)
        _isScanning = State(initialValue: scanImage != nil)
        self.onBrowse = onBrowse
        self.interruptions = interruptions
        self.onClose = onClose
    }

    /// A print on its way to the pile, from the live picture. It stays on top until the photo itself is there.
    private struct Drop {
        let press: Int
        let picture: UIImage
        var shot: UUID?
        var hasLanded = false
    }

    private struct PendingTake {
        let press: Int
        let image: UIImage
        let reference: PoseChoice
        let date: Date
        let matched: Bool
    }

    private struct PoseOption: Identifiable {
        let id: UUID
        let title: String
        let isDuo: Bool
        var pair: [Body3D]? = nil
        let preview: () -> UIImage?
        let fullImage: () -> UIImage?
    }

    private struct FocusMark: Equatable {
        let point: CGPoint
        var stops: CGFloat = 0
        var dragStart: CGFloat?
    }

    private var showsScene: Bool { pose == nil && scene != nil }
    private var showsViewfinder: Bool { !showsScene && review == nil }
    /// Leaving now would lose a photo that isn't saved yet.
    private var isBusy: Bool { camera.isCapturing || camera.photosDeveloping > 0 }
    private var matched: Bool { camera.instruction.kind.isMatch }
    private func isMatched(_ side: Int) -> Bool { camera.matchedSides.indices.contains(side) && camera.matchedSides[side] }
    private var sample: UIImage? { UIImage(named: "InspirationPortrait") }
    private var latestTake: CompletedShot? {
        pile.first { take in shoots.shots.contains { $0.id == take.id } }
    }

    var body: some View {
        withSheets
            .task(id: review?.id) {
                guard review != nil else { return }
                // Once nobody can see the line change under it.
                do { try await Task.sleep(for: .seconds(0.5)) } catch { return }
                roundPhotos = 0
            }
            // Both close buttons are in the same spot, so a double tap would close the camera too.
            .allowsHitTesting(review == nil)
            .accessibilityHidden(review != nil)
            // Not a cover, because those slide up from the bottom, and this grows out of the pile.
            .overlay {
                if let review {
                    CompareView(shotID: review.id, pile: frames["pile"].map { CGRect(x: $0.midX - 25.5, y: $0.midY - 33, width: 51, height: 66) }, onNext: nextPose.map { next in {
                        if let image = next.fullImage() { select(PoseChoice(id: next.id, image: image, pair: next.pair)) }
                        self.review = nil
                    } }, onAgain: { choice, fix in
                        select(choice)
                        startRound(fix: fix)
                    }, onDone: { onClose(latestTake?.id) }, onClose: { self.review = nil })
                    .accessibilityAddTraits(.isModal)
                }
            }
    }

    /// In three parts, because the compiler gives up on them together when building for a phone.
    private var withSheets: some View {
        cameraScreen
            .sheet(isPresented: $showSwap) { swapSheet }
            .fullScreenCover(isPresented: $showReference) {
                if let pose {
                    PoseReferenceView(image: pose.image, shared: sharing.pose(pose.id)) { choice in
                        showReference = false
                        select(choice)
                    }
                    .preferredColorScheme(.dark)
                }
            }
            .alert("Couldn’t save to Photos", isPresented: $photosFailed) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("Your shot is still in Poser.")
            }
            .alert("Discard this unsaved take?", isPresented: $confirmDiscard) {
                Button("Keep take", role: .cancel) { }
                Button("Discard", role: .destructive) {
                    pending = []
                    saveFailed = false
                    close()
                }
            } message: {
                Text("You can keep it here and try saving again.")
            }
            .sensoryFeedback(.impact(weight: .medium), trigger: presses)
            .onChange(of: camera.message) { _, problem in if problem != nil { dropping = nil } }
            .sensoryFeedback(.impact(weight: .light), trigger: matched) { _, now in now && !waiting }
            .overlay {
                if let dropping, let from = frames["finder"], let to = frames["pile"] {
                    ShotDrop(photo: dropping.picture, from: from, to: CGRect(x: to.midX - 25.5, y: to.midY - 33, width: 51, height: 66)) {
                        guard self.dropping?.press == dropping.press else { return }
                        self.dropping?.hasLanded = true
                        if self.dropping?.shot != nil { self.dropping = nil }
                    }
                    .id(dropping.press)
                }
            }
    }

    private var cameraScreen: some View {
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
            nextPose = upNext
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
                camera.readDetails(of: pose)
            }
            if let sample { await camera.analyzeSample(sample) }
        }
        .task(id: scene) {
            guard let scene else { return }
            await scan(scene)
        }
        .onAppear { updateCamera() }
        .onDisappear { camera.stop() }
        .onChange(of: interruptions) {
            if pending.isEmpty { onClose(latestTake?.id) } else { confirmDiscard = true }
        }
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
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.subjectAreaDidChangeNotification).receive(on: RunLoop.main)) { _ in
            if focusMark == nil { camera.followPerson() }
        }
        #endif
        .onCameraCaptureEvent(isEnabled: showsViewfinder && camera.isReady && !waiting && !saveFailed && !showSwap && !showReference) { event in
            if event.phase == .ended { takePhoto() }
        }
        .onChange(of: pose == nil) { _, scanning in if scanning { camera.setZoom(1) } }
        .task(id: focusMark) {
            guard let focusMark, focusMark.dragStart == nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self.focusMark = nil
        }
        .onChange(of: showsViewfinder) { _, _ in updateCamera() }
        .onChange(of: scenePhase) { _, _ in updateCamera() }
        .onChange(of: camera.instruction.kind) { old, kind in
            if old == .findSubject { introducing = false }
            if !kind.isMatch { matchedPoseID = nil }
            if kind == .findSubject { savedBanner = false }
        }
        .task(id: waiting) {
            guard introducing, !waiting else { return }
            if UIAccessibility.isVoiceOverRunning { AccessibilityNotification.Announcement(instruction).post() }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { introducing = false }
        }
        .onChange(of: instruction) { _, text in
            if pose != nil, !waiting, showsViewfinder, UIAccessibility.isVoiceOverRunning {
                AccessibilityNotification.Announcement(text).post()
            }
        }
    }

    private func viewfinder(top: CGFloat) -> some View {
        VStack(spacing: 0) {
            GeometryReader { frame in
                ZStack(alignment: .bottom) {
                    ZStack {
                        if saveFailed, let pending = pending.first {
                            fill(pending.image, size: frame.size)
                        } else {
                            picture(in: frame.size)
                        }
                        Color.black
                            .keyframeAnimator(initialValue: 0.0, trigger: presses) { $0.opacity($1) } keyframes: { _ in
                                LinearKeyframe(0.85, duration: 0.03)
                                LinearKeyframe(0, duration: 0.16, timingCurve: .easeOut)
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        if showsGrid, pose != nil, !saveFailed {
                            ThirdsGrid().stroke(.white.opacity(0.6), lineWidth: 1)
                                .shadow(color: .black.opacity(0.5), radius: 1)
                                .transition(.opacity)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                        if pose != nil, !saveFailed {
                            PoseFigure(targets: camera.guides.enumerated().map { isMatched($0) && !matched ? nil : $1 }, live: camera.live, aspect: camera.aspect,
                                       corrections: camera.instruction.corrections, framing: camera.instruction.kind,
                                       side: camera.instruction.who == .right ? 1 : 0)
                                .opacity(hidesFigure ? 0 : 1)
                                .animation(.easeOut(duration: 0.16), value: hidesFigure)
                                // The handover draws its own until then.
                                .opacity(waiting && !reduceMotion ? 0 : 1)
                        }
                        if let focusMark, !saveFailed {
                            FocusReticle(point: focusMark.point, stops: focusMark.stops, size: frame.size).transition(.opacity)
                        }
                    }
                    .animation(.easeOut(duration: 0.15), value: focusMark == nil)
                    .animation(.easeOut(duration: 0.15), value: showsGrid)
                    .contentShape(.rect)
                    .gesture(SpatialTapGesture().onEnded { tap in
                        guard camera.isReady, !saveFailed else { return }
                        focusMark = FocusMark(point: tap.location)
                        camera.focus(at: CGPoint(x: tap.location.x / frame.size.width, y: tap.location.y / frame.size.height))
                    })
                    .simultaneousGesture(pinch)
                    .simultaneousGesture(brighten, isEnabled: focusMark != nil)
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
                .clipShape(.rect(bottomLeadingRadius: 30, bottomTrailingRadius: 30))
                .overlay(alignment: .top) { frameControls(top: top) }
                .overlay(alignment: .bottomTrailing) {
                    if pose != nil, !saveFailed { zoomButton.padding(16) }
                }
                .overlay(alignment: .bottomLeading) {
                    if let note = camera.testNote {
                        Text("Big model: \(note)").font(.poser(13, .medium)).monospacedDigit()
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.black.opacity(0.65), in: .capsule).padding(16)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { camera.finderSize = $0 }
                .tracked("finder", in: frames)
            }
            footer
        }
    }

    /// Everything the lens sees, larger than the finder, so it can slide without showing an edge.
    private func picture(in finder: CGSize) -> some View {
        let region = FrameMapping.visibleRegion(frameAspect: camera.aspect, viewSize: finder)
        let whole = CGSize(width: finder.width / region.width, height: finder.height / region.height)
        let corner = camera.frame.shown(CGPoint.zero)
        return Group {
            if camera.isDemo, let sample {
                fill(sample, size: whole).scaleEffect(camera.zoom)
            } else {
                CameraPreview(view: camera.preview)
                    .opacity(camera.isLive ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: camera.isLive)
            }
        }
        .frame(width: whole.width, height: whole.height)
        .scaleEffect(camera.frame.scale, anchor: .topLeading)
        .offset(x: (corner.x - region.minX) * whole.width, y: (corner.y - region.minY) * whole.height)
        .animation(.linear(duration: 0.12), value: camera.frame)
        .frame(width: finder.width, height: finder.height, alignment: .topLeading)
        .clipped()
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard pose != nil, camera.isReady, !saveFailed else { return }
                let start = pinchStart ?? camera.zoom * camera.frame.scale
                pinchStart = start
                camera.chooseZoom(start * value.magnification)
            }
            .onEnded { _ in pinchStart = nil }
    }

    private var brighten: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard pinchStart == nil, var mark = focusMark else { return }
                let start = mark.dragStart ?? mark.stops
                mark.dragStart = start
                mark.stops = min(max(start - value.translation.height / 120, -2), 2)
                focusMark = mark
                camera.brighten(Float(mark.stops))
            }
            .onEnded { _ in focusMark?.dragStart = nil }
    }

    private var zoomButton: some View {
        let zoom = (camera.zoom * camera.frame.scale * 10).rounded() / 10
        let lens = (camera.zoom * 10).rounded() / 10
        let next = lens == 1 ? 2 : lens == 2 ? camera.minZoom : 1
        return Button { camera.chooseZoom(next, smoothly: !reduceMotion) } label: {
            Text("\(zoom.formatted())×").font(.poser(15, .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, 4)
                .frame(width: 46, height: 46)
                .background(.black.opacity(reduceTransparency ? 1 : 0.50), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.poser)
        .accessibilityLabel("Zoom")
        .accessibilityValue("\(zoom.formatted()) times")
        .accessibilityIdentifier("zoom")
    }

    private var footer: some View {
        let controls = pose != nil && !saveFailed && (camera.message == nil || camera.isReady || camera.isPermissionDenied)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                if showsReading { ProgressView().tint(.white).accessibilityHidden(true) }
                let line = Text(instruction)
                    .font(.poser(22, .semibold)).tracking(-0.4)
                    .multilineTextAlignment(.center)
                ZStack {
                    if givesBack, instruction == giveBack {
                        Button { review = latestTake } label: {
                            line.padding(.horizontal, 20).padding(.vertical, 6)
                                .frame(minHeight: 44)
                                .background(.white.opacity(0.18), in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.poser)
                        .disabled(isBusy)
                        .transition(.pop(reduceMotion))
                    } else {
                        let isLong = !camera.instruction.also.isEmpty || camera.instruction.isAgain
                        line
                            // A third line would make the picture smaller for a moment.
                            .lineLimit(isLong && !typeSize.isAccessibilitySize ? 2 : nil)
                            .minimumScaleFactor(isLong ? 0.8 : 1)
                            .id(instruction)
                            .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.08))))
                    }
                }
                .animation(.poserFade, value: instruction)
            }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 27)
                .padding(.horizontal, 20)
                .accessibilityIdentifier("shootInstruction")
                .rises(!waiting, by: reduceMotion ? 0 : 16)
                .animation(.poserRise, value: waiting)
            Spacer(minLength: 6)
            if saveFailed {
                FilledAction("Retry save") { savePending() }.padding(.horizontal, 20)
            } else if camera.message != nil, !camera.isReady, !camera.isPermissionDenied {
                FilledAction("Try again") { camera.start() }.padding(.horizontal, 20)
            } else if pose != nil {
                HStack(spacing: 0) {
                    takesButton.frame(maxWidth: .infinity)
                    shutter.frame(width: 104, height: 104)
                        .scaleEffect(waiting && !reduceMotion ? 0.8 : 1)
                        .animation(.poserSlap, value: waiting)
                    swapButton.frame(maxWidth: .infinity)
                }
            } else {
                FilledAction("Scan this place") { takePhoto() }
                    .disabled(!camera.canShoot || isBusy)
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
        if givesBack { return giveBack }
        if camera.instruction.kind == .hold, matchedPoseID == pose?.id { return "Saved. Take a few more" }
        if savedBanner { return "Saved in Shots" }
        if showsReading { return "Getting your pose ready" }
        if introducing, !camera.guides.isEmpty, camera.instruction.kind == .findSubject {
            return camera.guides.count > 1 ? CoachInstruction.lineUp.shootText : "Line \(camera.isMirror ? "yourself" : "them") up with the blue figure"
        }
        return camera.instruction.line(isMirror: camera.isMirror)
    }

    /// They have a few now, so the one posing should see how it's going before they take more.
    private var givesBack: Bool { roundPhotos >= ShootRound.photos && latestTake != nil }
    private var giveBack: String { camera.isMirror ? "Compare with the photo" : "Give them the phone" }
    /// Whoever shoots wants to see their face by now.
    private var hidesFigure: Bool { matched || givesBack || camera.instruction == .takeFew }

    private func frameControls(top: CGFloat) -> some View {
        HStack(alignment: .top) {
            roundButton("close", label: showsScene ? "Close scan" : "Close camera", action: close)
                .disabled(isBusy)
            if let pose, let name = ReferenceCatalog.asset(id: pose.id)?.assetName ?? sharing.pose(pose.id)?.id.uuidString {
                let saved = likes.isLiked(name)
                roundButton(saved ? "bookmark-on" : "bookmark", label: saved ? "Remove from Saved" : "Save pose") { likes.toggle(name) }
                    .sensoryFeedback(.selection, trigger: saved)
                    .padding(.leading, 4)
            }
            if pose != nil, !saveFailed {
                roundButton("grid", label: showsGrid ? "Hide grid" : "Show grid", on: showsGrid) { showsGrid.toggle() }
                    .sensoryFeedback(.selection, trigger: showsGrid)
                    .padding(.leading, 4)
            }
            Spacer()
            if let pose {
                let username = sharing.pose(pose.id)?.username
                Button { showReference = true } label: {
                    VStack(spacing: 4) {
                        StickerView(image: pose.image, asset: ReferenceCatalog.asset(id: pose.id)).id(pose.id)
                            .frame(width: 84, height: 126)
                            .rotationEffect(.degrees(4))
                        if let username {
                            Text("@\(username)").font(.poser(13, .semibold)).lineLimit(1).truncationMode(.tail)
                                .frame(maxWidth: 104)
                                .shadow(color: .black.opacity(0.7), radius: 1.5, y: 1)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.poser)
                .accessibilityLabel(username.map { "See @\($0)’s photo" } ?? "See reference photo")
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
                let isDuo = pose?.isDuo == true, isFilled = matched || isDuo && camera.matchedSides.contains(true)
                if isDuo, isFilled {
                    ForEach(0..<2) { side in
                        // Each person has their own half, on the side they stand.
                        Circle().inset(by: 3).trim(from: 0.01, to: 0.49)
                            .stroke(!(matched || isMatched(side)) ? .white : side == 0 ? Color.poserBlue : .poserPink, lineWidth: 6)
                            .rotationEffect(.degrees(side == 0 ? 90 : -90))
                    }
                } else {
                    Circle().strokeBorder(matched ? Color.poserBlue : .white, lineWidth: matched ? 6 : 5)
                }
                if isFilled {
                    Circle().stroke(.white, lineWidth: 2.5).padding(-1.25)
                        .transition(reduceMotion ? .opacity : .scale(scale: 1.25).combined(with: .opacity))
                }
            }
            .animation(.poserSlap, value: matched)
            .animation(.poserSlap, value: camera.matchedSides)
            .frame(width: 88, height: 88)
        }
        .buttonStyle(.poser(depth: 0.93))
        .disabled(!camera.canShoot)
        .accessibilityLabel("Take photo")
        .accessibilityIdentifier("takePhoto")
    }

    @ViewBuilder private var takesButton: some View {
        if let latestTake, let thumbnail = shoots.photoThumbnail(for: latestTake) {
            Button { review = latestTake } label: {
                pileSlot {
                    let recent = Array(pile.filter { take in shoots.shots.contains { $0.id == take.id } }.prefix(3))
                    ForEach(Array(recent.enumerated().reversed()), id: \.element.id) { index, take in
                        Image(uiImage: shoots.photoThumbnail(for: take) ?? thumbnail).resizable().scaledToFill()
                            .frame(width: 51, height: 66)
                            .clipShape(.rect(cornerRadius: 7))
                            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.white, lineWidth: 4) }
                            .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                            .rotationEffect(.degrees([-1, 6, -8][index]))
                            .opacity(dropping?.shot == take.id ? 0 : 1)
                    }
                }
                .id(latestTake.id)
                .transition(.opacity)
                .contentShape(.rect)
            }
            .buttonStyle(.poser)
            .disabled(isBusy)
            .accessibilityLabel("Compare with the photo")
        } else {
            pileSlot { Color.clear }.hidden()
        }
    }

    /// The same size with and without photos, so the first one lands in the right place.
    private func pileSlot(@ViewBuilder _ prints: () -> some View) -> some View {
        VStack(spacing: 4) {
            ZStack(content: prints).frame(width: 76, height: 66).tracked("pile", in: frames)
            Text("Compare").font(.poser(13, .medium)).multilineTextAlignment(.center)
        }
        .frame(minHeight: 76)
    }

    private var swapButton: some View {
        Button { showSwap = true } label: {
            VStack(spacing: 4) {
                Group {
                    if let nextPose, let image = nextPose.preview() {
                        StickerView(image: image, asset: ReferenceCatalog.asset(id: nextPose.id)).id(nextPose.id)
                            .transition(.pop(reduceMotion))
                    }
                }
                .frame(width: 80, height: 66)
                .animation(reduceMotion ? .poserFade : .poserSlap, value: nextPose?.id)
                // Shows where to go next once there is a take of this one.
                .hops(board == nil ? 0 : 10, when: pile.count)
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
            if let board { boardTabs(board).padding(.top, 24) }
            if onBoard {
                EmptyView()
            } else if offersDuo {
                soloDuo
                    .padding(.horizontal, 24)
                    .padding(.top, board == nil ? 24 : 0)
            } else if board == nil {
                Text("Swap pose")
                    .font(.poser(20, .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 34)
            }
            ZStack {
                ScrollView {
                    let options = onBoard ? boardOptions : swapOptions
                    if options.isEmpty {
                        PigeonPair(look: .peck, height: 112).padding(.top, 70)
                        message("No duo poses yet", "Add a photo of two people in Poses.").frame(maxWidth: .infinity)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 28) {
                        ForEach(options) { option in
                            poseButton(option)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 22)
                    .padding(.bottom, 20)
                }
                .id("\(isDuo)\(onBoard)")
                .transition(.page(reduceMotion))
            }
        }
        .presentationDragIndicator(.visible)
        .presentationDetents([.height(556), .large])
        .presentationCornerRadius(36)
        .presentationBackground(Color.poserTile)
        .environment(\.colorScheme, .dark)
    }

    private var onBoard: Bool { board != nil && swapsOnBoard }

    private func boardTabs(_ board: BoardShoot) -> some View {
        HStack(spacing: 22) {
            ForEach([true, false], id: \.self) { own in
                let selected = swapsOnBoard == own
                Button {
                    withAnimation(reduceMotion ? .poserFade : .poserRise) { swapsOnBoard = own }
                } label: {
                    Text(own ? board.name : "More poses").font(.poser(17, selected ? .semibold : .medium)).lineLimit(1)
                        .foregroundStyle(selected ? .white : Color.poserSecondary)
                        .padding(.vertical, 4)
                        .overlay(alignment: .bottom) {
                            if selected { Capsule().fill(.white).matchedGeometryEffect(id: "tab", in: tabLine).frame(height: 2) }
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.poser)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
    }

    private func isShot(_ pose: UUID) -> Bool {
        board.map { shoots.takes(of: pose, on: $0.id) != nil } ?? false
    }

    /// What is left to shoot comes first, starting with what fits this place if it was scanned.
    private var boardOptions: [PoseOption] {
        let poses = board?.poses ?? []
        let fitting = matches.map(\.id).filter(poses.contains)
        let ordered = fitting + poses.filter { !fitting.contains($0) }
        return (ordered.filter { !isShot($0) } + ordered.filter(isShot)).compactMap(option(for:))
    }

    private var upNext: PoseOption? {
        boardOptions.first { !isShot($0.id) && !BoardShoot.everyone(in: $0.id).contains(pose?.id ?? $0.id) }
            ?? swapOptions.first { $0.id != pose?.id }
    }

    private var offersDuo: Bool { SoloDuoSwitch.isOffered(with: inspiration.items) }

    private var soloDuo: some View {
        SoloDuoSwitch(isDuo: isDuo, size: 28) { duo in
            UserDefaults.standard.set(duo, forKey: SoloDuoSwitch.key)
            withAnimation(reduceMotion ? .poserFade : .poserRise) { isDuo = duo }
            nextPose = upNext
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var fitting: [PoseOption] {
        let ids = ReferenceCatalog.withEveryone(matches.map(\.id))
        return (ids.filter(isLeftOnBoard) + ids.filter { !isLeftOnBoard($0) }).lazy.compactMap(option(for:)).filter { !offersDuo || $0.isDuo == isDuo }.prefix(24).map { $0 }
    }

    private func isLeftOnBoard(_ pose: UUID) -> Bool { board?.poses.contains(pose) == true && !isShot(pose) }

    private func results(_ image: UIImage, top: CGFloat) -> some View {
        let fitting = isScanning ? [] : fitting
        return VStack(spacing: 0) {
            GeometryReader { frame in
                fill(image, size: frame.size)
                    .clipShape(.rect(bottomLeadingRadius: 30, bottomTrailingRadius: 30))
                    .overlay(alignment: .top) { frameControls(top: top) }
                    .overlay(alignment: .bottom) {
                        if isScanning { lookingAround.padding(.bottom, 126) }
                    }
            }
            if isScanning {
                message("Looking around", "Finding poses that fit this place.").frame(minHeight: 144, alignment: .top)
            } else {
                if fitting.isEmpty {
                    Group {
                        if isDuo { PigeonPair(look: .peck, height: 112).padding(.top, -66) }
                        else { PigeonView(.peck, height: 128).padding(.top, -74).accessibilityHidden(true) }
                    }
                    .zIndex(1)
                    .transition(.page(reduceMotion))
                }
                // One switch for both, so it glides to its new place.
                if offersDuo, !matches.isEmpty { soloDuo.padding(.horizontal, 20).padding(.top, fitting.isEmpty ? 14 : 12).zIndex(1) }
                if fitting.isEmpty {
                    VStack(spacing: 0) {
                        message(isDuo ? "No duo poses fit this place yet" : "Nothing fits this place yet", "Try another angle, or\npick any pose you like.")
                            .frame(minHeight: 162, alignment: .top)
                        buttons("Scan again", action: scanAgain)
                    }
                    .transition(.page(reduceMotion))
                } else {
                    Color.clear.frame(height: offersDuo ? 360 : 358)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if !fitting.isEmpty {
                Dealt { shown in
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .bottom, spacing: 14) {
                            ForEach(Array(fitting.enumerated()), id: \.element.id) { index, option in
                                photoButton(option)
                                    .offset(y: shown || reduceMotion ? 0 : 380)
                                    .animation(.poserFly.delay(Double(min(index, 4)) * 0.06), value: shown)
                            }
                        }
                        .scrollTargetLayout()
                    }
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 42)
                .id(isDuo)
                .transition(.asymmetric(insertion: reduceMotion ? .opacity : .identity, removal: .opacity.animation(.easeOut(duration: 0.1))))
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
            FilledAction(title, action: action)
            TextAction("Browse poses", color: .white, wide: true, action: onBrowse)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 24)
    }

    private func accessOff(top: CGFloat) -> some View {
        VStack(spacing: 0) {
            Color.black
                .clipShape(.rect(bottomLeadingRadius: 30, bottomTrailingRadius: 30))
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

    private func roundButton(_ symbol: String, label: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(name: symbol)
                .frame(width: 46, height: 46)
                .background(on ? Color.poserBlue : .black.opacity(reduceTransparency ? 1 : 0.50), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.poser)
        .accessibilityLabel(label)
    }

    private func fill(_ image: UIImage, size: CGSize) -> some View {
        Image(uiImage: image).resizable().scaledToFill()
            .frame(width: size.width, height: size.height).clipped()
            .accessibilityHidden(true)
    }

    private func option(for id: UUID) -> PoseOption? {
        if let asset = ReferenceCatalog.asset(id: id) {
            return PoseOption(id: id, title: asset.pose?.capitalized ?? "Reference pose", isDuo: asset.isDuo,
                              preview: { asset.preview }, fullImage: { asset.image ?? asset.preview })
        }
        if let shared = sharing.pose(id), let choice = sharing.choice(for: shared) {
            return PoseOption(id: id, title: shared.title, isDuo: choice.isDuo, pair: choice.pair, preview: { choice.image }, fullImage: { choice.image })
        }
        guard let item = inspiration.items.first(where: { $0.id == id }) else { return nil }
        return PoseOption(id: id, title: item.title, isDuo: item.isDuo, pair: item.pair, preview: { inspiration.image(for: item) },
                          fullImage: { inspiration.poseImage(for: item) })
    }

    private var swapOptions: [PoseOption] {
        guard let pose else { return [] }
        let current = PoseOption(id: pose.id, title: option(for: pose.id)?.title ?? "Current pose", isDuo: pose.isDuo, pair: pose.pair,
                                 preview: { pose.image }, fullImage: { pose.image })
        let catalog = ReferenceCatalog.feedItems
        let place = ReferenceCatalog.asset(id: pose.id)?.setting
        let matching = place.map { value in catalog.filter { $0.setting == value } } ?? []
        let saved = catalog.filter { likes.isLiked($0.assetName) }
        let ids = matches.map(\.id) + matching.map(\.id) + inspiration.items.map(\.id) + saved.map(\.id) + catalog.map(\.id)
        var visited: Set<UUID> = [pose.id]
        return ([current] + ReferenceCatalog.withEveryone([pose.id] + ids).compactMap { visited.insert($0).inserted ? option(for: $0) : nil })
            .filter { !offersDuo || $0.isDuo == isDuo }
    }

    private func photoButton(_ option: PoseOption) -> some View {
        Button {
            guard let image = option.fullImage() else { return }
            select(PoseChoice(id: option.id, image: image, pair: option.pair))
        } label: {
            if let preview = option.preview() {
                ReferencePhoto(image: preview, asset: ReferenceCatalog.asset(id: option.id))
                    .overlay(alignment: .bottomLeading) {
                        if let board, isLeftOnBoard(option.id) {
                            Text(board.name).font(.poser(13, .semibold)).foregroundStyle(.black).lineLimit(1)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(.white, in: .capsule)
                                .arrives(after: 0.4)
                                .padding(8)
                        }
                    }
                    .frame(maxWidth: 300).frame(height: 300, alignment: .bottom)
                    .contentShape(.rect)
            }
        }
        .buttonStyle(.poser)
        .accessibilityLabel(option.title)
    }

    private func poseButton(_ option: PoseOption) -> some View {
        Button {
            guard let image = option.fullImage() else { return }
            select(PoseChoice(id: option.id, image: image, pair: option.pair))
        } label: {
            Group {
                if let preview = option.preview() {
                    StickerView(image: preview, asset: ReferenceCatalog.asset(id: option.id))
                }
                else { Icon(name: "shots").foregroundStyle(Color.poserSecondary) }
            }
            .frame(maxWidth: .infinity).frame(height: 206)
            .contentShape(.rect)
            .overlay(alignment: .topTrailing) {
                if pose?.id == option.id { PickedMark() }
            }
            .overlay(alignment: .bottom) {
                if onBoard, isShot(option.id) {
                    HStack(spacing: 4) {
                        Icon(name: "check", size: 14)
                        Text("Shot").font(.poser(13, .semibold))
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .foregroundStyle(.black)
                    .background(.white, in: .capsule)
                }
            }
        }
        .buttonStyle(.poser)
        .accessibilityLabel(onBoard && isShot(option.id) ? "\(option.title), shot" : option.title)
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
        isDuo = choice.isDuo
        startRound()
    }

    private func startRound(fix: CoachInstruction? = nil) {
        roundPhotos = 0
        savedBanner = false
        camera.startRound(fix: fix)
    }

    private func close() {
        guard !isBusy else { return }
        if !pending.isEmpty { confirmDiscard = true }
        else if pose != nil, scene != nil {
            pose = nil
            matchedPoseID = nil
        } else {
            onClose(latestTake?.id)
        }
    }

    private func takePhoto() {
        guard camera.canShoot, camera.finderSize.width > 0, camera.finderSize.height > 0, !saveFailed, pose != nil || !isBusy else { return }
        let selected = pose
        let date = Date()
        let wasMatched = matched
        presses += 1
        let press = presses
        camera.capture(sample: sample) { picture in
            // Nothing would take a print off the pile again if the photo beat it there.
            if selected != nil, !reduceMotion, press == presses, camera.photosDeveloping > 0 { dropping = Drop(press: press, picture: picture) }
        } completion: { image in
            if let selected {
                pending.append(PendingTake(press: press, image: image, reference: selected, date: date, matched: wasMatched))
                savePending()
            } else {
                isScanning = true
                scene = image
            }
        }
    }

    private func savePending() {
        while let take = pending.first {
            guard save(take) else { return }
            pending.removeFirst()
        }
        saveFailed = false
    }

    private func save(_ take: PendingTake) -> Bool {
        do {
            let shot = try shoots.add(photo: take.image, reference: take.reference.image,
                                      referenceID: take.reference.id, createdAt: take.date, pair: take.reference.pair,
                                      board: board.flatMap { $0.has(take.reference.id) ? $0.id : nil })
            if reduceMotion {
                withAnimation(.easeOut(duration: 0.15)) { pile.insert(shot, at: 0) }
            } else {
                pile.insert(shot, at: 0)
                if dropping?.press == take.press { dropping?.shot = shot.id }
                if dropping?.shot != nil, dropping?.hasLanded == true { dropping = nil }
            }
            matchedPoseID = take.matched ? take.reference.id : nil
            if take.reference.id == pose?.id { roundPhotos += 1 }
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
                PhotoLibrarySaver.save(take.image) { success in if !success { photosFailed = true } }
            }
            return true
        } catch {
            saveFailed = true
            dropping = nil
            return false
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
        for case let pose? in board?.poses.map(sharing.pose) ?? [] {
            if let photo = sharing.image(for: pose.id) { candidates.append(SceneCandidate(id: pose.id, image: photo.resized(maxDimension: 320))) }
        }
        let result = await ReferenceSearch.sceneMatches(for: image, inspiration: candidates, limit: .max)
        guard !Task.isCancelled else { return }
        matches = result.filter { $0.score >= 0.22 }
        isScanning = false
    }
}

private struct ThirdsGrid: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            for third: CGFloat in [1.0 / 3, 2.0 / 3] {
                path.move(to: CGPoint(x: rect.width * third, y: 0))
                path.addLine(to: CGPoint(x: rect.width * third, y: rect.height))
                path.move(to: CGPoint(x: 0, y: rect.height * third))
                path.addLine(to: CGPoint(x: rect.width, y: rect.height * third))
            }
        }
    }
}

private struct FocusReticle: View {
    let point: CGPoint
    let stops: CGFloat
    let size: CGSize

    var body: some View {
        let x = min(max(point.x, 50), size.width - 50), y = min(max(point.y, 60), size.height - 60)
        ZStack {
            RoundedRectangle(cornerRadius: 14).strokeBorder(.white, lineWidth: 2)
                .frame(width: 88, height: 88)
                .position(x: x, y: y)
            VStack(spacing: 6) {
                Capsule().frame(width: 2, height: 46 - stops * 20)
                Icon(name: "sun", size: 20).frame(height: 16)
                Capsule().frame(width: 2, height: 46 + stops * 20)
            }
            .frame(width: 24, height: 120)
            .position(x: x + (x + 80 > size.width ? -64 : 64), y: y)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.6), radius: 1, y: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum PhotoLibrarySaver {
    static func save(_ image: UIImage, completion: @escaping (Bool) -> Void) {
        add({ PHAssetChangeRequest.creationRequestForAsset(from: image) }, completion: completion)
    }

    /// Keeps the file as it is, so a sticker stays see-through.
    static func save(_ data: Data, completion: @escaping (Bool) -> Void) {
        add({ PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil) }, completion: completion)
    }

    private static func add(_ request: @escaping () -> Void, completion: @escaping (Bool) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            PHPhotoLibrary.shared().performChanges(request) { success, _ in
                DispatchQueue.main.async { completion(success) }
            }
        }
    }
}
