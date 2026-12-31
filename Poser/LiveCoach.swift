import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Vision
import simd

/// User placement in normalized live-frame coordinates, after reference fitting.
struct PoseGuidePlacement: Equatable {
    var scale: CGFloat = 1
    var offset: CGSize = .zero
    static let identity = PoseGuidePlacement()

    func applying(to points: [CGPoint]) -> [CGPoint] {
        guard let bounds = FrameMapping.boundingBox(of: points) else { return points }
        return points.map {
            CGPoint(x: bounds.midX + ($0.x - bounds.midX) * scale + offset.width,
                    y: bounds.midY + ($0.y - bounds.midY) * scale + offset.height)
        }
    }

    func applying(to bounds: CGRect) -> CGRect {
        CGRect(x: bounds.midX + offset.width - bounds.width * scale / 2,
               y: bounds.midY + offset.height - bounds.height * scale / 2,
               width: bounds.width * scale, height: bounds.height * scale)
    }

    func constrained(baseBounds: CGRect, visibleBounds: CGRect) -> PoseGuidePlacement {
        let safeScale = scale.isFinite ? min(2.5, max(0.5, scale)) : 1
        let x = offset.width.isFinite ? baseBounds.midX + offset.width : baseBounds.midX
        let y = offset.height.isFinite ? baseBounds.midY + offset.height : baseBounds.midY
        return PoseGuidePlacement(scale: safeScale, offset: CGSize(
            width: min(visibleBounds.maxX, max(visibleBounds.minX, x)) - baseBounds.midX,
            height: min(visibleBounds.maxY, max(visibleBounds.minY, y)) - baseBounds.midY))
    }
}

/// Magnetic alignment uses preview-sized thresholds, independent of camera cropping.
enum PoseGuideSnapping {
    struct Lines: Equatable {
        var vertical: CGFloat?
        var horizontal: CGFloat?
    }
    struct Result {
        var placement: PoseGuidePlacement
        var lines: Lines
    }

    static func snap(_ placement: PoseGuidePlacement, base: CGRect, viewport: CGRect,
                     threshold: CGSize, retaining previous: Lines = Lines()) -> Result {
        let box = placement.applying(to: base)
        func alignment(minimum: CGFloat, middle: CGFloat, maximum: CGFloat,
                       low: CGFloat, center: CGFloat, high: CGFloat,
                       threshold: CGFloat, previous: CGFloat?) -> (delta: CGFloat, line: CGFloat)? {
            var candidates = [(delta: center - middle, line: center)]
            if maximum - minimum <= high - low {
                candidates += [(low - minimum, low), (high - maximum, high)]
            }
            // A wider release zone prevents flickering when a finger pauses at a guide.
            if let previous, let retained = candidates.first(where: { $0.line == previous }),
               abs(retained.delta) <= threshold * 1.7 { return retained }
            return candidates.filter { abs($0.delta) <= threshold }
                .min { abs($0.delta) < abs($1.delta) }
        }
        let x = alignment(minimum: box.minX, middle: box.midX, maximum: box.maxX,
                          low: viewport.minX, center: viewport.midX, high: viewport.maxX,
                          threshold: threshold.width, previous: previous.vertical)
        let y = alignment(minimum: box.minY, middle: box.midY, maximum: box.maxY,
                          low: viewport.minY, center: viewport.midY, high: viewport.maxY,
                          threshold: threshold.height, previous: previous.horizontal)
        var result = placement
        result.offset.width += x?.delta ?? 0
        result.offset.height += y?.delta ?? 0
        return Result(placement: result, lines: Lines(vertical: x?.line, horizontal: y?.line))
    }
}

/// What the live camera currently sees, in the same terms as `ShotSpec`.
struct LiveReading: Codable {
    /// Width divided by height after applying the video orientation.
    var frameAspect: CGFloat?
    var distanceMeters: Double?
    /// Normalized to the live frame, top-left origin.
    var subjectBox: CGRect?
    /// `subjectBox` is only a face, so it says nothing about how a body is framed.
    var isFaceOnly = false
    var pose: PoseSkeleton?
    /// What Vision sees, by the names of `body` if there is one.
    var joints: [PoseJoint: CGPoint] = [:]
    /// See `Body3D.disputed`. From the last full look.
    var disputed: Set<PoseJoint> = []
    /// Joints of `body` that Vision sees in the same place. From the last full look.
    var confirmed: Set<PoseJoint> = []
    /// Ankles that neither Vision nor their outline shows. From the last full look.
    var hiddenAnkles: Set<PoseJoint> = []
    /// See `HandReader.hands`. Nil before the first full look.
    var hands: [PoseJoint: CGPoint]?
    /// Wrists whose hand shows nowhere, even up close. From the last full look.
    var hiddenHands: Set<PoseJoint>?
    var silhouette: [CGPoint] = []
    /// The whole body in 3D, including joints Vision missed.
    var body: Body3D?
    /// The same person read by the big model, see `HeldBody`. It judges the pose, while `body` follows them and frames the shot.
    var closeBody: Body3D?
    /// Which look `closeBody` is from. Nil when they moved since, until the next one.
    var closeLook: Int?
    /// A first look is pending, or the last one no longer represents this pose.
    var awaitingLook: Bool?
    /// See `FaceLight.stops`.
    var faceLight: Double?
    var light: PhotoLight?
    var faceTurn: FaceTurn?
    /// How bright the place really is, before the camera's exposure evens it out: about 0 in a dim room and 9 in the sun.
    var sceneBrightness: Double?
    /// See `ShotSpec.torsoJoints`.
    var torsoJoints: [PoseJoint: CGPoint] = [:]

    /// Whether this is another person than in `last`, the reading right before it. Even someone right next to them is further
    /// away than one person moves in between.
    func isSomeoneElse(than last: LiveReading?) -> Bool {
        guard let body, let old = last?.body, let frameAspect else { return true }
        return old.miss(body, aspect: frameAspect) > 0.15
    }
}

/// How the camera frames the shot by itself, so people only hear about what it can't fix.
/// It enlarges and slides the picture within what the lens sees. Both the finder and the saved photo use it.
struct AutoFrame: Codable, Equatable {
    /// How much closer the picture may get. More than this and walking closer looks better.
    static let maxScale: CGFloat = 1.35

    var scale: CGFloat = 1
    var offset = CGPoint.zero

    /// From the camera's whole frame to where it shows. Both are normalized with a top-left origin.
    func shown(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * scale + offset.x, y: point.y * scale + offset.y)
    }

    func shown(_ rect: CGRect) -> CGRect {
        CGRect(origin: shown(rect.origin), size: CGSize(width: rect.width * scale, height: rect.height * scale))
    }

    /// The part of the camera's frame that fills `region`.
    func source(of region: CGRect) -> CGRect {
        CGRect(x: (region.minX - offset.x) / scale, y: (region.minY - offset.y) / scale, width: region.width / scale, height: region.height / scale)
    }

    func shown(_ reading: LiveReading) -> LiveReading {
        var copy = reading
        copy.subjectBox = reading.subjectBox.map(shown)
        copy.joints = reading.joints.mapValues(shown)
        copy.torsoJoints = reading.torsoJoints.mapValues(shown)
        copy.hands = reading.hands?.mapValues(shown)
        copy.silhouette = reading.silhouette.map(shown)
        copy.body = reading.body?.moved(by: shown)
        copy.closeBody = reading.closeBody?.moved(by: shown)
        return copy
    }

    /// Part of the way to `other`, so the picture glides.
    func eased(to other: AutoFrame, by amount: CGFloat) -> AutoFrame {
        AutoFrame(scale: scale + (other.scale - scale) * amount,
                  offset: CGPoint(x: offset.x + (other.offset.x - offset.x) * amount, y: offset.y + (other.offset.y - offset.y) * amount))
    }
}

/// Chooses whom to follow when Vision finds several people. The photo's places and sizes
/// start the selection; proximity to the previous frame prevents score hopping.
enum LiveSubjectSelector {
    /// Someone in the middle who fills the frame, for when there is no reference to go by.
    static let anywhere = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// Someone else for each of `targets`, which are the places of the people in the photo. With several of them,
    /// nil for one who isn't there, so a passerby doesn't take their place.
    /// `others` is where everyone else was. `tapped` is where someone touched the picture. Whoever is there wins, next to whoever fits them best.
    static func select(boxes: [CGRect], targets: [CGRect], previousBoxes: [CGRect?], others: [CGRect] = [], tapped: CGPoint? = nil) -> [Int?] {
        let people = people(in: boxes)
        // With some room, because joints leave out hair and hands.
        let wanted = tapped.flatMap { tapped in
            people.filter { boxes[$0].insetBy(dx: -0.04, dy: -0.06).contains(tapped) }
                .min { abs(boxes[$0].midX - tapped.x) < abs(boxes[$1].midX - tapped.x) }
        }
        let previousBoxes = wanted == nil ? previousBoxes : targets.map { _ in nil }
        // Someone who was just there can't be far.
        let missing = previousBoxes.map { targets.count == 1 ? .infinity : $0 == nil ? 1 : 0.4 as CGFloat }
        var best = (choice: [Int?](repeating: nil, count: targets.count), cost: CGFloat.infinity)
        func search(_ choice: [Int?]) {
            guard choice.count == targets.count else {
                for person in people where !choice.contains(person) { search(choice + [person]) }
                return search(choice + [nil])
            }
            guard wanted == nil || choice.contains(wanted) else { return }
            let cost = zip(choice, missing).reduce(cost(choice.map { $0.map { boxes[$0] } }, targets: targets, previousBoxes: previousBoxes, others: others)) {
                $1.0 == nil ? $0 + $1.1 : $0
            }
            if cost < best.cost { best = (choice, cost) }
        }
        search([])
        return best.choice
    }

    private static func people(in boxes: [CGRect]) -> [Int] {
        boxes.indices.filter { index in
            let box = boxes[index]
            return box.width > 0.03 && box.height > 0.06 && box.midX.isFinite && box.midY.isFinite
        }
    }

    /// How far apart two boxes are, in place and size.
    static func distance(_ first: CGRect, _ second: CGRect) -> CGFloat {
        hypot(first.midX - second.midX, first.midY - second.midY) * 3 + abs(first.height - second.height)
    }

    private static func cost(_ boxes: [CGRect?], targets: [CGRect], previousBoxes: [CGRect?], others: [CGRect]) -> CGFloat {
        let found = boxes.indices.filter { boxes[$0] != nil }, new = found.filter { previousBoxes[$0] == nil }
        func offset(_ index: Int) -> CGFloat { boxes[index]!.midX - targets[index].midX }
        func size(_ index: Int) -> CGFloat { log2(boxes[index]!.height / max(targets[index].height, 0.06)) }
        var total: CGFloat = 0
        for index in found {
            guard let previous = previousBoxes[index], let box = boxes[index] else { continue }
            let movement = distance(previous, box), prominence = min(box.width * box.height, 1)
            // Whoever stands where a stranger was is that stranger.
            if others.contains(where: { distance($0, box) < movement }) { return .infinity }
            total += movement + abs(offset(index)) * 0.3 - prominence * 0.1
        }
        // Someone half as big as in the photo is as unlikely as someone half a frame away.
        if !found.isEmpty, new.count == found.count {
            total += abs(found.map(offset).reduce(0, +)) / CGFloat(found.count) + abs(found.map(size).reduce(0, +)) / CGFloat(found.count) * 0.5
        }
        // What everyone shares is up to the phone. Next to each other they already look like the photo, wherever it points.
        for (place, first) in found.enumerated() {
            for second in found.dropFirst(place + 1) {
                let sizes = abs(size(first) - size(second))
                // Half as big next to the other one is someone in the background.
                if sizes > 1.1 { return .infinity }
                if new.contains(first) || new.contains(second) { total += abs(offset(first) - offset(second)) + sizes * 0.5 }
            }
        }
        return total
    }
}

/// The big body model's last reading. It holds until the small model, which follows every frame, says they moved.
/// On two recorded shoots that was as accurate as looking every second, with less than half the looks.
struct HeldBody {
    private static let movedDegrees = 30.0
    /// The small model jumps now and then, so a single frame isn't a move.
    private static let movedFrames = 3
    private static let longestHold: TimeInterval = 5
    /// Someone told to turn is far past the target by the time of the next look, so clear turns are followed right away.
    private static let turnedDegrees = 15.0
    /// The limbs they were asked to move, by any of their joints. Only these are followed: on real shoots that put a limb that moved
    /// 13° off instead of 41°, but one that stayed 6° off instead of 2°.
    var asked: [PoseJoint] = [] { didSet { followed.formUnion(asked) } }
    /// Everything asked for since the look. Letting go with the tip would put the limb back where it was.
    private var followed: Set<PoseJoint> = []
    private var look: (big: Body3D, small: Body3D, time: Date)?
    private var lastSeen = Date.distantPast
    private var firstSeen = Date.distantPast
    private var framesMoved = 0
    private(set) var number = 0

    /// False when the big model picked someone else who is in the way, or misread a frame from before the phone was up. Goes both ways,
    /// because next to a body twice as big any gap looks small.
    static func agree(_ big: Body3D, _ small: Body3D, aspect: CGFloat) -> Bool {
        max(big.miss(small, aspect: aspect), small.miss(big, aspect: aspect)) < 0.3
    }

    /// `small` is the other model's reading of the same frame.
    mutating func hold(_ big: Body3D, small: Body3D, now: Date) {
        look = (big, small, now)
        followed = Set(asked)
        framesMoved = 0
        number += 1
    }

    /// Returns whether it is time for another look.
    mutating func add(to reading: inout LiveReading, now: Date) -> Bool {
        guard let body = reading.body, let aspect = reading.frameAspect else { return false }
        if now.timeIntervalSince(lastSeen) > 2 {
            look = nil
            firstSeen = now
        }
        lastSeen = now
        // If refreshes keep failing, fall back instead of coaching an old pose indefinitely.
        guard let look, now.timeIntervalSince(look.time) < 2 * Self.longestHold else {
            reading.awaitingLook = now.timeIntervalSince(firstSeen) < Self.longestHold
            return true
        }
        let before = BodyShape(look.small, aspect: aspect), after = BodyShape(body, aspect: aspect)
        func clear(_ degrees: Double) -> Double { abs(degrees) > Self.turnedDegrees ? degrees : 0 }
        func change(_ angle: (BodyShape) -> Double?) -> Double { angle(before).flatMap { old in angle(after).map { clear(LiveCoach.angleDifference($0, old)) } } ?? 0 }
        // The head on its own, because people turn and keep looking at the camera.
        let turn = change(\.yawDegrees), headTurn = change(\.headYawDegrees), tip = change(\.tipDegrees)
        func follow(_ old: Body3D) -> Body3D { old.turned(by: turn, head: headTurn, tipped: tip, aspect: aspect) }
        let turned = follow(look.small), still = BodyShape(turned, aspect: aspect)
        let limbs = PoseMatcher.limbs.filter { !Set([$0.root, $0.bend, $0.end]).isDisjoint(with: followed) }
        let big = limbs.reduce(follow(look.big)) { body, limb in
            func way(_ from: PoseJoint, _ to: PoseJoint) -> simd_quatf? {
                let (old, new) = (still.line(from, to), after.line(from, to))
                guard after.shown.isSuperset(of: [from, to]), min(simd_length(old), simd_length(new)) > 0.01,
                      BodyShape.degrees(old, new) > Self.turnedDegrees else { return nil }
                return simd_quatf(from: simd_normalize(old), to: simd_normalize(new))
            }
            return body.bent([limb.root, limb.bend, limb.end], by: [way(limb.root, limb.bend), way(limb.bend, limb.end)], aspect: aspect)
        }
        let hasMoved = max(PoseMatcher.movement(from: before, to: after), abs(turn), abs(tip)) > Self.movedDegrees
        framesMoved = hasMoved ? framesMoved + 1 : 0
        let isOld = framesMoved >= Self.movedFrames, fit = turned.fit(onto: body)
        reading.closeBody = big.moved { CGPoint(x: $0.x * fit.scale + fit.offset.width, y: $0.y * fit.scale + fit.offset.height) }
        reading.closeLook = isOld ? nil : number
        reading.awaitingLook = isOld
        return isOld || now.timeIntervalSince(look.time) > Self.longestHold
    }
}

/// Runs the big body model next to the live camera, only when `HeldBody` needs it. Every second was too much for the phone:
/// after 7 minutes it was hot and each look took up to twice as long.
final class CloseLooker {
    private let queue = DispatchQueue(label: "poser.closelook", qos: .userInitiated)
    private let lock = NSLock()
    /// Only used on `queue`.
    private var models: BodyReader.Large?
    /// By person, in the order of the readings.
    private var held: [HeldBody] = []
    private var wantsSecond: Set<Int> = []
    private var generation = 0
    private var isOn = false, isBusy = false
    private var last = (ended: Date.distantPast, seconds: 0.0)
    /// How long each look took and what both models saw. Set it before `start`.
    var onLook: ((_ seconds: Double, _ big: Body3D?, _ small: Body3D) -> Void)?

    func start() { lock.withLock { isOn = true } }

    func resetSubject() {
        lock.withLock {
            generation += 1
            held = []
            wantsSecond = []
        }
    }

    /// Lets go of the model, which is too big to keep around without the camera.
    func stop() {
        lock.withLock { isOn = false }
        resetSubject()
        queue.async { self.models = nil }
    }

    /// Asks for another look at a pose that matched in look `number`, even when nobody moved.
    func lookAgain(after number: Int, person: Int = 0) {
        lock.withLock { if !isBusy, held.indices.contains(person), held[person].number == number { wantsSecond.insert(person) } }
    }

    /// The limbs someone alone was asked to move, see `HeldBody.asked`.
    func follow(_ limbs: [PoseJoint]) {
        lock.withLock { if !held.isEmpty { held[0].asked = limbs } }
    }

    /// Call with every frame that was read. `image` is upright. Everyone who is due is read from the same frame.
    func refine(_ readings: [LiveReading], in image: CIImage, now: Date = Date()) -> [LiveReading] {
        var readings = readings
        let request: (people: [(index: Int, small: Body3D)], generation: Int)? = lock.withLock {
            guard isOn, ProcessInfo.processInfo.thermalState != .critical else { return nil }
            while held.count < readings.count { held.append(HeldBody()) }
            let due = readings.indices.filter { held[$0].add(to: &readings[$0], now: now) || wantsSecond.contains($0) }
            // At most a third of the time, so a slow or hot phone looks less often.
            guard !isBusy, !due.isEmpty, now.timeIntervalSince(last.ended) > max(wantsSecond.isEmpty ? 0.7 : 0, last.seconds * 2) else { return nil }
            let people = due.compactMap { index in readings[index].body.map { (index, $0) } }
            guard !people.isEmpty else { return nil }
            isBusy = true
            wantsSecond = []
            return (people, generation)
        }
        guard let request else { return readings }
        let everyone = readings.map(\.body)
        queue.async { [self] in
            if models == nil { models = BodyReader.Large() }
            guard let models else { return lock.withLock { (isOn, isBusy) = (false, false) } }
            let aspect = image.extent.width / image.extent.height, start = Date()
            for (index, small) in request.people {
                let start = Date(), big = BodyReader.closely(image, person: small.box(aspect: aspect), with: models)
                let others = everyone.indices.filter { $0 != index }.compactMap { everyone[$0] }
                lock.withLock {
                    if isOn, generation == request.generation, let big, HeldBody.agree(big, small, aspect: aspect),
                       others.allSatisfy({ big.miss(small, aspect: aspect) < big.miss($0, aspect: aspect) }) {
                        held[index].hold(big, small: small, now: now)
                    }
                }
                onLook?(Date().timeIntervalSince(start), big, small)
            }
            lock.withLock {
                last = (Date(), Date().timeIntervalSince(start))
                isBusy = false
            }
        }
        return readings
    }
}

final class LiveFrameAnalyzer {
    #if DEBUG
    private static let failureReportLock = NSLock()
    private static var lastFailureReport: String?
    #endif
    let subjectHeightMeters: Double
    let minimumInterval: TimeInterval
    /// How long to follow the body alone before Vision checks again who is there, their outline and the light.
    let lookInterval: TimeInterval
    private var lastRun = Date.distantPast
    private var lastLook = Date.distantPast
    /// By person, in the order of the targets.
    private var last: [LiveReading] = []
    /// Where each of them was. One of several keeps their place for a moment when Vision misses them.
    private var places: [(box: CGRect, time: Date)?] = []
    /// Where everyone else was at the last full look.
    private var others: [CGRect] = []
    /// Where someone touched the picture, until the next full look picks whoever is there.
    var tapped: CGPoint?
    /// Whether the last frame followed a tap to another person.
    private(set) var didSwitch = false

    init(subjectHeightMeters: Double = ShotSpecEstimator.defaultSubjectHeight, minimumInterval: TimeInterval = 0.1,
         lookInterval: TimeInterval = 1) {
        self.subjectHeightMeters = subjectHeightMeters
        self.minimumInterval = minimumInterval
        self.lookInterval = lookInterval
    }

    /// Returns nil when throttled. Enable `isCameraIntrinsicMatrixDeliveryEnabled` on the video
    /// connection so distances use the real lens instead of an assumed one. References are taken to be
    /// unzoomed, so a zoomed frame is measured as if it were too: filling the frame alike counts as equally far.
    /// Follows someone for each of `targets`, see `readings`.
    func analyze(_ sampleBuffer: CMSampleBuffer, targets: [CGRect], isZoomed: Bool = false,
                 orientation: CGImagePropertyOrientation = .right, now: Date = Date()) -> [LiveReading]? {
        didSwitch = false
        let thermal = ProcessInfo.processInfo.thermalState
        let pause = thermal == .serious || thermal == .critical ? max(minimumInterval, 0.3) : minimumInterval
        guard now.timeIntervalSince(lastRun) >= pause, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return nil }
        let image = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
        if tapped == nil, now.timeIntervalSince(lastLook) < lookInterval, let next = Self.follow(last, in: image) {
            lastRun = now
            remember(next, now: now)
            return next
        }
        // Looking for someone takes a few times longer than following them.
        guard now.timeIntervalSince(lastRun) >= (last.isEmpty || last.contains { $0.body == nil } ? max(pause, 0.25) : pause) else { return nil }
        lastRun = now
        lastLook = now

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let frameSize = orientation.swapsDimensions ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let delivered = CMGetAttachment(sampleBuffer, key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix,
                                        attachmentModeOut: nil) as? Data
        let focalPixels = (isZoomed ? nil : delivered.flatMap(LensModel.focalPixels(fromIntrinsics:)))
            ?? LensModel.focalLengthPixels(imageSize: frameSize, equivalentMM: LensModel.phoneMainEquivalentMM)
        let intrinsics = LensModel.intrinsicsData(width: width, height: height, focalPixels: focalPixels)
        // Keep the sample buffer's camera metadata when the device supplies it. Vision can use
        // the delivered intrinsics and any depth attachment directly.
        let options: [VNImageOption: Any] = delivered == nil ? [.cameraIntrinsics: intrinsics as CFData] : [:]
        let handler = VNImageRequestHandler(cmSampleBuffer: sampleBuffer, orientation: orientation, options: options)
        // Next to a face, every body looks like it belongs to someone else.
        let strangers = last.allSatisfy { $0.body != nil } ? others : []
        var (readings, others) = Self.readings(using: handler, image: image, frameSize: frameSize, focalPixels: focalPixels,
                                               subjectHeightMeters: subjectHeightMeters, targets: targets,
                                               previousBoxes: targets.indices.map { places.indices.contains($0) ? places[$0]?.box : nil },
                                               others: strangers, tapped: tapped)
        self.others = others
        didSwitch = tapped != nil && readings.indices.contains { readings[$0].isSomeoneElse(than: last.indices.contains($0) ? last[$0] : nil) }
        tapped = nil
        let brightness = (CMGetAttachment(sampleBuffer, key: kCGImagePropertyExifDictionary, attachmentModeOut: nil) as? [CFString: Any])?[
            kCGImagePropertyExifBrightnessValue] as? Double
        for index in readings.indices {
            Self.measureLight(in: image, using: handler, for: &readings[index])
            readings[index].sceneBrightness = brightness
        }
        remember(readings, now: now)
        return readings
    }

    private func remember(_ readings: [LiveReading], now: Date) {
        last = readings
        places = readings.indices.map { index in
            let old = places.indices.contains(index) ? places[index] : nil
            // An outline can include whoever stands behind them, so the body says where they are.
            let box = readings[index].body.flatMap { body in readings[index].frameAspect.map { body.boxInFrame(aspect: $0) } } ?? readings[index].subjectBox
            return box.map { ($0, now) } ?? old.flatMap { readings.count > 1 && now.timeIntervalSince($0.time) < 1 ? $0 : nil }
        }
    }

    /// The next frame from the bodies alone. Nil when someone is missing, or two bodies ended up on one person.
    private static func follow(_ last: [LiveReading], in image: CIImage) -> [LiveReading]? {
        guard !last.isEmpty else { return nil }
        var next: [LiveReading] = []
        for reading in last {
            guard let reading = follow(reading, in: image), let body = reading.body,
                  !next.contains(where: { $0.body?.isSamePerson(as: body, aspect: image.extent.width / image.extent.height) ?? false }) else { return nil }
            next.append(reading)
        }
        return next
    }

    /// The next frame's reading from the body alone. Nil when it no longer looks like the same person.
    static func follow(_ last: LiveReading, in image: CIImage) -> LiveReading? {
        let aspect = image.extent.width / image.extent.height
        guard let body = last.body, let next = BodyReader.quickly(image, person: body.box(aspect: aspect)),
              next.miss(body, aspect: aspect) < 0.2, !next.visible.isEmpty else { return nil }
        var reading = last
        reading.body = next
        // They move with their wrists until the next full look.
        reading.hands = last.hands?.reduce(into: [:]) {
            let from = body.points[$1.key]!, to = next.points[$1.key]!
            $0[$1.key] = CGPoint(x: $1.value.x + to.x - from.x, y: $1.value.y + to.y - from.y)
        }
        reading.subjectBox = last.subjectBox?.offsetBy(dx: next.head.x - body.head.x, dy: next.head.y - body.head.y)
        return reading
    }

    /// `image` is the frame the handler reads, already upright.
    static func measureLight(in image: CIImage, using handler: VNImageRequestHandler, for reading: inout LiveReading) {
        guard let subjectBox = reading.subjectBox else { return }
        reading.light = PhotoLight.measure(image, outline: reading.silhouette, subjectBox: subjectBox)
        let request = VNDetectFaceRectanglesRequest()
        try? handler.perform([request])
        let faces = (request.results ?? []).map {
            (box: CGRect(x: $0.boundingBox.minX, y: 1 - $0.boundingBox.maxY,
                         width: $0.boundingBox.width, height: $0.boundingBox.height), turn: FaceTurn($0))
        }
        // Joint boxes can stop at the nose, so match on the center with some room above.
        let person = subjectBox.insetBy(dx: -0.03, dy: -0.05)
        guard let face = faces.filter({
            FaceLight.belongs($0.box, outline: reading.silhouette, personBox: person)
        })
            .max(by: { $0.box.width < $1.box.width }) else { return }
        reading.faceLight = FaceLight.stops(in: image, faceBox: face.box)
        reading.faceTurn = face.turn
    }

    /// `image` is the frame the handler reads, already upright.
    static func reading(using handler: VNImageRequestHandler, image: CIImage, frameSize: CGSize, focalPixels: Double,
                        subjectHeightMeters: Double, target: CGRect = LiveSubjectSelector.anywhere,
                        previousSubjectBox: CGRect? = nil, tapped: CGPoint? = nil) -> LiveReading {
        readings(using: handler, image: image, frameSize: frameSize, focalPixels: focalPixels, subjectHeightMeters: subjectHeightMeters,
                 targets: [target], previousBoxes: [previousSubjectBox], tapped: tapped).people[0]
    }

    /// One person for each of `targets`, which are the places of the people in the photo. Empty for one who isn't there.
    /// `others` is where everyone else is, for the next look.
    static func readings(using handler: VNImageRequestHandler, image: CIImage, frameSize: CGSize, focalPixels: Double,
                         subjectHeightMeters: Double, targets: [CGRect], previousBoxes: [CGRect?], others: [CGRect] = [],
                         tapped: CGPoint? = nil) -> (people: [LiveReading], others: [CGRect]) {
        let pose2D = VNDetectHumanBodyPoseRequest()
        let failure = VisionRunner.perform(pose2D, on: handler)
        #if DEBUG
        let report = failure ?? ""
        let shouldLog: Bool = {
            failureReportLock.lock()
            defer { failureReportLock.unlock() }
            guard report != lastFailureReport else { return false }
            lastFailureReport = report
            return true
        }()
        if shouldLog {
            print(report.isEmpty ? "[LiveCoach] Vision requests ok" : "[LiveCoach] Vision failed: \(report)")
        }
        #endif

        let isAlone = targets.count == 1, aspect = frameSize.width / max(frameSize.height, 1)
        let observations = pose2D.results ?? [], everyone = observations.map(Pose2DReader.points)
        let boxes = everyone.map { Pose2DReader.box($0) ?? .null }
        let chosen = LiveSubjectSelector.select(boxes: boxes, targets: targets, previousBoxes: previousBoxes, others: others, tapped: tapped)
        // Vision sometimes finds one person twice.
        let strangers = boxes.indices.filter { index in
            !boxes[index].isNull && !chosen.contains { $0.map { LiveSubjectSelector.distance(boxes[$0], boxes[index]) < 0.1 } ?? false }
        }.map { boxes[$0] }
        let seen = chosen.map { $0.map { everyone[$0] } ?? [:] }
        var readings = targets.indices.map { index in
            var reading = LiveReading(frameAspect: aspect)
            reading.subjectBox = Pose2DReader.box(seen[index])
            reading.joints = seen[index]
            reading.torsoJoints = Pose2DReader.torso(seen[index])
            reading.pose = chosen[index].flatMap { PoseSkeleton.detected(from: observations[$0], aspect: aspect) }
            return reading
        }
        // Joints are often missing when someone is seated, turned away, or close up. Their outline still
        // works, but segmentation also finds "people" in bedding and blur, so something else must agree.
        var hints = seen.map { Array($0.values) }, places = readings.map(\.subjectBox)
        let unsure = readings.indices.filter { readings[$0].pose == nil }
        if !unsure.isEmpty {
            let faces = VNDetectFaceRectanglesRequest()
            let upperBodies = VNDetectHumanRectanglesRequest()
            let fullBodies = VNDetectHumanRectanglesRequest()
            fullBodies.upperBodyOnly = false
            try? handler.perform([faces, upperBodies, fullBodies])
            var found: [Int: CGRect] = [:]
            for request in [faces, fullBodies, upperBodies] as [VNImageBasedRequest] {
                let open = unsure.filter { found[$0] == nil }
                guard !open.isEmpty else { break }
                // Whoever was already found isn't the missing one.
                let taken = readings.indices.filter { !open.contains($0) }
                let boxes = (request.results as? [VNDetectedObjectObservation] ?? []).filter { $0.confidence > 0.5 }.map {
                    CGRect(x: $0.boundingBox.minX, y: 1 - $0.boundingBox.maxY,
                           width: $0.boundingBox.width, height: $0.boundingBox.height)
                }.filter { box in
                    !taken.contains { index in
                        if request === faces, let nose = seen[index][.nose] { return box.contains(nose) }
                        guard let place = places[index] else { return false }
                        let shared = place.intersection(box)
                        return shared.width * shared.height > 0.7 * min(place.width * place.height, box.width * box.height)
                    }
                }
                // They stay where they are, so the missing one has to fit next to them.
                let choice = LiveSubjectSelector.select(boxes: boxes + taken.compactMap { places[$0] }, targets: targets,
                                                        previousBoxes: targets.indices.map { open.contains($0) ? previousBoxes[$0] : places[$0] },
                                                        others: others, tapped: tapped)
                for index in open {
                    guard let box = choice[index].flatMap({ boxes.indices.contains($0) ? boxes[$0] : nil }) else { continue }
                    found[index] = box
                    if chosen[index] == nil {
                        readings[index].subjectBox = request === faces ? box : nil
                        places[index] = box
                        hints[index] = [CGPoint(x: box.midX, y: box.midY)]
                    }
                }
            }
            for index in unsure where found[index] == nil {
                (readings[index].subjectBox, readings[index].torsoJoints, places[index]) = (nil, [:], nil)
            }
        }
        let present = readings.indices.filter { places[$0] != nil }
        guard !present.isEmpty else { return (readings, strangers) }

        let segmentation = VNGeneratePersonSegmentationRequest()
        segmentation.qualityLevel = .balanced
        segmentation.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try? handler.perform([segmentation])
        lazy var outlines: [[CGPoint]] = {
            let instances = VNGeneratePersonInstanceMaskRequest()
            try? handler.perform([instances])
            return instances.results?.first.map(ShotSpecEstimator.instanceOutlines) ?? []
        }()
        for index in present {
            let isDetected = chosen[index] != nil, hint = hints[index]
            let combined = !isAlone ? [] : segmentation.results?.first.map {
                ShotSpecEstimator.silhouettePoints(mask: $0.pixelBuffer, personBox: isDetected ? readings[index].subjectBox : nil)
            } ?? []
            if observations.count == 1, ShotSpecEstimator.jointsInside(combined, hint) * 5 >= hint.count * 4 {
                readings[index].silhouette = combined
            } else {
                // The combined mask can join the subject to someone else, or miss part of them.
                readings[index].silhouette = ShotSpecEstimator.bestSilhouette(combined: combined, people: outlines, joints: hint, jointsAreSubject: true)
            }
            // Around two people who touch, an outline says nothing about either.
            if everyone.indices.contains(where: { $0 != chosen[index] && ShotSpecEstimator.jointsInside(readings[index].silhouette, Array(everyone[$0].values)) * 2 > everyone[$0].count }) {
                readings[index].silhouette = []
            }
            // Both framing boxes now describe the visible outline when it is available.
            // Joint boxes omit hair, clothes, and hands outside the detected skeleton.
            let outlineBox = FrameMapping.boundingBox(of: readings[index].silhouette)
            readings[index].isFaceOnly = !isDetected && outlineBox == nil && readings[index].subjectBox != nil
            readings[index].subjectBox = outlineBox ?? readings[index].subjectBox
            if let span = Pose2DReader.noseToAnkle(seen[index]) {
                readings[index].distanceMeters = BodyFrameGeometry.pinholeDistance(
                    focalPixels: focalPixels, subjectHeightMeters: subjectHeightMeters,
                    visibleFraction: Pose2DReader.noseToAnkleFraction, spanPixels: Double(span * frameSize.height))
            }
            // A face alone is too little to read a body from. Next to someone else, joints say best who is meant.
            guard !readings[index].isFaceOnly,
                  let person = isAlone && outlineBox != nil ? outlineBox : places[index].map({ $0.insetBy(dx: -$0.width * 0.1, dy: -$0.height * 0.05) }),
                  let body = BodyReader.quicklySettled(image, person: person),
                  seen[index].count < 3 || body.named(like: seen[index], aspect: aspect).miss(seen[index], aspect: aspect) < 0.3 else { continue }
            readings[index].body = body
        }
        // One of two people who hug can still be read twice. It is whoever the joints fit best.
        for first in present {
            for second in present where second > first {
                guard let a = readings[first].body, let b = readings[second].body, a.isSamePerson(as: b, aspect: aspect) else { continue }
                func miss(_ index: Int, _ body: Body3D) -> CGFloat { body.named(like: seen[index], aspect: aspect).miss(seen[index], aspect: aspect) }
                readings[miss(first, a) > miss(second, b) ? first : second].body = nil
            }
        }
        let read = present.filter { readings[$0].body != nil }
        for (index, hands) in zip(read, HandReader.hands(of: read.map { readings[$0].body! }, aspect: aspect, using: handler)) {
            let body = readings[index].body!, joints = body.matched(seen[index], aspect: aspect)
            readings[index].joints = joints
            readings[index].disputed = body.disputed(by: joints, aspect: aspect)
            readings[index].confirmed = Set(joints.keys).subtracting(readings[index].disputed)
            readings[index].hands = hands
            readings[index].hiddenHands = Set([PoseJoint.leftWrist, .rightWrist].filter {
                hands[$0] == nil && joints[$0] == nil && !HandReader.shows($0, of: body, aspect: aspect, using: handler)
            })
            if readings[index].silhouette.count >= 3 {
                let outline = CGMutablePath()
                outline.addLines(between: readings[index].silhouette)
                readings[index].hiddenAnkles = body.hiddenAnkles { outline.contains($0) }.subtracting(joints.keys)
            }
        }
        return (readings, strangers)
    }
}

struct CoachInstruction: Equatable {
    enum Kind: String, Equatable {
        case findSubject, stepBack, stepCloser, raisePhone, lowerPhone, subjectTurnRight, subjectTurnLeft
        case tiltUp, tiltDown, level, panLeft, panRight, zoomOut, zoomIn, adjustPose, faceShadow, brightenFace, sceneLight, checkSetup, detail, hold

        /// The pose and framing are right, even if a small detail could still be better.
        var isMatch: Bool { self == .hold || self == .detail }

        /// The few words under a moving arrow. Nil when only text can explain the tip.
        var arrowCaption: String? {
            switch self {
            case .stepBack: "Step back"
            case .stepCloser: "Step closer"
            case .raisePhone: "Raise phone"
            case .lowerPhone: "Lower phone"
            case .subjectTurnRight: "Turn to their right"
            case .subjectTurnLeft: "Turn to their left"
            case .tiltUp: "Aim up"
            case .tiltDown: "Aim down"
            case .panLeft: "Aim left"
            case .panRight: "Aim right"
            case .level: "Straighten"
            case .zoomOut: "Zoom out"
            case .zoomIn: "Zoom in"
            case .findSubject, .adjustPose, .faceShadow, .brightenFace, .sceneLight, .checkSetup, .detail, .hold: nil
            }
        }
    }

    let kind: Kind
    let text: String
    let symbol: String
    /// Meters for steps and degrees for turns.
    let amount: Double?
    var correction: PoseJoint?
    var move: PoseFix.Move?
    /// The whole line for the person holding the phone, when it names a goal instead of a small move.
    var goal: String?
    /// What a goal is about, when it isn't one limb.
    var subject: String?
    /// Something else for the same person to do in the same go. At most one.
    var also: [CoachInstruction] = []
    /// Whom it is for when two people pose. Nil when someone poses alone.
    var who: Audience?
    /// What compare said to change, on the way into the next round.
    var isAgain = false

    enum Audience: String { case phone, both, left, right }

    /// The limbs to point at.
    var corrections: [PoseJoint] { ([self] + also).compactMap(\.correction) }

    var shootText: String { addressed(also.first.map(joined) ?? ownText) }

    /// Next to someone else, "left" and "right" say who is meant. So their own arm is "this arm", the one the screen points at.
    private func addressed(_ text: String) -> String {
        guard let who, who != .phone, text.hasPrefix(Self.ask) else { return text }
        if who == .both { return text.replacingOccurrences(of: Self.partner, with: "each other") }
        return "Ask the one on the \(who.rawValue) to " + text.dropFirst(Self.ask.count)
            .replacingOccurrences(of: "their (left|right) (arm|hand|leg|foot)", with: "this $2", options: .regularExpression)
            .replacingOccurrences(of: "their (left|right) (hip|knee|shoulder)", with: "their $2", options: .regularExpression)
            .replacingOccurrences(of: " to their (left|right)", with: "", options: .regularExpression)
    }

    private func joined(with other: CoachInstruction) -> String {
        let both = [self, other].map { $0.ownText.replacingOccurrences(of: "their (left|right) (arm|leg)", with: "both $2s", options: .regularExpression) }
        if both[0] == both[1] { return both[0] }
        let (first, second) = other.ownPart == "turn" ? (other, self) : (self, other)
        // "Bring their left arm forward and their right hand to their hip."
        let words = [first, second].map { $0.ownText.dropFirst(Self.ask.count).split(separator: " ") }
        let repeats = words[0].first == words[1].first && words[1].dropFirst().first == "their" && words[0].first != "turn"
        return "\(first.ownText) and \(words[1].dropFirst(repeats ? 1 : 0).joined(separator: " "))"
    }

    /// Two arm or leg moves at once are hard to follow. So both sides do the same, or one of the two is easy to picture, such as a turn or a hand on the hip.
    func canJoin(_ other: CoachInstruction) -> Bool {
        let text = joined(with: other), said = addressed(text)
        return ownText != other.ownText && [self, other].allSatisfy { $0.ownText.hasPrefix(Self.ask) } && said.count <= 80
            && (text.contains(" both ") || [self, other].contains { $0.goal != nil || $0.ownPart == "turn" })
            // "This arm and this hand" could be either.
            && said.components(separatedBy: " this ").count <= 2
    }

    private static let ask = "Ask them to "
    fileprivate static let partner = "the other person"

    /// Without `also`.
    fileprivate var ownText: String {
        switch kind {
        case .findSubject: return text
        case .stepBack: return "Move the phone back"
        case .stepCloser: return "Move the phone closer"
        case .panLeft: return "Turn the phone a little left"
        case .panRight: return "Turn the phone a little right"
        case .hold: return "Looks good. Take the shot"
        case .checkSetup: return text
        case .faceShadow: return "Ask them to face the light"
        case .brightenFace, .detail: return text
        case .sceneLight:
            if text == Self.sceneTooDark.text { return "Find a brighter spot" }
            if text == Self.sceneTooBright.text { return "Find some shade" }
            return "Turn the phone away from the bright background"
        case .adjustPose:
            if let goal { return goal }
            if let correction {
                let side = correction.rawValue.hasPrefix("left") ? "left" : "right"
                let limb = text.contains("leg") ? "leg" : "arm"
                let part = "their \(side) \(limb)"
                if text.hasPrefix("Raise") { return "Ask them to raise \(part)" }
                if text.hasPrefix("Lower") { return "Ask them to lower \(part)" }
                if text.hasPrefix("Bend") { return "Ask them to bend \(part)" }
                if text.hasPrefix("Straighten") { return "Ask them to straighten \(part)" }
                if text.hasSuffix("outward") { return "Ask them to move \(part) out" }
                if text.hasSuffix("inward") { return "Ask them to bring \(part) in" }
                if text.hasSuffix("forward") { return "Ask them to bring \(part) forward" }
                if text.hasSuffix("back") { return "Ask them to move \(part) back" }
                return "Ask them to move \(part)"
            }
            if text.hasPrefix("Turn") { return "Ask them to turn around" }
            if text.hasPrefix("Lie") { return "Ask them to lie back" }
            if text.hasPrefix("Sit") { return "Ask them to straighten up" }
            if text.hasPrefix("Level") { return "Ask them to level their shoulders" }
            if text.hasPrefix("Lean") { return "Ask them to \(text.prefix(1).lowercased() + text.dropFirst())" }
            if text.contains("lean") { return "Ask them to lean like the photo" }
            return "Ask them to copy the photo"
        default: return text
        }
    }

    /// For someone taking their own photo in a mirror. The coach sees their reflection, whose right side is their left one.
    var mirrorText: String {
        switch kind {
        case .stepBack: return "Step back from the mirror"
        case .stepCloser: return "Step closer to the mirror"
        case .brightenFace: return "Tap your face, then drag up to brighten"
        case .findSubject where self == .findSubject || self == .lostSubject: return "Get yourself in the frame"
        default: break
        }
        return told(["left": "right", "right": "left", "their": "your", "you": "the mirror"])
    }

    /// What the camera says.
    func line(isMirror: Bool) -> String {
        let text = isMirror ? mirrorText : shootText
        guard isAgain else { return text }
        // "This time: right hand to their hip", when it is that short.
        let short = text.replacingOccurrences(of: "^(ask them to )?(bring|put|rest|move) (their |your )?(?=(left|right|both|hands)\\b)", with: "", options: [.regularExpression, .caseInsensitive])
        return short == text ? "This time, \(text.prefix(1).lowercased() + text.dropFirst())" : "This time: \(short)"
    }

    /// For the person in the photo, who is looking at it themselves.
    var posingText: String { told(["their": "your", "you": "the camera"]) }

    private func told(_ swaps: [String: String]) -> String {
        guard shootText.hasPrefix(Self.ask) else { return shootText }
        let words = shootText.dropFirst(Self.ask.count).split(separator: " ").map { swaps[String($0)] ?? String($0) }.joined(separator: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    init(_ kind: Kind, _ text: String, symbol: String, amount: Double? = nil) {
        self.kind = kind
        self.text = text
        self.symbol = symbol
        self.amount = amount
    }

    static let findSubject = CoachInstruction(.findSubject, "Get them in the frame", symbol: "person.crop.rectangle")
    static let lostSubject = CoachInstruction(.findSubject, "Bring them back into view", symbol: "person.crop.rectangle")
    /// Where to stand, shown until the camera sees the subject.
    static func start(for spec: ShotSpec) -> CoachInstruction {
        let height = spec.heightBucket.map { "Phone \($0.position)" }
        let distance = spec.distanceMeters.map { "\(ShotSpec.steps($0)) away" }
        guard height != nil || distance != nil else { return findSubject }
        let text = height.map { h in distance.map { "\(h), \($0)" } ?? h } ?? "Stand \(distance ?? "")"
        return CoachInstruction(.findSubject, text, symbol: "person.crop.rectangle")
    }
    static let lineUp = CoachInstruction(.findSubject, "Line them up with the two figures", symbol: "person.2")
    static let bothInFrame = CoachInstruction(.findSubject, "Get them both in the frame", symbol: "person.2")
    fileprivate static let closerTogether = goal("stand closer together", about: "space")
    fileprivate static let moreSpace = goal("leave more space between them", about: "space")
    fileprivate static let standBack = goal("step back", about: "depth")
    fileprivate static let standCloser = goal("step closer to you", about: "depth")
    /// The same thing for both of them.
    fileprivate static func both(_ tip: CoachInstruction) -> CoachInstruction {
        var both = goal(String(tip.ownText.dropFirst(ask.count)), about: tip.ownPart)
        both.who = .both
        return both
    }
    static let level = CoachInstruction(.level, "Straighten the phone", symbol: "level")
    static let panLeft = CoachInstruction(.panLeft, "Turn the phone slightly left", symbol: "arrow.left")
    static let panRight = CoachInstruction(.panRight, "Turn the phone slightly right", symbol: "arrow.right")
    static let aimUp = CoachInstruction(.tiltUp, "Aim the phone slightly up", symbol: "arrow.up")
    static let aimDown = CoachInstruction(.tiltDown, "Aim the phone slightly down", symbol: "arrow.down")
    static let zoomOut = CoachInstruction(.zoomOut, "Zoom out a little", symbol: "minus.magnifyingglass")
    static let zoomIn = CoachInstruction(.zoomIn, "Zoom in a little", symbol: "plus.magnifyingglass")
    static let faceShadow = CoachInstruction(.faceShadow, "Face is in shadow. Turn them toward the light", symbol: "sun.max")
    static let brightenFace = CoachInstruction(.brightenFace, "Tap their face, then drag up to brighten", symbol: "sun.max")
    static let backgroundTooBright = CoachInstruction(.sceneLight, "Background is too bright. Turn so the light is on their face", symbol: "sun.max")
    static let sceneTooDark = CoachInstruction(.sceneLight, "Much darker than the photo. Find more light", symbol: "sun.min")
    static let sceneTooBright = CoachInstruction(.sceneLight, "Much brighter than the photo. Find some shade", symbol: "sun.max")
    static let checkSetup = CoachInstruction(.checkSetup, "Use the photo as your guide", symbol: "viewfinder")
    /// Enough tips for now. It doesn't say that the pose is right.
    static let takeFew = CoachInstruction(.checkSetup, "Take a few", symbol: "viewfinder")
    static let checking = CoachInstruction(.checkSetup, "Stay still for a moment", symbol: "viewfinder")
    static let hold = CoachInstruction(.hold, "Looks right. Take the shot", symbol: "checkmark.circle.fill")

    static func detail(_ text: String) -> CoachInstruction { CoachInstruction(.detail, text, symbol: "sparkles") }

    static func stepBack(meters: Double?) -> CoachInstruction {
        CoachInstruction(.stepBack, meters.map { "Take \(ShotSpec.steps($0)) back" } ?? "Step back a little",
                         symbol: "arrow.down", amount: meters)
    }

    static func stepCloser(meters: Double?) -> CoachInstruction {
        CoachInstruction(.stepCloser, meters.map { "Take \(ShotSpec.steps($0)) closer" } ?? "Step a little closer",
                         symbol: "arrow.up", amount: meters)
    }

    /// `tilts` when the phone also has to turn to keep them where they are in the frame.
    static func raisePhone(tilts: Bool) -> CoachInstruction {
        CoachInstruction(.raisePhone, tilts ? "Raise the phone and tilt it down a little" : "Raise the phone a little", symbol: "arrow.up.to.line")
    }

    static func lowerPhone(tilts: Bool) -> CoachInstruction {
        CoachInstruction(.lowerPhone, tilts ? "Lower the phone and tilt it up a little" : "Lower the phone a little", symbol: "arrow.down.to.line")
    }

    /// Positive degrees mean the subject should turn to their right. `target` is the reference's `yawDegrees`.
    /// `way` is which way that is, in words without left or right.
    static func subjectTurn(degrees: Double, target: Double? = nil, way: String? = nil) -> CoachInstruction {
        let turn = "Ask them to turn\(abs(degrees) < 45 ? " a little" : "")"
        let goal = target.flatMap { abs($0) < 25 ? "Ask them to face you" : abs($0) > 155 ? "Ask them to turn their back to you" : nil }
        return degrees > 0
            ? CoachInstruction(.subjectTurnRight, goal ?? "\(turn) \(way ?? "to their right")", symbol: "arrow.turn.up.right", amount: abs(degrees))
            : CoachInstruction(.subjectTurnLeft, goal ?? "\(turn) \(way ?? "to their left")", symbol: "arrow.turn.up.left", amount: abs(degrees))
    }

    fileprivate static func goal(_ text: String, about subject: String? = nil, correction: PoseJoint? = nil) -> CoachInstruction {
        var tip = CoachInstruction.adjustPose(text)
        tip.goal = "Ask them to \(text)"
        tip.subject = subject
        tip.correction = correction
        return tip
    }

    /// Crouching and sitting on a step look the same in 3D, so low poses get words that fit both.
    static func posture(_ posture: BodyShape.Posture, isLow: Bool) -> CoachInstruction {
        goal(posture == .standing ? "stand up" : isLow ? "get down low, sitting or crouching" : "sit down", about: "posture")
    }

    /// Where the hand belongs, which says more than how to move the arm. The 3D body makes these words true for any photo;
    /// only a pocket has to be seen in the photo itself.
    static func place(_ spot: BodyShape.HandSpot, hand: PoseJoint, both: Bool, inPocket: Bool, byHead: String? = nil) -> CoachInstruction {
        let side = hand == .leftWrist ? "left" : "right"
        let what = both ? "both hands" : "their \(side) hand"
        let text: String
        switch spot {
        case .aboveHead: text = "raise \(what) above their head"
        case .face: text = "bring \(what) \(byHead ?? "to their face or hair")"
        case .crossed: text = "cross their arms"
        case .together: text = "bring their hands together"
        case .knee: text = both ? "rest their hands on their knees" : "rest \(what) on their knee"
        case .lap: text = "rest \(what) on their lap"
        case .side: text = "relax \(both ? "both arms" : "their \(side) arm") by their side"
        case .hip:
            text = inPocket ? (both ? "put both hands in their pockets" : "put \(what) in their pocket")
                : both ? "bring both hands to their hips" : "bring \(what) to their hip"
        }
        return goal(text, correction: hand)
    }

    /// For a hand the photo shows and the camera can't see. `object` is what it holds in the photo.
    static func show(_ hand: PoseJoint, holding object: String?) -> CoachInstruction {
        let what = hand == .leftWrist ? "their left hand" : "their right hand"
        return goal(object.map { "hold \($0) in \(what)" } ?? "show \(what)", correction: hand)
    }

    /// `object` is what the hand rests on in the photo, such as "a railing".
    static func rest(on object: String, hand: PoseJoint, both: Bool) -> CoachInstruction {
        goal("rest \(both ? "both hands" : hand == .leftWrist ? "their left hand" : "their right hand") on \(object)", correction: hand)
    }

    static func legs(_ spot: BodyShape.LegSpot) -> CoachInstruction {
        switch spot {
        case .crossed: goal("cross their legs", about: "legs")
        case .leftUp: goal("lift their left foot", about: "legs", correction: .leftAnkle)
        case .rightUp: goal("lift their right foot", about: "legs", correction: .rightAnkle)
        case .leftForward: goal("step forward with their left foot", about: "legs", correction: .leftAnkle)
        case .rightForward: goal("step forward with their right foot", about: "legs", correction: .rightAnkle)
        }
    }

    static let showLegs = goal("move to where their legs show", about: "legs")

    static func plant(_ ankle: PoseJoint, under anchor: PoseJoint) -> CoachInstruction {
        let side = ankle == .leftAnkle ? "left" : "right"
        let joint = anchor == .leftHip || anchor == .rightHip ? "hip" : "knee"
        return goal("put their \(side) foot under their \(side) \(joint)", correction: ankle)
    }

    /// For a limb the camera can't judge.
    static func compare(_ limb: PoseJoint) -> CoachInstruction {
        let name = switch limb { case .leftWrist: "left arm"; case .rightWrist: "right arm"; case .leftAnkle: "left leg"; default: "right leg" }
        return .detail("Ask them to match their \(name) to the photo")
    }

    static func lean(on object: String?) -> CoachInstruction { goal("lean on \(object ?? "something")", about: "lean") }

    /// `looksAtCamera` is whether the reference's eyes meet the camera, if known. `body` is which way the reference's body faces,
    /// positive to their left like a head. `way` is as in `subjectTurn`.
    static func head(from live: FaceTurn, to target: FaceTurn, looksAtCamera: Bool?, body: Double? = nil,
                     way: String? = nil, looksAtPartner: Bool = false) -> CoachInstruction {
        if looksAtPartner { return goal("look at \(partner)", about: "head") }
        let yaw = LiveCoach.angleDifference(target.yaw, live.yaw), pitch = target.pitch - live.pitch
        if abs(target.yaw) > 120 { return goal("look away from you", about: "head") }
        if let body, abs(body) > 95, abs(target.yaw) < abs(body) - 25 {
            let twist = LiveCoach.angleDifference(target.yaw, body)
            if abs(twist) > 40 { return goal("look back over their \(twist > 0 ? "left" : "right") shoulder", about: "head") }
        }
        if abs(target.yaw) < 15, abs(target.pitch) < 15 {
            return goal(looksAtCamera == false ? "turn their face to you" : "look at the camera", about: "head")
        }
        if abs(yaw) >= abs(pitch) { return goal("turn their head\(abs(yaw) < 50 ? " a little" : "") \(way ?? "to their \(yaw > 0 ? "left" : "right")")", about: "head") }
        return goal(pitch > 0 ? "look down a little" : "lift their chin a little", about: "head")
    }

    static func adjustPose(_ cue: String) -> CoachInstruction {
        CoachInstruction(.adjustPose, cue, symbol: "figure.stand")
    }

    static func adjustPose(_ fix: PoseFix, _ move: PoseFix.Move, way: String? = nil) -> CoachInstruction {
        var tip: CoachInstruction
        if let joint = fix.joint {
            let part = "your \(joint.rawValue.hasPrefix("left") ? "left" : "right") \(joint == .leftWrist || joint == .rightWrist ? "arm" : "leg")"
            switch move {
            case .raise, .lower, .bend, .straighten: tip = .adjustPose("\(move.rawValue.capitalized) \(part)")
            case .outward, .forward, .back: tip = .adjustPose("Move \(part) \(move.rawValue)")
            default: tip = .adjustPose("Bring \(part) inward")
            }
        } else {
            tip = .adjustPose("Lean \(move == .left || move == .right ? "a little \(way ?? "to their \(move.rawValue)")" : "\(move.rawValue) a little")")
        }
        tip.correction = fix.joint
        tip.move = move
        return tip
    }
}

extension CoachInstruction {
    /// Something a person does with their body, a bit at a time.
    var isMove: Bool { kind == .subjectTurnLeft || kind == .subjectTurnRight || kind == .adjustPose }

    /// The same, or a limb the camera can't judge.
    fileprivate var isPoseTip: Bool { isMove || kind == .detail }

    /// What the tip is about and for whom, whichever way it has to change.
    var part: String { Self.part(ownPart, of: who) }

    fileprivate static func part(_ part: String, of who: Audience?) -> String {
        switch who {
        case .left, .right: "\(who!.rawValue) \(part)"
        case .phone, .both, nil: part
        }
    }

    fileprivate var ownPart: String {
        switch kind {
        case .subjectTurnLeft, .subjectTurnRight: "turn"
        case .panLeft, .panRight: "sideways"
        case .tiltUp, .tiltDown: "upright"
        case .stepBack, .stepCloser: "distance"
        case .zoomOut, .zoomIn: "zoom"
        case .raisePhone, .lowerPhone: "height"
        case .adjustPose: subject ?? correction?.rawValue ?? kind.rawValue
        default: kind.rawValue
        }
    }
}

extension CameraHeightBucket {
    var position: String {
        switch self {
        case .ground: "near the ground"
        case .knee: "at knee height"
        case .hip: "at hip height"
        case .chest: "at chest height"
        case .eye: "at eye level"
        case .overhead: "above your head"
        }
    }

}

struct CoachTolerances {
    /// Coarse distance steps in meters; finer framing is left to the subject-size check.
    var distanceFraction = 0.25
    var yawDegrees = 25.0
    /// How far above or below them the camera is.
    var riseDegrees = 15.0
    var limbDegrees = 30.0
    /// For the big model, which is off by 3° on a retake where the small one is off by 12°.
    var closeLimbDegrees = 25.0
    var leanDegrees = 20.0
    var headDegrees = 35.0
    var closeHeadDegrees = 25.0
    /// A hand that is already where it belongs matters more than the exact bend of the arm.
    var placedHandRoom = 0.7
    var rollDegrees = 4.0
    /// Tilted enough to fix before anything else. Smaller tilts wait until the framing is right.
    var largeRollDegrees = 12.0
    /// A tip already showing stays until the problem is this fraction of its limit, so it can't flicker.
    var releaseFraction = 0.6
    /// The same for the big model, which is steady enough to let go sooner.
    var closeReleaseFraction = 0.8
    /// Another problem has to be this many times worse to interrupt the tip that is showing.
    var interruptFactor = 1.6
    /// A tip that is still true stays at least this long, so there is time to read it and say it.
    var readSeconds = 1.5
    /// "Take the shot" goes away once something is this far past its limit.
    var leaveHold = 1.2
    var centerOffset = 0.08
    /// How much closer together or further apart two people may stand, or this share of the space between them. On retakes
    /// 9 out of 10 pairs were read within 0.2 m.
    var spaceMeters = 0.25
    var spaceFraction = 0.2
    /// How much bigger one of them may look next to the other, because they stand closer. On retakes 9 out of 10 were within 0.17.
    var depthFraction = 0.2
    var sizeFraction = 0.12
    /// Meters of the head or a foot past the edge, when the photo shows all of it.
    var cutOffMeters = 0.02
    /// Long enough for two full looks to agree that something hides their legs.
    var hiddenSeconds = 1.5
    /// The longest to wait for a close look at a hand before a match counts without it.
    var lookSeconds = 5.0
    /// Wider, because turning the body also changes the spacing between joints.
    var torsoSizeFraction = 0.2
    var poseScore = 85
    /// Extra room for joints Vision didn't find too, and for each degree a joint wobbles.
    var unseenDegrees = 15.0
    var wobbleRoom = 1.5
    /// Stops. Skin tone alone can put a well-lit face about two stops below a bright scene, so
    /// the fixed limit stays past that. The drop compares a person only with themselves.
    var faceShadow = 2.3
    var faceShadowDrop = 1.5
    /// Stops between the live background and the reference's.
    var sceneLight = 1.5
    var blownBackground = 0.25
    /// See `LiveReading.sceneBrightness`.
    var dimPlace = 3.0
    var sunnyPlace = 6.0
    /// Light can't always be fixed, so the tip gives way to the shutter after this long.
    var lightTipSeconds = 6.0
    /// About how long people keep moving once a tip is gone.
    var leadSeconds = 0.5
    /// How long a tip may stay up without helping.
    var stuckSeconds = 8.0
    /// The same for walking when the size is this many times past its limit and zooming could fix it.
    var farError = 3.0
    var farStuckSeconds = 4.0
}

/// Turns live readings into one instruction at a time. `PersonCoach` and `FramingCoach` measure everything that differs from
/// the photo against its own limit, and `TipPicker` names whatever is furthest past it until that is fixed.
/// Two people are coached the same way as one: each has a `PersonCoach`, and what they share is up to the phone.
final class LiveCoach {
    /// One of the people in the photo, from left to right.
    struct Side: Equatable {
        /// Goes by itself, whatever the other one does.
        var isMatched = false
        /// Nobody stands here.
        var isMissing = true
        /// How many updates in a row said something else than `isMatched`.
        fileprivate var doubts = 0
    }

    let spec: ShotSpec
    private let tolerances: CoachTolerances
    private let switchAfter: Int
    private var people: [PersonCoach]
    private(set) var sides: [Side]
    /// Which reading belongs to each of `people`.
    private var order: [Int]
    private var framing: FramingCoach
    private var picker: TipPicker
    private var smoothing = Smoothing(after: 0)
    private var lastReadingAt: [Date?]
    private(set) var hasFreshReading = false
    /// The parts that are past their limit.
    private var off: Set<String> = []
    /// How long each light tip has been up.
    private var lightTipShown: [CoachInstruction.Kind: Double] = [:]
    /// False once someone set the brightness themselves.
    var canBrighten = false

    convenience init(spec: ShotSpec, referencePose: PoseSkeleton? = nil, liveAspect: CGFloat = 3.0 / 4.0,
                     tolerances: CoachTolerances = CoachTolerances(), switchAfter: Int = 3,
                     guidePlacement: PoseGuidePlacement = .identity) {
        self.init(people: [spec], referencePose: referencePose, liveAspect: liveAspect, tolerances: tolerances,
                  switchAfter: switchAfter, guidePlacement: guidePlacement)
    }

    /// One spec for each person in the photo, at most two. Two people both need a body.
    init(people specs: [ShotSpec], referencePose: PoseSkeleton? = nil, liveAspect: CGFloat = 3.0 / 4.0,
         tolerances: CoachTolerances = CoachTolerances(), switchAfter: Int = 3,
         guidePlacement: PoseGuidePlacement = .identity) {
        let specs = specs.count == 1 ? specs : specs.sorted { ($0.body?.middle.x ?? 0) < ($1.body?.middle.x ?? 0) }
        spec = specs[0]
        self.tolerances = tolerances
        self.switchAfter = switchAfter
        people = specs.enumerated().map { index, spec in
            PersonCoach(spec: spec, referencePose: referencePose, tolerances: tolerances, side: specs.count == 1 ? nil : index == 0 ? .left : .right)
        }
        sides = specs.map { _ in Side() }
        order = Array(specs.indices)
        lastReadingAt = specs.map { _ in nil }
        framing = FramingCoach(specs: specs, referencePose: referencePose, tolerances: tolerances, aspect: liveAspect, guidePlacement: guidePlacement)
        picker = TipPicker(tolerances: tolerances, switchAfter: switchAfter)
    }

    var instruction: CoachInstruction? { picker.instruction }
    var poseMatch: PoseMatch? { people[0].match }
    /// The first look at each person that showed a match, in the order of the readings. Another one has to agree before "take the shot".
    var matchedLooks: [Int?] {
        order.indices.map { reading in order.firstIndex(of: reading).flatMap { people[$0].matchedLook } }
    }
    var matchedLook: Int? { matchedLooks[0] }
    /// Whether the reference shows enough of everyone to compare a pose with it.
    var canJudgePose: Bool { people.allSatisfy(\.canJudgePose) }
    /// Someone has to look closely at this hand, because the body can't show whether it holds anything.
    var handToCheck: PoseJoint? { people[0].handToCheck }
    /// Set when there is a model that can look.
    var looksAtHands: Bool { get { people[0].looksAtHands } set { people[0].looksAtHands = newValue } }
    /// What the last look said. Nil before the first one, and false for good once the hand holds something.
    var handIsEmpty: Bool? {
        get { people[0].handIsEmpty }
        set {
            // Where the arm is starts over once there is something in the hand.
            if people[0].handIsEmpty == true, newValue == false, let hand = people[0].holding?.hand { picker.retry(CoachInstruction.part(hand.rawValue, of: people[0].side)) }
            people[0].handIsEmpty = newValue
        }
    }
    /// What the body can't show about the reference, once it is known.
    var details: PhotoDetails? { get { people[0].details } set { people[0].details = newValue } }

    /// The box around everyone in the reference, in live-frame coordinates.
    var targetBox: CGRect? { framing.targetBox }
    /// The same for each person, from left to right. Give them to `LiveFrameAnalyzer`.
    var targetBoxes: [CGRect] { framing.targetBoxes }
    /// The reference bodies, moved to where the guide is drawn, from left to right.
    var guideBodies: [Body3D?] { people.map { framing.placed($0.spec.body) } }
    var guideBody: Body3D? { guideBodies[0] }
    /// Moving the guide only moves the target. The coach keeps what it already knows about the subject.
    var guidePlacement: PoseGuidePlacement {
        get { framing.guidePlacement }
        set {
            framing.guidePlacement = newValue
            picker.retryAll()
        }
    }
    /// A new round, so tips that didn't help get another go.
    func retry() { picker.retryAll() }
    /// Whether this still has to change. Also true while nobody can tell.
    func isOff(_ tip: CoachInstruction) -> Bool {
        people.contains { $0.match == nil } || off.contains(tip.part) || off.contains(tip.ownPart)
    }
    /// The part of the camera's frame that is on screen and in the photo.
    var visibleRegion: CGRect { get { framing.visibleRegion } set { framing.visibleRegion = newValue } }
    var canZoomOut: Bool { get { framing.canZoomOut } set { framing.canZoomOut = newValue } }
    var canZoomIn: Bool { get { framing.canZoomIn } set { framing.canZoomIn = newValue } }
    var zoom: CGFloat { get { framing.zoom } set { framing.zoom = newValue } }
    /// Lets the camera fix the framing itself before anyone is asked to move. `frame` is how.
    var framesItself: Bool { get { framing.framesItself } set { framing.framesItself = newValue } }
    /// Off once someone zooms by hand, so the picture doesn't undo it.
    var canEnlarge: Bool { get { framing.canEnlarge } set { framing.canEnlarge = newValue } }
    var frame: AutoFrame { get { framing.frame } set { framing.frame = newValue } }

    /// Call on every motion update. Pass `reading` only when a new Vision result is available.
    /// Roll is zero when the phone is level. Pitch is positive when the camera points up, and nil when unknown.
    @discardableResult
    func update(reading: LiveReading?, pitchDegrees: Double?, rollDegrees: Double, now: Date = Date()) -> CoachInstruction {
        update(readings: reading.map { [$0] }, pitchDegrees: pitchDegrees, rollDegrees: rollDegrees, now: now)
    }

    /// `readings` are in the order of `targetBoxes` at first, and then keep following the same people wherever they go.
    @discardableResult
    func update(readings: [LiveReading]?, pitchDegrees: Double?, rollDegrees: Double, now: Date = Date()) -> CoachInstruction {
        framing.pitch = pitchDegrees.map { smoothing.blend(framing.pitch, $0) }
        picker.tick(now)
        if let readings { arrange(readings) }
        // One missed frame isn't an empty scene: keep the last reading until it goes stale below.
        let new = people.indices.map { side in
            readings.map { $0[order[side]] }.flatMap { reading in
                let person = people[side]
                return person.reading.subjectBox == nil || (reading.subjectBox != nil && (reading.body != nil || person.shape == nil)) ? reading : nil
            }
        }
        if new.contains(where: { $0 != nil }) {
            picker.sinceReading = lastReadingAt.compactMap { $0 }.max().map(now.timeIntervalSince)
            framing.look(at: new.compactMap { $0 })
        }
        for side in people.indices {
            if let reading = new[side] {
                smoothing = Smoothing(after: lastReadingAt[side].map(now.timeIntervalSince) ?? 0)
                absorb(reading, side)
                lastReadingAt[side] = now
                hasFreshReading = true
            } else if let last = lastReadingAt[side], now.timeIntervalSince(last) > 1.5 {
                forget(side)
                picker.retryAll()
                hasFreshReading = lastReadingAt.contains { $0.map { now.timeIntervalSince($0) <= 1.5 } ?? false }
            }
        }
        framing.roll = smoothing.blend(framing.roll, rollDegrees)
        let tip = picker.settle(evaluate())
        // Someone alone matches when the whole photo does.
        if people.count == 1 { sides[0].isMatched = picker.isMatched }
        return tip
    }

    /// Left and right go by place, so two people who trade places trade poses too.
    private func arrange(_ readings: [LiveReading]) {
        guard people.count == 2, let left = readings[order[0]].body, let right = readings[order[1]].body, let aspect = readings[order[0]].frameAspect,
              // Clearly past each other, because in a hug both are at about the same place.
              (left.middle.x - right.middle.x) * aspect > 0.15 * (left.pointsPerMeter + right.pointsPerMeter) / 2 else { return }
        order.reverse()
        for side in people.indices {
            forget(side)
            sides[side] = Side()
        }
        picker.retryAll()
    }

    private func forget(_ side: Int) {
        people[side].forget()
        framing.forget(side)
        lightTipShown = [:]
    }

    private func absorb(_ reading: LiveReading, _ side: Int) {
        let reading = framing.shown(reading)
        guard reading.subjectBox != nil else { return forget(side) }
        people[side].absorb(reading, smoothing: smoothing)
        if let body = reading.body {
            // Someone else, or the zoom changed: old readings say nothing about this one.
            if !framing.follow(body, side, smoothing: smoothing) { people[side].forgetPose() }
            let hidesLegs = framing.hidesLegs(of: body, side, hidden: reading.hiddenAnkles)
            // Giving up on seeing a hand says nothing about where it is once it shows.
            for hand in people[side].follow(body, in: reading, aspect: framing.aspect, hidesLegs: hidesLegs, seconds: picker.sinceLastUpdate, smoothing: smoothing) {
                picker.retry(CoachInstruction.part(hand.rawValue, of: people[side].side))
            }
        } else {
            people[side].forgetPose()
            framing.forget(side)
        }
        people[side].compare(with: reading, uprightTip: framing.uprightTip(side), cameraRise: framing.cameraRise(side))
    }

    private var problems: [Problem] {
        // Each person only knows about themselves, so tips get their name on the way out.
        func showing(_ person: PersonCoach) -> [CoachInstruction] {
            picker.showing.filter { $0.who == person.side }.map { tip in
                var tip = tip
                tip.who = nil
                return tip
            }
        }
        func named(_ problem: Problem, _ side: Int) -> Problem {
            var problem = problem
            guard let who = people[side].side else { return problem }
            (problem.tip.who, problem.stage, problem.isSettled) = (who, .one, sides[side].isMatched)
            return problem
        }
        var problems = framing.placeProblems(for: people, picker)
        problems += people.indices.compactMap { side in people[side].turnProblem(showing: showing(people[side])).map { named($0, side) } }
        problems += [framing.heightProblem(for: people, picker)].compactMap { $0 }
        problems += people.indices.flatMap { side in people[side].poseProblems(showing: showing(people[side])).map { named($0, side) } }
        for problem in framing.setupProblems(for: people) where !problems.contains(where: { $0.part == problem.part && $0.error >= problem.error }) {
            problems.removeAll { $0.part == problem.part }
            problems.append(problem)
        }
        // Moving the phone up or down also moves them in the frame. Aiming first would only have to be undone.
        if framing.movingFixesPlacement(for: people, picker) { problems.removeAll { $0.part == CoachInstruction.aimUp.part } }
        guard people.count > 1 else { return problems }
        for index in problems.indices where problems[index].stage == .phone { problems[index].tip.who = .phone }
        return shared(problems) + framing.spaceProblems(picker)
    }

    /// Something big that both have to do alike is one tip, such as looking at each other.
    private func shared(_ problems: [Problem]) -> [Problem] {
        var result = problems
        for left in problems where left.tip.who == .left && left.tip.correction == nil {
            let both = CoachInstruction.both(left.tip)
            guard let right = problems.first(where: { $0.tip.who == .right && CoachInstruction.both($0.tip) == both }),
                  !left.isSettled, !right.isSettled,
                  min(left.error, right.error) > (picker.showing.contains(both) ? tolerances.closeReleaseFraction : 1) else { continue }
            result.removeAll { $0.part == left.part || $0.part == right.part }
            result.append(Problem(tip: both, error: max(left.error, right.error), weight: left.weight, stage: .both))
        }
        return result
    }

    private func evaluate() -> CoachInstruction {
        let looked = people.map(\.matchedLook)
        for side in people.indices {
            people[side].matchedLook = nil
            sides[side].isMissing = people[side].reading.subjectBox == nil || (people.count > 1 && people[side].shape == nil)
        }
        guard sides.contains(where: { !$0.isMissing }) else { return people.count == 1 ? .start(for: spec) : .lineUp }
        if let roll = framing.roll, abs(roll) > tolerances.largeRollDegrees { return .level }
        if people.count == 1, people[0].reading.isFaceOnly, spec.silhouette.count >= 3 { return .checkSetup }
        if sides.contains(where: \.isMissing) { return .bothInFrame }
        let problems = problems
        off = Set(problems.filter { $0.error > 1 }.map(\.part))
        let open = picker.open(problems, releaseFraction: people.map(\.releaseFraction).min()!, canZoom: framing.canZoom)
        // Each of two people matches on their own, also while the other one is still being helped.
        let waits = people.count == 1 ? nil : people.indices.map { side in
            let isOpen = open.contains { $0.stage == .both || ($0.stage == .one && $0.tip.who == people[side].side) }
            let wait = isOpen ? nil : missing(side, problems.filter { $0.tip.who == people[side].side }, looked[side])
            settle(side, isMatched: !isOpen && wait == nil)
            return wait
        }
        if let tip = picker.pick(from: open) { return tip }
        if people.contains(where: { $0.spec.silhouette.count >= 3 && $0.reading.silhouette.count < 3 && $0.match == nil }) { return .checkSetup }
        // Last, so a spot with no better light never hides the other guidance.
        if let tip = lightTip {
            // Someone who can't turn to the light can still be brightened.
            for tip in tip.kind == .faceShadow && canBrighten && people.count == 1 ? [tip, .brightenFace] : [tip] {
                let shown = lightTipShown[tip.kind].map { $0 + (instruction == tip ? picker.sinceLastUpdate : 0) } ?? 0
                lightTipShown[tip.kind] = shown
                if shown < tolerances.lightTipSeconds { return tip }
            }
        } else {
            lightTipShown = [:]
        }
        for wait in waits ?? [missing(0, problems, looked[0])] { if let wait { return wait } }
        if people.count > 1, !picker.isMatched {
            if picker.hasGivenUp(on: nil) { return .takeFew }
            if problems.contains(where: { $0.stage != .one && $0.error > 1 }) { return .checking }
        }
        return .hold
    }

    /// Why someone without any tip left still doesn't count as matching. Nil when they do.
    private func missing(_ side: Int, _ problems: [Problem], _ looked: Int?) -> CoachInstruction? {
        let person = people[side], isMatched = sides[side].isMatched
        if (person.shape == nil && person.spec.distanceMeters != nil && person.reading.distanceMeters == nil)
            || (person.match == nil && (person.spec.silhouette.count >= 3 || person.canJudgePose))
            || picker.hasGivenUp(on: person.side) || (!isMatched && person.isMissingSomething) {
            return picker.hasGivenUp(on: person.side) ? .takeFew : .checkSetup
        }
        if person.reading.awaitingLook == true { return .checking }
        // A trend can end a move early, but only an observed match counts.
        if person.isClose, !isMatched, problems.contains(where: { $0.error > 1 }) || !people[side].isConfirmed(after: looked) { return .checking }
        for limb in person.isClose ? [] : person.unreadable {
            let tip = CoachInstruction.compare(limb)
            people[side].compareShown[limb, default: 0] += instruction == tip ? picker.sinceLastUpdate : 0
            if people[side].compareShown[limb]! < tolerances.lightTipSeconds { return tip }
        }
        return nil
    }

    /// Changes its mind only when several updates in a row agree, like the tips do.
    private func settle(_ side: Int, isMatched: Bool) {
        sides[side].doubts = isMatched == sides[side].isMatched ? 0 : sides[side].doubts + 1
        if sides[side].doubts >= switchAfter { (sides[side].isMatched, sides[side].doubts) = (isMatched, 0) }
    }

    private var lightTip: CoachInstruction? {
        guard people.count > 1 else { return people[0].lightTip }
        let shaded = people.filter { $0.lightTip?.kind == .faceShadow }
        guard var tip = shaded.first?.lightTip ?? people.lazy.compactMap(\.lightTip).first else { return nil }
        tip.who = shaded.isEmpty ? .phone : shaded.count > 1 ? .both : shaded[0].side
        return tip
    }

    /// `a - b` wrapped into -180...180.
    static func angleDifference(_ a: Double, _ b: Double) -> Double {
        var delta = (a - b).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return delta
    }
}

/// How much the person holding the phone gets to hear before it is time to shoot. The coach keeps looking the whole time,
/// so the ring still turns blue, but nobody gets stuck reading tips.
struct ShootRound {
    static let poseTips = 2
    static let tipSeconds = 10.0
    /// With tips for the phone. One recorded shoot had a minute of those.
    static let allSeconds = 20.0
    /// After this many the one posing should see how it's going.
    static let photos = 5
    /// Any shorter and nobody read it.
    private static let readSeconds = 2.0

    /// The one thing to change since the last round.
    private var fix: CoachInstruction?
    /// How long each pose tip was up.
    private var shown: [String: Double] = [:]
    private var seconds = 0.0
    private var inView = 0.0
    private var rightFor = 0.0
    private var isShooting = false
    private var last: (tip: CoachInstruction, sawSomeone: Bool, at: Date)?

    init(fix: CoachInstruction? = nil) {
        self.fix = fix
        self.fix?.isAgain = true
    }

    /// What to say when the coach would say `tip`.
    mutating func line(for tip: CoachInstruction, isOff: (CoachInstruction) -> Bool = { _ in true }, now: Date = Date()) -> CoachInstruction {
        let line = next(tip, isOff: isOff, passed: last.map { $0.sawSomeone ? min(1, max(0, now.timeIntervalSince($0.at))) : 0 } ?? 0)
        last = (line, tip.kind != .findSubject, now)
        return line
    }

    private mutating func next(_ tip: CoachInstruction, isOff: (CoachInstruction) -> Bool, passed: Double) -> CoachInstruction {
        inView += passed
        if let fix {
            // The phone is still changing hands.
            if tip.kind == .findSubject { return fix }
            seconds += passed
            rightFor = isOff(fix) ? 0 : rightFor + passed
            if seconds < Self.tipSeconds, seconds < Self.readSeconds || rightFor < 1 { return fix }
            self.fix = nil
            seconds = Self.tipSeconds
        } else if let last, last.tip.isPoseTip || last.tip.kind == .checkSetup {
            seconds += passed
            if last.tip.isPoseTip { shown[last.tip.part, default: 0] += passed }
        }
        if tip.kind == .findSubject { return tip }
        if tip.kind == .hold || tip == .takeFew { isShooting = true }
        if tip.kind == .hold { return tip }
        if inView >= Self.allSeconds { isShooting = true }
        guard tip.isPoseTip || tip.kind == .checkSetup else { return isShooting ? .takeFew : tip }
        let isNew = tip.isPoseTip && shown[tip.part] == nil
        if seconds >= Self.tipSeconds || (isNew && shown.values.count { $0 >= Self.readSeconds } >= Self.poseTips) { isShooting = true }
        return isShooting ? .takeFew : tip
    }
}

/// Moves part of the way to each new reading. It settles in the same time however often they come.
private struct Smoothing {
    /// How much of a new reading counts.
    let share: Double

    init(after seconds: Double) { share = max(0.35, 1 - exp(-seconds / 0.25)) }

    func blend(_ old: Double?, _ new: Double) -> Double {
        old.map { $0 + share * (new - $0) } ?? new
    }

    func blend(_ old: CGFloat, _ new: CGFloat) -> CGFloat {
        old + CGFloat(share) * (new - old)
    }
}

/// Something that differs from the photo.
private struct Problem {
    /// What comes first with two people. Someone alone has only one stage, and there urgency decides.
    enum Stage: Int { case phone, space, both, one }

    var tip: CoachInstruction
    /// 1 is the most that still counts as matching.
    let error: Double
    /// Lower for what can wait.
    var weight = 1.0
    var stage = Stage.phone
    /// This person already matched, so a small wobble doesn't bring the tip back.
    var isSettled = false
    /// What has to change, however the tip words it.
    var part: String { tip.part }
    var urgency: Double { min(error, 4) * weight }
}

/// Picks the problem to talk about, and remembers what was said and whether it helped.
private struct TipPicker {
    let tolerances: CoachTolerances
    let switchAfter: Int
    private(set) var instruction: CoachInstruction?
    private(set) var sinceLastUpdate = 0.0
    /// Seconds between the last two readings, until the trends have used it.
    var sinceReading: Double?
    private var clock = Date()
    /// Since when the tip on screen says what it says.
    private var shownAt = Date.distantPast
    private var pendingText: String?
    private var pendingCount = 0
    private var attempts: [String: (best: Double, worst: Double, seconds: Double)] = [:]
    /// Which ways to move a limb were asked for. Each gets its own time, but only once.
    private var tried: [String: Set<PoseFix.Move>] = [:]
    /// How long each part has been right. One lucky reading doesn't count.
    private var rightFor: [String: Double] = [:]
    private var givenUp: [String: Double] = [:]
    private var trends: [String: (kind: CoachInstruction.Kind, error: Double, speed: Double)] = [:]
    /// Which of two people is being helped.
    private var side: CoachInstruction.Audience?
    init(tolerances: CoachTolerances, switchAfter: Int) {
        self.tolerances = tolerances
        self.switchAfter = switchAfter
    }

    var showing: [CoachInstruction] { instruction.map { [$0] + $0.also } ?? [] }
    var isMatched: Bool { instruction?.kind.isMatch == true }
    var hasGivenUp: Bool { !givenUp.isEmpty }
    func hasGivenUp(on part: String) -> Bool { givenUp[part] != nil }
    /// On anything for this person.
    func hasGivenUp(on who: CoachInstruction.Audience?) -> Bool {
        givenUp.keys.contains { key in who.map { key.hasPrefix($0.rawValue + " ") } ?? true }
    }

    mutating func tick(_ now: Date) {
        sinceLastUpdate = min(1, max(0, now.timeIntervalSince(clock)))
        clock = now
    }

    mutating func retry(_ part: String) { (givenUp[part], attempts[part], tried[part]) = (nil, nil, nil) }

    mutating func retryAll() { (givenUp, attempts, tried) = ([:], [:], [:]) }

    /// Whatever is far enough off and a tip can still help with. `canZoom` is whether zooming could do the same as walking.
    mutating func open(_ problems: [Problem], releaseFraction: Double, canZoom: (CoachInstruction.Kind) -> Bool) -> [Problem] {
        followTrends(problems)
        var open: [Problem] = []
        for problem in problems {
            let part = problem.part, isShowing = showing.contains { $0.kind == problem.tip.kind && $0.part == part }
            // People keep moving for a moment after a tip goes away, so it goes just before they arrive.
            let coming = problem.error + min(0, trends[part]?.speed ?? 0) * tolerances.leadSeconds
            // After giving up, a plain match is enough. It must not keep "take the shot" away.
            let goal = givenUp[part] == nil ? releaseFraction : 1
            rightFor[part] = problem.error <= goal ? rightFor[part, default: 0] + sinceLastUpdate : 0
            if rightFor[part]! >= 1 {
                retry(part)
                if part == CoachInstruction.zoomOut.part { givenUp[CoachInstruction.stepBack(meters: nil).part] = nil }
            }
            let limit = isShowing ? releaseFraction : isMatched || problem.isSettled ? tolerances.leaveHold : 1
            if coming > limit, canStillHelp(problem, canZoom: canZoom(problem.tip.kind)) { open.append(problem) }
        }
        return open
    }

    /// Nil when nothing is open.
    mutating func pick(from open: [Problem]) -> CoachInstruction? {
        guard let stage = open.min(by: { $0.stage.rawValue < $1.stage.rawValue })?.stage else { return nil }
        var next = open.filter { $0.stage == stage }
        // One of them until they are done, so nobody has to run back and forth.
        if stage == .one, next.contains(where: { $0.tip.who == side }) { next.removeAll { $0.tip.who != side } }
        guard let worst = next.max(by: { $0.urgency < $1.urgency }) else { return nil }
        // Once the first thing is done, they are still busy with the second.
        let current = showing.first { tip in open.contains { $0.part == tip.part } }
        let related = open.filter { $0.part == current?.part }, same = related.first { $0.tip.ownText == current?.ownText }
        let isNew = same != nil && clock.timeIntervalSince(shownAt) < tolerances.readSeconds
        if let kept = same ?? related.first {
            // The phone drifts while someone moves. Only a clear change interrupts them.
            let canWait = worst.stage == kept.stage ? worst.urgency < kept.urgency * tolerances.interruptFactor : worst.error < tolerances.interruptFactor
            if isNew || canWait { return paired(kept.tip, from: open.filter { $0.stage == kept.stage }) }
        }
        if stage == .one { side = worst.tip.who }
        return paired(worst.tip, from: next)
    }

    /// Adds something they can do in the same go.
    private func paired(_ tip: CoachInstruction, from open: [Problem]) -> CoachInstruction {
        let others = open.filter { $0.part != tip.part && $0.tip.who == tip.who && tip.canJoin($0.tip) }
        // A line someone is reading can get shorter, but not longer.
        let old = instruction?.also.first?.part
        var other = (instruction?.part == tip.part ? others.first { $0.part == old } : others.max { $0.urgency < $1.urgency })?.tip
        other?.also = []
        var tip = tip
        tip.also = other.map { [$0] } ?? []
        return tip
    }

    /// How fast each problem is getting better or worse.
    private mutating func followTrends(_ problems: [Problem]) {
        guard let seconds = sinceReading, seconds > 0 else { return }
        sinceReading = nil
        trends = problems.reduce(into: [:]) { result, problem in
            let old = trends[problem.part]
            // The other way around it is a new problem.
            guard let old, old.kind == problem.tip.kind else {
                result[problem.part] = (problem.tip.kind, problem.error, 0)
                return
            }
            result[problem.part] = (old.kind, problem.error, Smoothing(after: seconds).blend(old.speed, (problem.error - old.error) / seconds))
        }
    }

    /// False once a tip has been up for a while without the photo getting any closer, such as
    /// "step back" against a wall. It returns if things get clearly worse than they ever were.
    private mutating func canStillHelp(_ problem: Problem, canZoom: Bool) -> Bool {
        let part = problem.part, error = problem.error
        if let accepted = givenUp[part] {
            if error < accepted * 1.4 { return false }
            givenUp[part] = nil
        }
        // The second half of a tip gets its own time once the first is done.
        guard instruction?.part == part else { return true }
        if let move = instruction?.move, tried[part, default: []].insert(move).inserted { attempts[part]?.seconds = 0 }
        guard var attempt = attempts[part] else {
            attempts[part] = (error, error, 0)
            return true
        }
        let patience = canZoom && error > tolerances.farError ? tolerances.farStuckSeconds : tolerances.stuckSeconds
        // Counts only while this tip shows, so a quick "aim left" in between doesn't start it over.
        attempt.seconds += sinceLastUpdate
        // Getting closer earns time back, but only as much as it helped. Someone who sways gets closer now and then too.
        if error < attempt.best * 0.9 {
            attempt.seconds = max(0, attempt.seconds - patience * (1 - error / attempt.best))
            attempt.best = error
        }
        attempt.worst = max(attempt.worst, error)
        attempts[part] = attempt
        guard attempt.seconds > patience else { return true }
        givenUp[part] = attempt.worst
        attempts[part] = nil
        return false
    }

    /// A new tip has to win a few times in a row before it shows.
    mutating func settle(_ next: CoachInstruction) -> CoachInstruction {
        guard let current = instruction, current.shootText != next.shootText else {
            if instruction == nil { shownAt = clock }
            instruction = next
            pendingText = nil
            pendingCount = 0
            return next
        }
        if pendingText == next.shootText {
            pendingCount += 1
        } else {
            pendingText = next.shootText
            pendingCount = 1
        }
        guard pendingCount >= switchAfter else { return current }
        instruction = next
        shownAt = clock
        pendingText = nil
        pendingCount = 0
        return next
    }
}

/// One person in the photo and the one who copies them: how they pose and are lit, and what they still have to change.
private struct PersonCoach {
    let spec: ShotSpec
    let tolerances: CoachTolerances
    /// Which of two people. Nil when they are alone.
    let side: CoachInstruction.Audience?
    /// Limbs only a person can compare, see `PoseMatcher.unreadable`.
    let unreadable: [PoseJoint]
    private let referencePose: PoseSkeleton?
    private let referenceShapes: [BodyShape]
    /// The big model reads the photo and the live frame alike, so there are no habits of the small one to make up for.
    private var photoShapes: [BodyShape] { isClose ? Array(referenceShapes.prefix(1)) : referenceShapes }
    var releaseFraction: Double { isClose ? tolerances.closeReleaseFraction : tolerances.releaseFraction }
    var limbLimit: Double { isClose ? tolerances.closeLimbDegrees : tolerances.limbDegrees }

    /// The last readings, smoothed.
    private(set) var reading = LiveReading()
    private(set) var shape: BodyShape?
    private(set) var match: PoseMatch?
    /// `shape` is from the big model.
    private(set) var isClose = false
    /// See `LiveReading.closeLook`.
    private var closeLook: Int?
    /// See `LiveCoach.matchedLook`.
    var matchedLook: Int?
    private var bearings: [PoseJoint: SIMD3<Float>] = [:]
    /// Nil while they show.
    private var legsHiddenFor: Double?
    private var handsHiddenFor: [PoseJoint: Double] = [:]
    private var bestFaceLight: Double?

    var details: PhotoDetails?
    var looksAtHands = false
    var handIsEmpty: Bool?
    private var waitedForLook = 0.0
    /// How long each limb the camera can't judge has been asked about.
    var compareShown: [PoseJoint: Double] = [:]
    /// The hand that holds something in the photo, and what.
    var holding: (hand: PoseJoint, object: String)? {
        let held = details?.touches?.filter(\.isHeld) ?? []
        return (held.first { spec.hands?[$0.hand] != nil } ?? held.first).map { ($0.hand, $0.object) }
    }
    var handToCheck: PoseJoint? {
        guard looksAtHands, handIsEmpty != false, handIsEmpty == true || waitedForLook < tolerances.lookSeconds,
              let hand = holding?.hand, shape?.hands[hand] != nil || reading.confirmed.contains(hand) else { return nil }
        return hand
    }
    /// A match can't start while a hand or the legs from the photo are out of sight. Once it has, one bad look doesn't end it.
    var isMissingSomething: Bool {
        legsHiddenFor != nil || !handsHiddenFor.isEmpty || (handToCheck != nil && handIsEmpty == nil)
    }

    init(spec: ShotSpec, referencePose: PoseSkeleton?, tolerances: CoachTolerances, side: CoachInstruction.Audience? = nil) {
        self.spec = spec
        self.referencePose = referencePose
        self.tolerances = tolerances
        self.side = side
        referenceShapes = spec.body.map { [$0, spec.quickBody].compactMap { $0.map { BodyShape($0, aspect: spec.imageAspect, hands: spec.hands ?? [:]) } } } ?? []
        unreadable = PoseMatcher.unreadable(referenceShapes, seen: spec.seenJoints)
    }

    var canJudgePose: Bool {
        PoseMatcher.compare(reference: referencePose, live: referencePose) != nil
            || referenceShapes.first.flatMap { PoseMatcher.compare(references: referenceShapes, live: $0) } != nil
    }

    /// Whether a look after `matched` shows a match as well.
    mutating func isConfirmed(after matched: Int?) -> Bool {
        guard let closeLook else { return false }
        matchedLook = matched ?? closeLook
        return matched.map { closeLook > $0 } ?? false
    }

    mutating func forget() {
        reading = LiveReading()
        bestFaceLight = nil
        forgetPose()
    }

    mutating func forgetPose() {
        matchedLook = nil
        closeLook = nil
        isClose = false
        match = nil
        shape = nil
        legsHiddenFor = nil
        handsHiddenFor = [:]
        bearings = [:]
    }

    /// Everything but the body. `new` is how the picture shows it.
    mutating func absorb(_ new: LiveReading, smoothing: Smoothing) {
        guard let box = new.subjectBox else { return }
        reading.subjectBox = reading.subjectBox.map { old in
            CGRect(x: smoothing.blend(old.minX, box.minX), y: smoothing.blend(old.minY, box.minY),
                   width: smoothing.blend(old.width, box.width), height: smoothing.blend(old.height, box.height))
        } ?? box
        reading.distanceMeters = new.distanceMeters.map { smoothing.blend(reading.distanceMeters, $0) }
        reading.faceLight = new.faceLight.map { smoothing.blend(reading.faceLight, $0) }
        if let light = reading.faceLight { bestFaceLight = max(bestFaceLight ?? light, light) }
        reading.light = new.light.map { light in
            PhotoLight(backgroundStops: smoothing.blend(reading.light?.backgroundStops, light.backgroundStops),
                       blownBackground: smoothing.blend(reading.light?.blownBackground, light.blownBackground),
                       faceSideStops: light.faceSideStops)
        }
        reading.sceneBrightness = new.sceneBrightness
        reading.faceTurn = new.faceTurn
        reading.torsoJoints = new.torsoJoints.reduce(into: [:]) { result, joint in
            result[joint.key] = reading.torsoJoints[joint.key].map {
                CGPoint(x: smoothing.blend($0.x, joint.value.x), y: smoothing.blend($0.y, joint.value.y))
            } ?? joint.value
        }
        reading.isFaceOnly = new.isFaceOnly
        reading.frameAspect = new.frameAspect
        reading.pose = new.pose
        reading.confirmed = new.confirmed
        reading.awaitingLook = new.awaitingLook
        reading.silhouette = new.silhouette
    }

    /// Returns the hands that show again after being out of sight. `hidesLegs` is nil when that isn't known.
    mutating func follow(_ body: Body3D, in new: LiveReading, aspect: CGFloat, hidesLegs: Bool?, seconds: Double, smoothing: Smoothing) -> [PoseJoint] {
        if let hidesLegs { legsHiddenFor = hidesLegs ? (legsHiddenFor ?? 0) + seconds : nil }
        var returned: [PoseJoint] = []
        for hand in [PoseJoint.leftWrist, .rightWrist] where spec.hands?[hand] != nil || holding?.hand == hand {
            let isHidden = new.hiddenHands?.contains(hand) == true
            if !isHidden, handsHiddenFor[hand, default: 0] > tolerances.hiddenSeconds { returned.append(hand) }
            handsHiddenFor[hand] = isHidden ? handsHiddenFor[hand, default: 0] + seconds : nil
        }
        let freshLook = new.closeLook != nil && new.closeLook != closeLook
        (isClose, closeLook) = (new.closeBody != nil, new.closeLook)
        let look = BodyShape(new.closeBody ?? body, aspect: new.frameAspect ?? aspect, hands: new.hands ?? [:])
        shape = freshLook ? look : look.blended(from: shape, by: Float(smoothing.share))
        if handToCheck != nil, handIsEmpty == nil { waitedForLook += seconds }
        for limb in PoseMatcher.limbs {
            for (joint, line) in [(limb.bend, look.line(limb.root, limb.bend)), (limb.end, look.line(limb.bend, limb.end))] {
                let way = line / max(simd_length(line), 0.001)
                bearings[joint] = bearings[joint].map { simd_mix($0, way, SIMD3(repeating: Float(smoothing.share) * 0.4)) } ?? way
            }
        }
        return returned
    }

    mutating func compare(with new: LiveReading, uprightTip: Double?, cameraRise: Double?) {
        // The small model mixes up the limbs of two people who touch.
        guard side == nil || isClose else { return match = nil }
        match = shape.flatMap { PoseMatcher.compare(references: photoShapes, live: $0, doubt: isClose ? [:] : doubt(seen: Set(new.joints.keys), disputed: new.disputed),
                                                    exposed: exposed(new.confirmed), uprightTip: uprightTip, cameraRise: cameraRise) }
            ?? PoseMatcher.compare(reference: referencePose, live: new.pose)
    }

    /// A joint that keeps moving between readings is usually misread, or the person is still moving it.
    /// A disputed one isn't judged at all: no tip beats a confident wrong one.
    private func doubt(seen: Set<PoseJoint>, disputed: Set<PoseJoint>) -> [PoseJoint: Double] {
        PoseMatcher.limbs.reduce(into: [:]) { result, limb in
            for (from, to) in [(limb.root, limb.bend), (limb.bend, limb.end)] {
                guard disputed.isDisjoint(with: [from, to]) else { result[to] = .infinity; continue }
                // Directions that disagree average out to a shorter one.
                let wobble = bearings[to].map { Double(acos(max(-1, min(1, simd_length($0))))) * 180 / .pi } ?? 0
                result[to] = wobble * tolerances.wobbleRoom + (seen.isSuperset(of: [from, to]) ? 0 : tolerances.unseenDegrees)
            }
        }
    }

    /// The ends of limbs in plain sight live, such as a raised hand, whose limb in the photo is behind something.
    private func exposed(_ confirmed: Set<PoseJoint>) -> Set<PoseJoint> {
        guard let photo = spec.seenJoints else { return [] }
        return Set(PoseMatcher.limbs.filter { confirmed.isSuperset(of: [$0.root, $0.bend, $0.end]) && !photo.isSuperset(of: [$0.bend, $0.end]) }.map(\.end))
    }

    /// Which way someone next to the other person turns or leans, in words without left or right. Angles are positive toward
    /// the right of the picture, and 0 is toward the camera.
    private func way(from live: Double, to wanted: Double) -> String? {
        guard let side else { return nil }
        let partner = side == .left ? 90.0 : -90
        let ways = [("toward you", 0), ("toward \(CoachInstruction.partner)", partner), ("away from \(CoachInstruction.partner)", -partner), ("away from you", 180)]
        let gains = ways.map { abs(LiveCoach.angleDifference(live, $0.1)) - abs(LiveCoach.angleDifference(wanted, $0.1)) }
        return zip(ways, gains).first { $0.1 > gains.max()! - 1 }?.0.0
    }

    /// Nil when only a flat pose is known.
    func turnProblem(showing: [CoachInstruction]) -> Problem? {
        guard let match, match.cue.isEmpty else { return nil }
        let wanted = referenceShapes.first?.yawDegrees
        var turn = CoachInstruction.subjectTurn(degrees: match.turnDegrees, target: wanted, way: wanted.flatMap { way(from: match.turnDegrees - $0, to: -$0) })
        if let old = showing.first(where: { $0.part == turn.part }),
           old.kind == turn.kind || abs(match.turnDegrees) > 135 { turn = old }
        return Problem(tip: turn, error: abs(match.turnDegrees) / tolerances.yawDegrees)
    }

    func poseProblems(showing: [CoachInstruction]) -> [Problem] {
        guard let match else { return [] }
        guard match.cue.isEmpty else {
            guard match.score < tolerances.poseScore else { return [] }
            var tip = CoachInstruction.adjustPose(match.cue)
            tip.correction = match.correction
            return [Problem(tip: tip, error: Double(100 - match.score) / Double(100 - tolerances.poseScore))]
        }
        var problems: [Problem] = []
        let posture = postureProblem
        if let posture { problems.append(posture) }
        if let head = headProblem { problems.append(head) }
        let legsHidden = (legsHiddenFor ?? 0) > tolerances.hiddenSeconds
        let legs = legsHidden ? Problem(tip: .showLegs, error: 2) : legProblem, lean = leanProblem
        if (posture?.error ?? 0) == 0 { problems += [legs, lean].compactMap { $0 } }
        // These change both legs or the whole back at once, so one limb at a time would only be confusing.
        let legsMove = (posture?.error ?? 0) > 0 || (legs?.error ?? 0) > 1, backMoves = (lean?.error ?? 0) > 1
        let hidden = [PoseJoint.leftWrist, .rightWrist].filter { handsHiddenFor[$0, default: 0] > tolerances.hiddenSeconds }
        problems += hidden.map { hand in
            Problem(tip: .show(hand, holding: details?.touches?.first { $0.hand == hand && $0.isHeld }?.object), error: 2)
        }
        var occupied = Set(hidden)
        if handIsEmpty == true, let holding, !hidden.contains(holding.hand) {
            problems.append(Problem(tip: .show(holding.hand, holding: holding.object), error: 2))
            occupied.insert(holding.hand)
        } else if let prop = propHeightProblem, prop.error > 1, let hand = prop.tip.correction {
            problems.append(prop)
            occupied.insert(hand)
        }
        let fixes = match.fixes.filter { fix in
            fix.joint == .leftAnkle || fix.joint == .rightAnkle ? !legsMove : fix.joint.map { !occupied.contains($0) } ?? !backMoves
        }
        let misplaced = fixes.filter { $0.spot != nil && !$0.isThere && $0.degrees > limbLimit }
        let resting = fixes.filter { $0.spot == nil && !$0.isNear && $0.degrees > limbLimit }
            .compactMap { $0.joint.flatMap { details?.support(of: $0) } }
        return problems + fixes.map { fix in
            let error = max(fix.handGap, fix.degrees / (fix.joint == nil ? tolerances.leanDegrees : limbLimit) * (fix.isThere ? tolerances.placedHandRoom : 1))
            if let hand = fix.joint, let spot = fix.spot, !fix.isThere {
                let inPocket = details?.isInPocket(hand) ?? false
                let both = misplaced.count == 2 && misplaced[0].spot == misplaced[1].spot
                    && (spot != .hip || misplaced.allSatisfy { $0.joint.map { details?.isInPocket($0) ?? false } == inPocket })
                let places = Set([true, false].filter { both || $0 == (hand == .leftWrist) }.map { referenceShapes.first?.placeByHead(isLeft: $0) })
                return Problem(tip: .place(spot, hand: hand, both: both, inPocket: inPocket, byHead: places.count == 1 ? places.first! : nil), error: error)
            }
            if let hand = fix.joint, fix.spot == nil, !fix.isNear, let object = details?.support(of: hand) {
                return Problem(tip: .rest(on: object, hand: hand, both: resting == [object, object]), error: error)
            }
            if let ankle = fix.joint, let anchor = referenceShapes.first?.footAnchor(ankle),
               photoShapes.allSatisfy({ $0.footAnchor(ankle) == anchor }), shape?.footAnchor(ankle) != anchor {
                return Problem(tip: .plant(ankle, under: anchor), error: error)
            }
            // Keeps the same words while they still bring the limb closer.
            let kept = showing.first { $0.kind == .adjustPose && $0.correction == fix.joint }.flatMap(\.move)
                .flatMap { move in (fix.gains[move] ?? 0) > (fix.joint == nil ? 0.05 : 2) ? move : nil }
            let move = kept ?? fix.best, lean = (move == .left ? 90.0 : -90) - (shape?.yawDegrees ?? 0)
            return Problem(tip: .adjustPose(fix, move, way: way(from: lean + 180, to: lean)), error: error)
        }
    }

    /// Turning around the vertical leaves height unchanged. Changing camera elevation does not.
    private var propHeightProblem: Problem? {
        guard let holding, handIsEmpty != true, handsHiddenFor[holding.hand] == nil,
              let shape, let match, abs(match.riseDegrees) <= tolerances.riseDegrees else { return nil }
        let byHand = shape.hands[holding.hand] != nil && spec.hands?[holding.hand] != nil
        guard byHand || (reading.confirmed.contains(holding.hand) && spec.seenJoints?.contains(holding.hand) == true) else { return nil }
        func height(_ body: BodyShape) -> Float {
            body.handOffset(from: .side, isLeft: holding.hand == .leftWrist, byHand: byHand).y
        }
        let gaps = photoShapes.map { height($0) - height(shape) }
        guard let gap = gaps.min(by: { abs($0) < abs($1) }), gaps.allSatisfy({ $0 * gap > 0 }) else { return nil }
        let side = holding.hand == .leftWrist ? "left" : "right"
        let action = gap > 0 ? "raise" : "lower"
        return Problem(tip: .goal("\(action) their \(side) hand holding \(holding.object)", correction: holding.hand),
                       error: Double(abs(gap)) / (byHand ? 0.25 : 0.3))
    }

    /// Crossed legs or a lifted foot. Crossing them barely turns either leg, so the feet are measured from each other:
    /// two readings of the same photo were this far apart at most 6% of the time, and other poses at least 80%.
    private var legProblem: Problem? {
        guard let wanted = referenceShapes.first?.legSpot, photoShapes.allSatisfy({ [nil, wanted].contains($0.legSpot) }),
              let shape, let feet = shape.feetOffset,
              let gap = photoShapes.compactMap({ $0.feetOffset.map { simd_distance($0, feet) } }).min() else { return nil }
        return Problem(tip: .legs(wanted), error: shape.legSpot == wanted ? 0 : Double(gap) / 0.5, weight: 0.8)
    }

    /// Something holds them up in the photo. Leaning at least half as far counts as doing the same.
    private var leanProblem: Problem? {
        guard let live = shape?.sideLean, let wanted = referenceShapes.first?.sideLean, abs(wanted) > 0.26,
              photoShapes.allSatisfy({ ($0.sideLean ?? wanted) / wanted > 0.5 }) else { return nil }
        return Problem(tip: .lean(on: details?.support), error: Double(min(max(2 * (1 - live / wanted), 0), 2)), weight: 0.8)
    }

    /// The ears show which way a head points from any side. Looking up or down needs a face.
    private var headProblem: Problem? {
        let looksAway = spec.faceTurn == nil && details?.looksAtCamera != true
            && spec.body.map { $0.pointsPerMeter > 0.25 && CGRect(x: 0, y: 0, width: 1, height: 1).contains($0.head) } ?? false
        // From the wrong side, a head points the wrong way too.
        guard let match, abs(match.turnDegrees) <= tolerances.yawDegrees,
              let yaw = shape?.headYawDegrees ?? reading.faceTurn?.yaw,
              let wanted = photoShapes.compactMap(\.headYawDegrees).min(by: {
                  abs(LiveCoach.angleDifference($0, yaw)) < abs(LiveCoach.angleDifference($1, yaw))
              }) ?? spec.faceTurn?.yaw ?? referenceShapes.last?.headYawDegrees else { return nil }
        let looksAtPartner = side.map { (40...140).contains($0 == .left ? wanted : -wanted) } ?? false
        // The ears miss how far a head is turned when a hand or hair is in the way. A big head without a face in the photo
        // is turned well away, so a live face that looks at the camera can't match it.
        if looksAway, abs(wanted) > 25, let face = reading.faceTurn {
            let side = wanted > 0 ? 1.0 : -1, toward = face.yaw * side
            if toward < 25 {
                return Problem(tip: .head(from: face, to: FaceTurn(yaw: 70 * side, pitch: face.pitch), looksAtCamera: false,
                                          way: way(from: face.yaw, to: 70 * side), looksAtPartner: looksAtPartner), error: (70 - toward) / 45, weight: 0.7)
            }
        }
        let target = FaceTurn(yaw: wanted, pitch: spec.faceTurn?.pitch ?? 0)
        let live = FaceTurn(yaw: yaw, pitch: reading.faceTurn?.pitch ?? target.pitch)
        return Problem(tip: .head(from: live, to: target, looksAtCamera: details?.looksAtCamera, body: referenceShapes.first?.yawDegrees.map { -$0 },
                                  way: way(from: yaw, to: wanted), looksAtPartner: looksAtPartner),
                       error: max(abs(LiveCoach.angleDifference(wanted, yaw)), spec.faceTurn == nil ? 0 : abs(target.pitch - live.pitch)) / (isClose ? tolerances.closeHeadDegrees : tolerances.headDegrees),
                       weight: 0.7)
    }

    /// Sitting instead of standing, or the other way around. Nil when the photo or its second reading isn't clear about it.
    private var postureProblem: Problem? {
        guard let wanted = referenceShapes.first?.posture, let live = shape?.posture,
              photoShapes.allSatisfy({ $0.posture == nil || $0.posture == wanted }) else { return nil }
        // The legs have to be off as well: a pose near the line between the two can be called either.
        let legs = match?.fixes.filter { $0.joint == .leftAnkle || $0.joint == .rightAnkle }.map(\.degrees).max() ?? 0
        return Problem(tip: .posture(wanted, isLow: referenceShapes[0].isLow),
                       error: live == wanted || legs <= limbLimit ? 0 : 4, weight: 2)
    }

    var lightTip: CoachInstruction? {
        if faceIsInShadow { return .faceShadow }
        guard let target = spec.light, let live = reading.light else { return nil }
        if live.blownBackground - target.blownBackground > tolerances.blownBackground { return .backgroundTooBright }
        // The camera exposes for the person, so a dark hedge behind them can look like a dark place.
        let change = live.backgroundStops - target.backgroundStops, brightness = reading.sceneBrightness
        if change < -tolerances.sceneLight { return brightness.map { $0 < tolerances.dimPlace } ?? true ? .sceneTooDark : nil }
        return change > tolerances.sceneLight && brightness.map { $0 > tolerances.sunnyPlace } ?? true ? .sceneTooBright : nil
    }

    private var faceIsInShadow: Bool {
        guard let light = reading.faceLight else { return false }
        // A reference with a shadowed face is probably a silhouette on purpose.
        if let target = spec.faceLight, light > target - 0.5 { return false }
        return light < -tolerances.faceShadow
            || (light < -1 && (bestFaceLight ?? light) - light > tolerances.faceShadowDrop)
    }
}

/// What a finished photo says about the pose, by the limits the live camera uses, so the two never disagree.
enum TakeVerdict: Equatable {
    /// Too little of someone shows to say anything.
    case unclear
    case matches
    case fix(TakeFix)

    /// `photo` and `take` have the same people, from left to right. `isClose` says the big model read the take.
    init(photo: [ShotSpec], take: [ShotSpec], details: PhotoDetails?, isClose: Bool = true) {
        guard !photo.isEmpty, photo.count == take.count else { self = .unclear; return }
        var worst: (urgency: Double, fix: TakeFix)?, showsAll = true
        for index in photo.indices {
            let side: CoachInstruction.Audience? = photo.count == 1 ? nil : index == 0 ? .left : .right
            var person = PersonCoach(spec: photo[index], referencePose: nil, tolerances: CoachTolerances(), side: side)
            if index == 0 { person.details = details }
            let spec = take[index], aspect = spec.imageAspect
            guard let wanted = photo[index].body, let body = spec.body, person.canJudgePose else { self = .unclear; return }
            var reading = LiveReading(frameAspect: aspect)
            reading.subjectBox = body.box(aspect: aspect)
            reading.confirmed = spec.seenJoints ?? []
            reading.joints = body.visible.filter { reading.confirmed.contains($0.key) }
            reading.hands = spec.hands
            reading.faceTurn = spec.faceTurn
            reading.body = body
            if isClose { (reading.closeBody, reading.closeLook) = (body, 1) }
            let smoothing = Smoothing(after: 0)
            person.absorb(reading, smoothing: smoothing)
            _ = person.follow(body, in: reading, aspect: aspect, hidesLegs: nil, seconds: 0, smoothing: smoothing)
            person.compare(with: reading, uprightTip: nil, cameraRise: nil)
            guard let match = person.match, let live = person.shape else { self = .unclear; return }
            // A limb below the edge of the take is framing, and says nothing about the pose.
            let chains = PoseMatcher.limbs.map { [$0.root, $0.bend, $0.end] }
            func chain(of joint: PoseJoint) -> [PoseJoint] { chains.first { $0.contains(joint) } ?? [] }
            let shape = BodyShape(wanted, aspect: photo[index].imageAspect)
            // The small model gets a lot of room where Vision doesn't back it up, so its silence isn't a match.
            let sure = isClose ? live.shown : Set(reading.joints.keys)
            showsAll = showsAll && chains.allSatisfy { !shape.shown.isSuperset(of: $0) || sure.isSuperset(of: $0.prefix(2)) }
            let problems = ([person.turnProblem(showing: [])].compactMap { $0 } + person.poseProblems(showing: [])).filter { problem in
                problem.error > 1 && problem.tip.correction.map { live.shown.isSuperset(of: chain(of: $0).prefix(2)) } ?? true
            }
            guard let problem = problems.max(by: { $0.urgency < $1.urgency }), problem.urgency > worst?.urgency ?? 0 else { continue }
            // "Both hands" is two problems with the same words.
            let joints = problems.filter { $0.tip.shootText == problem.tip.shootText }.compactMap(\.tip.correction)
            var tip = problem.tip
            tip.who = side
            let there = shape.tipped(by: -match.riseDegrees).turned(by: -match.turnDegrees)
            let text = details?.isMirror == true ? problem.tip.mirrorText : problem.tip.posingText
            worst = (problem.urgency, TakeFix(person: index, tip: tip, text: side.map { "On the \($0.rawValue): \(text.prefix(1).lowercased())\(text.dropFirst())" } ?? text,
                                              limbs: Set(joints.compactMap(PoseBody.part)),
                                              body: joints.reduce(body) { $0.bent(chain(of: $1), like: there, aspect: aspect) }))
        }
        self = worst.map { .fix($0.fix) } ?? (showsAll ? .matches : .unclear)
    }
}

/// The one thing to change.
struct TakeFix: Equatable {
    /// Which of two people, from the left.
    let person: Int
    /// The same for the camera.
    let tip: CoachInstruction
    let text: String
    /// Empty when it isn't about an arm or leg.
    let limbs: Set<PoseBody.Part>
    /// Their own body in the take, with those limbs where they should be.
    let body: Body3D
}

/// Where everyone should be in the picture and how big, and what the phone has to do for it.
private struct FramingCoach {
    let spec: ShotSpec
    let tolerances: CoachTolerances
    /// Of the live frame.
    private(set) var aspect: CGFloat
    var guidePlacement: PoseGuidePlacement { didSet { placeTarget() } }
    var visibleRegion = FrameMapping.visibleRegion {
        didSet { if visibleRegion != oldValue { placeTarget() } }
    }
    /// Around everyone.
    private(set) var targetBox: CGRect?
    var roll: Double?, pitch: Double?
    var canZoomOut = false, canZoomIn = false
    var zoom: CGFloat = 1
    var framesItself = false
    var canEnlarge = true
    var frame = AutoFrame()
    /// Where `frame` is gliding to. Tips are about what is still off from there.
    private var frameGoal = AutoFrame()
    private var isReframing = false

    private let referencePose: PoseSkeleton?
    private let referenceBox: CGRect?
    private let referenceFocalRatio: CGFloat
    private var places: [Place]

    /// One of the people: where the photo has them, and where they are.
    private struct Place {
        let spec: ShotSpec
        /// The photo cuts off the hips, so where they are is a guess and the head and shoulders say how someone is framed.
        let framesHead: Bool
        var spot: BodySpot?
        var wantedSpot: BodySpot?
        /// From the head to the lower foot in the photo, in frame heights, and which feet it shows. Nil without any.
        var wantedReach: (length: CGFloat, feet: [PoseJoint])?
        /// The head and feet the photo shows with room to spare. Nil stands for the head.
        var whole: [PoseJoint?] = []
        /// Around the same parts of the person, in meters past each edge of the picture.
        var past: Edges?
        var ankles: Set<PoseJoint> { Set(whole.compactMap { $0 }) }
        var box: CGRect? { FrameMapping.boundingBox(of: spec.silhouette) ?? spec.subjectBox }

        init(spec: ShotSpec) {
            self.spec = spec
            framesHead = spec.body.map { !BodyShape($0, aspect: spec.imageAspect).shown.isSuperset(of: [.leftHip, .rightHip]) } ?? false
        }
    }

    init(specs: [ShotSpec], referencePose: PoseSkeleton?, tolerances: CoachTolerances, aspect: CGFloat, guidePlacement: PoseGuidePlacement) {
        spec = specs[0]
        places = specs.map(Place.init)
        self.referencePose = referencePose
        self.tolerances = tolerances
        self.aspect = aspect
        self.guidePlacement = guidePlacement
        switch spec.focalSource {
        case .exif(let millimeters) where millimeters > 0:
            referenceFocalRatio = CGFloat(LensModel.phoneMainEquivalentMM / millimeters)
        default:
            referenceFocalRatio = 1
        }
        let boxes = places.compactMap(\.box)
        referenceBox = boxes.dropFirst().reduce(boxes.first) { $0?.union($1) }
        placeTarget()
    }

    private mutating func placeTarget() {
        targetBox = FrameMapping.mapTarget(silhouette: places.count == 1 ? spec.silhouette : [], fallback: places.count == 1 ? spec.subjectBox : referenceBox,
                                           fromAspect: spec.imageAspect, intoAspect: aspect,
                                           focalRatio: referenceFocalRatio, region: visibleRegion).map { guidePlacement.applying(to: $0) }
        for index in places.indices {
            let spec = places[index].spec, wanted = placed(spec.quickBody ?? spec.body)
            places[index].wantedSpot = wanted.map { BodySpot($0, aspect: aspect, byHead: places[index].framesHead) }
            places[index].wantedReach = wanted.flatMap { body in
                let feet = [PoseJoint.leftAnkle, .rightAnkle].filter { body.points[$0].map(visibleRegion.contains) ?? false }
                return reach(of: body, to: feet).map { ($0, feet) }
            }
            places[index].whole = wanted.map { body in
                ([nil, .leftAnkle, .rightAnkle] as [PoseJoint?]).filter { part in
                    part.map { spec.seenJoints?.contains($0) ?? false } ?? true && visibleRegion.contains(area(of: part, on: body))
                }
            } ?? []
        }
    }

    /// From the photo to where the guide is drawn.
    private func placed(_ point: CGPoint, in targetBox: CGRect, from box: CGRect) -> CGPoint {
        CGPoint(x: targetBox.minX + (point.x - box.minX) / box.width * targetBox.width,
                y: targetBox.minY + (point.y - box.minY) / box.height * targetBox.height)
    }

    func placed(_ body: Body3D?) -> Body3D? {
        guard let targetBox, let box = referenceBox, box.width > 0, box.height > 0 else { return nil }
        return body?.moved { placed($0, in: targetBox, from: box) }
    }

    /// Where each of them should be, for finding them.
    var targetBoxes: [CGRect] {
        guard places.count > 1, let targetBox, let whole = referenceBox, whole.width > 0, whole.height > 0 else { return [targetBox ?? LiveSubjectSelector.anywhere] }
        return places.map { place in
            guard let box = place.box else { return targetBox }
            let corner = placed(box.origin, in: targetBox, from: whole)
            return CGRect(x: corner.x, y: corner.y, width: box.width / whole.width * targetBox.width, height: box.height / whole.height * targetBox.height)
        }
    }

    private func spot(of body: Body3D, in place: Place) -> BodySpot {
        var spot = BodySpot(body, aspect: aspect, byHead: place.framesHead)
        // With longer legs than in the photo, matching the torso would cut off the feet. As tall as in the photo is big enough.
        if let wantedSpot = place.wantedSpot, let wantedReach = place.wantedReach, spot.size < wantedSpot.size, let reach = reach(of: body, to: wantedReach.feet) {
            spot.size = max(spot.size, wantedSpot.size * min(1, reach / wantedReach.length))
        }
        return spot
    }

    private func reach(of body: Body3D, to feet: [PoseJoint]) -> CGFloat? {
        feet.compactMap { body.points[$0]?.y }.max().map { $0 - body.head.y }.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Room for the whole head or foot.
    private func area(of part: PoseJoint?, on body: Body3D) -> CGRect {
        let room = body.pointsPerMeter * (part == nil ? 0.12 : 0.07)
        return CGRect(origin: part.flatMap { body.points[$0] } ?? body.head, size: .zero).insetBy(dx: -room / aspect, dy: -room)
    }

    private func area(of place: Place, on body: Body3D) -> CGRect {
        place.whole.map { area(of: $0, on: body) }.reduce(CGRect.null) { $0.union($1) }
    }

    /// What everyone shares is up to the phone. The rest is up to them.
    private func mean(_ values: [CGFloat]) -> CGFloat { values.reduce(0, +) / CGFloat(values.count) }
    private func meanRatio(_ values: [CGFloat]) -> CGFloat { values.count == 1 ? values[0] : exp(mean(values.map { log($0) })) }

    mutating func forget(_ index: Int) {
        places[index].spot = nil
        places[index].past = nil
    }

    /// Slides the picture for new readings.
    mutating func look(at readings: [LiveReading]) {
        if let aspect = readings.lazy.compactMap(\.frameAspect).first, aspect.isFinite, aspect > 0, aspect != self.aspect {
            self.aspect = aspect
            placeTarget()
        }
        let bodies = readings.compactMap(\.body)
        if bodies.count == places.count { reframe(for: bodies) }
    }

    /// The way the picture will show it.
    func shown(_ reading: LiveReading) -> LiveReading { frameGoal.shown(reading) }

    /// Returns false when `body`, which is where it shows in the picture, is too far from the last one to be the same person at the same zoom.
    mutating func follow(_ body: Body3D, _ index: Int, smoothing: Smoothing) -> Bool {
        let new = spot(of: body, in: places[index])
        let isSame = places[index].spot.map { hypot(new.center.x - $0.center.x, new.center.y - $0.center.y) <= 0.25 && (0.75...1.33).contains(new.size / $0.size) } ?? true
        if !isSame { forget(index) }
        places[index].spot = places[index].spot.map { old in
            BodySpot(center: CGPoint(x: smoothing.blend(old.center.x, new.center.x), y: smoothing.blend(old.center.y, new.center.y)),
                     size: smoothing.blend(old.size, new.size), scale: smoothing.blend(old.scale, new.scale))
        } ?? new
        measureEdges(of: body, index, smoothing: smoothing)
        return isSame
    }

    private mutating func measureEdges(of body: Body3D, _ index: Int, smoothing: Smoothing) {
        let region = visibleRegion, keep = area(of: places[index], on: body), past = places[index].past
        guard !keep.isNull, body.pointsPerMeter > 0 else { places[index].past = nil; return }
        func meters(_ gap: CGFloat, _ old: Double?) -> Double { smoothing.blend(old, Double(gap / body.pointsPerMeter)) }
        places[index].past = Edges(left: meters((region.minX - keep.minX) * aspect, past?.left), right: meters((keep.maxX - region.maxX) * aspect, past?.right),
                                   top: meters(region.minY - keep.minY, past?.top), bottom: meters(keep.maxY - region.maxY, past?.bottom))
    }

    /// Whether something covers the feet that the photo shows. Nil when it shows neither a head nor feet to go by.
    func hidesLegs(of body: Body3D, _ index: Int, hidden: Set<PoseJoint>) -> Bool? {
        let ankles = places[index].ankles
        guard !places[index].whole.isEmpty else { return nil }
        // Feet below the picture are a matter of framing.
        return !ankles.isEmpty && ankles.allSatisfy { hidden.contains($0) && visibleRegion.contains(body.points[$0]!) }
    }

    /// The framing that puts everyone where the reference has them, as far as the lens sees enough around them.
    /// `bodies` are from the camera's whole frame.
    private func framing(for bodies: [Body3D]) -> AutoFrame? {
        let wanted = places.compactMap(\.wantedSpot), spots = zip(bodies, places).map { spot(of: $0, in: $1) }, region = visibleRegion
        guard wanted.count == places.count, spots.allSatisfy({ $0.size > 0 }) else { return nil }
        let keep = zip(bodies, places).map { area(of: $1, on: $0) }.reduce(CGRect.null) { $0.union($1) }
        let room = keep.isNull ? .infinity : min(region.width / keep.width, region.height / keep.height)
        let scale = max(min(meanRatio(zip(wanted, spots).map { $0.size / $1.size }), canEnlarge ? AutoFrame.maxScale : 1, room), 1)
        /// `from` to `to` has to stay in the picture, unless it doesn't fit anyway.
        func slide(_ wanted: CGFloat, _ live: CGFloat, _ low: CGFloat, _ high: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat {
            var offset = wanted - live * scale
            if !keep.isNull, (to - from) * scale <= high - low { offset = max(min(offset, high - to * scale), low - from * scale) }
            return min(max(offset, high - scale), low)
        }
        return AutoFrame(scale: scale, offset: CGPoint(x: slide(mean(wanted.map(\.center.x)), mean(spots.map(\.center.x)), region.minX, region.maxX, keep.minX, keep.maxX),
                                                       y: slide(mean(wanted.map(\.center.y)), mean(spots.map(\.center.y)), region.minY, region.maxY, keep.minY, keep.maxY)))
    }

    /// Slides the picture toward `framing(for:)`. Small differences are left alone, so it doesn't sway with every reading.
    private mutating func reframe(for bodies: [Body3D]) {
        guard framesItself, let wanted = framing(for: bodies) else { return }
        frameGoal = wanted
        let spots = zip(bodies, places).map { spot(of: $0, in: $1).center }
        let middle = CGPoint(x: mean(spots.map(\.x)), y: mean(spots.map(\.y))), from = frame.shown(middle), to = wanted.shown(middle)
        let gap = max(hypot(to.x - from.x, to.y - from.y), abs(wanted.scale / frame.scale - 1))
        isReframing = gap > (isReframing ? 0.01 : 0.03)
        if isReframing { frame = frame.eased(to: wanted, by: 0.35) }
    }

    /// How far everyone is from their place, and how many times too big. Nil until all of them are seen.
    private var offset: (x: CGFloat, y: CGFloat, size: CGFloat)? {
        let pairs = places.compactMap { place in place.spot.flatMap { spot in place.wantedSpot.map { (spot, $0) } } }
        guard pairs.count == places.count else { return nil }
        return (mean(pairs.map { $0.center.x - $1.center.x }), mean(pairs.map { $0.center.y - $1.center.y }), meanRatio(pairs.map { $0.size / $1.size }))
    }

    /// Whether zooming could do the same as this tip.
    func canZoom(_ tip: CoachInstruction.Kind) -> Bool { tip == .stepBack ? canZoomOut : tip == .stepCloser && canZoomIn }

    /// Where they are in the frame and how big. The 3D body stays right when someone is cut off or in another pose.
    func placeProblems(for people: [PersonCoach], _ picker: TipPicker) -> [Problem] {
        func across(_ offset: CGFloat) -> Problem {
            Problem(tip: offset < 0 ? .panLeft : .panRight, error: Double(abs(offset)) / tolerances.centerOffset, weight: 2)
        }
        func upDown(_ offset: CGFloat) -> Problem {
            Problem(tip: offset < 0 ? .aimUp : .aimDown, error: Double(abs(offset)) / tolerances.centerOffset, weight: 2)
        }
        func distance(_ size: CGFloat, limit: Double) -> Problem {
            // Someone who can't walk any further can still zoom.
            let walk = CoachInstruction.stepBack(meters: nil).part
            let zoom = !picker.hasGivenUp(on: walk) ? nil : size > 1 ? (canZoomOut ? CoachInstruction.zoomOut : nil) : (canZoomIn ? .zoomIn : nil)
            // Compare sizes as ratios: half as big is as wrong as twice as big.
            return Problem(tip: zoom ?? (size > 1 ? .stepBack(meters: nil) : .stepCloser(meters: nil)),
                    error: Double(size >= 1 ? size - 1 : 1 / max(size, 0.01) - 1) / limit, weight: 1.5)
        }
        if let offset {
            var problems = [across(offset.x), upDown(offset.y), distance(offset.size, limit: tolerances.sizeFraction)]
            // Only once the rest lines up, because standing in the right place usually brings the feet back too.
            if problems.allSatisfy({ $0.error <= 1 }), let fix = cutOffProblem(offset, people),
               !problems.contains(where: { $0.part == fix.part && $0.error >= fix.error }) {
                problems.removeAll { $0.part == fix.part }
                problems.append(fix)
            }
            return problems
        }
        guard places.count == 1, let target = targetBox, let box = people[0].reading.subjectBox else { return [] }
        if let fix = cutOffFix(box, target: target) { return [Problem(tip: fix, error: 4)] }
        let torso = torsoFraming(box, target: target, people[0].reading)
        let size = distance(torso?.size ?? box.height / max(target.height, 0.01),
                            limit: torso == nil ? tolerances.sizeFraction : tolerances.torsoSizeFraction)
        let offset = torso?.offset ?? CGSize(width: box.midX - target.midX, height: box.midY - target.midY)
        // When one fits inside the other, aiming only swaps which end is off. Distance fixes both.
        // A body cut off by the frame only looks small.
        let isWhole = torso == nil && box.minY > 0.01 && box.maxY < 0.97
        let inside = isWhole && box.minY > target.minY - 0.03 && box.maxY < target.maxY + 0.03
        let around = box.minY < target.minY + 0.03 && box.maxY > target.maxY - 0.03
        if size.error > 1, size.tip.kind == .stepCloser ? inside : around { return [across(offset.width), size] }
        return [across(offset.width), upDown(offset.height), size]
    }

    /// A head or foot past the edge although the photo shows it. Longer legs do that even when everything else lines up.
    private func cutOffProblem(_ offset: (x: CGFloat, y: CGFloat, size: CGFloat), _ people: [PersonCoach]) -> Problem? {
        let edges = places.compactMap(\.past)
        // A leg in the wrong place comes first. Its foot may well fit once it is right.
        guard edges.count == places.count, !zip(people, places).contains(where: { person, place in
            person.match?.fixes.contains { $0.joint.map(place.ankles.contains) ?? false && $0.degrees > person.limbLimit } ?? false
        }) else { return nil }
        let past = edges.dropFirst().reduce(edges[0]) { Edges(left: max($0.left, $1.left), right: max($0.right, $1.right), top: max($0.top, $1.top), bottom: max($0.bottom, $1.bottom)) }
        let scale = mean(places.compactMap { $0.spot?.scale }), sides = max(past.left, past.right), ends = max(past.top, past.bottom), out = max(sides, ends)
        guard out > 0 else { return nil }
        // Aiming only helps when the other side has room and they stay about where the photo has them.
        let x = sides < ends ? 0 : (past.right > past.left ? 1 : -1) * CGFloat(sides) * scale / aspect
        let y = sides < ends ? (past.bottom > past.top ? 1 : -1) * CGFloat(ends) * scale : 0
        let fits = sides < ends ? past.top + past.bottom < 0 : past.left + past.right < 0
        let after = max(abs(offset.x - x), abs(offset.y - y))
        let tip: CoachInstruction = !fits || Double(after) > tolerances.centerOffset ? .stepBack(meters: nil)
            : y > 0 ? .aimDown : y < 0 ? .aimUp : x > 0 ? .panRight : .panLeft
        return Problem(tip: tip, error: out / tolerances.cutOffMeters, weight: 1.5)
    }

    /// What only the two of them can change: how far apart they stand, and whether one is closer to the phone than in the photo.
    func spaceProblems(_ picker: TipPicker) -> [Problem] {
        guard places.count == 2, let left = places[0].spot, let right = places[1].spot,
              let wantedLeft = places[0].wantedSpot, let wantedRight = places[1].wantedSpot else { return [] }
        // Measured by their own size, which is steadier than how many meters the model thinks someone is tall.
        let meters = sqrt(wantedLeft.size / wantedLeft.scale * wantedRight.size / wantedRight.scale)
        func space(_ left: BodySpot, _ right: BodySpot) -> Double { Double((right.center.x - left.center.x) * aspect / sqrt(left.size * right.size) * meters) }
        let wanted = space(wantedLeft, wantedRight), extra = space(left, right) - wanted
        let depth = Double(right.size / wantedRight.size * wantedLeft.size / left.size)
        // Whoever is too close steps back, or the other one comes closer when there is a wall.
        let (near, far): (CoachInstruction.Audience, CoachInstruction.Audience) = depth > 1 ? (.right, .left) : (.left, .right)
        let isStuck = picker.hasGivenUp(on: CoachInstruction.part(CoachInstruction.standBack.part, of: near))
        var apart = extra > 0 ? CoachInstruction.closerTogether : .moreSpace, step = isStuck ? CoachInstruction.standCloser : .standBack
        (apart.who, step.who) = (.both, isStuck ? far : near)
        return [Problem(tip: apart, error: abs(extra) / max(tolerances.spaceMeters, abs(wanted) * tolerances.spaceFraction), stage: .space),
                Problem(tip: step, error: (max(depth, 1 / depth) - 1) / tolerances.depthFraction, stage: .space)]
    }

    /// How far everyone sees the phone from the wrong height. Nil when someone's pose isn't known.
    private func rise(for people: [PersonCoach]) -> Double? {
        let rises = people.compactMap { $0.match?.riseDegrees }
        return rises.count == people.count ? rises.reduce(0, +) / Double(rises.count) : nil
    }

    /// How high the phone is. Nil when only a flat pose is known.
    func heightProblem(for people: [PersonCoach], _ picker: TipPicker) -> Problem? {
        guard let rise = rise(for: people), people.allSatisfy({ $0.match?.cue.isEmpty == true }) else { return nil }
        let tilts = !movingFixesPlacement(for: people, picker)
        var height = rise > 0 ? CoachInstruction.raisePhone(tilts: tilts) : .lowerPhone(tilts: tilts)
        if let old = picker.instruction, old.kind == height.kind { height = old }
        return Problem(tip: height, error: abs(rise) / tolerances.riseDegrees)
    }

    /// Whether they are too high or low in the frame because the phone is, so moving it is enough.
    func movingFixesPlacement(for people: [PersonCoach], _ picker: TipPicker) -> Bool {
        guard let rise = rise(for: people), let offset, !picker.hasGivenUp(on: "height"),
              abs(rise) > tolerances.riseDegrees || picker.instruction?.part == "height" else { return false }
        let y = Double(offset.y)
        // Raising the phone moves them down.
        return y * rise < 0 && abs(y) > tolerances.centerOffset && abs(y) < focalHeights * Double(frameGoal.scale) * tan(abs(rise) * .pi / 180)
    }

    /// How far the lens sees, in frame heights.
    private var focalHeights: Double {
        LensModel.focalLengthPixels(imageSize: CGSize(width: aspect, height: 1), equivalentMM: LensModel.phoneMainEquivalentMM) * Double(zoom)
    }

    /// See `PoseMatcher.compare`. The body model expects a longer lens than the phone's, so away from the middle
    /// of the frame it misjudges the direction someone is seen from.
    func uprightTip(_ index: Int) -> Double? {
        guard let pitch, let spot = places[index].spot else { return nil }
        let above = 0.5 - Double((spot.center.y - frameGoal.offset.y) / frameGoal.scale)
        let expected = Double(BodyReader.assumedFocal(CGSize(width: aspect, height: 1)))
        return -pitch - (atan(above / focalHeights) - atan(above / expected)) * 180 / .pi
    }

    /// How much higher the phone has to go to look at them like the photo does. Nil when either tilt isn't known. On pairs of real
    /// photos this was 2° off (median), and the bodies alone 6°, because people lean.
    func cameraRise(_ index: Int) -> Double? {
        let place = places[index]
        guard let pitch, let spot = place.spot, let tilt = place.spec.tilt, let body = place.spec.body else { return nil }
        let wanted = BodySpot(body, aspect: place.spec.imageAspect, byHead: place.framesHead).center.y
        let live = PhotoTilt(pitchDegrees: pitch, focalHeights: focalHeights)
        return tilt.degreesAbove(wanted) - live.degreesAbove((spot.center.y - frameGoal.offset.y) / frameGoal.scale)
    }

    /// How level the phone is, and how far away when only that was measured.
    func setupProblems(for people: [PersonCoach]) -> [Problem] {
        var problems: [Problem] = []
        if let roll { problems.append(Problem(tip: .level, error: abs(roll) / tolerances.rollDegrees, weight: 0.5)) }
        // A 3D body already settled the distance through its size.
        if people.count == 1, people[0].shape == nil, let measured = spec.distanceMeters, let live = people[0].reading.distanceMeters, measured > 0 {
            let target = measured / Double(guidePlacement.scale), error = (live - target) / target
            problems.append(Problem(tip: error > 0 ? .stepCloser(meters: live - target) : .stepBack(meters: target - live),
                                    error: abs(error) / tolerances.distanceFraction, weight: 0.5))
        }
        return problems
    }

    /// Position and size from joints both photos show, for when either body runs past the edge or
    /// has its feet hidden, and its outline says little about how close or centered it is.
    private func torsoFraming(_ box: CGRect, target: CGRect, _ reading: LiveReading) -> (offset: CGSize, size: CGFloat)? {
        guard let source = referenceBox, source.width > 0, source.height > 0,
              feetHidden(in: reading) || [box, source].contains(where: { $0.minY < 0.01 || $0.maxY > 0.99 }) else { return nil }
        let shared = spec.torsoJoints.keys.filter { reading.torsoJoints[$0] != nil }
        guard shared.count >= 3 else { return nil }
        let aspect = reading.frameAspect ?? 3.0 / 4.0
        func measure(_ points: [CGPoint]) -> (center: CGPoint, spread: CGFloat) {
            let count = CGFloat(points.count)
            let center = CGPoint(x: points.map(\.x).reduce(0, +) / count, y: points.map(\.y).reduce(0, +) / count)
            return (center, points.map { hypot(($0.x - center.x) * aspect, $0.y - center.y) }.reduce(0, +))
        }
        let wanted = measure(shared.compactMap { spec.torsoJoints[$0] }.map {
            CGPoint(x: target.minX + ($0.x - source.minX) / source.width * target.width,
                    y: target.minY + ($0.y - source.minY) / source.height * target.height)
        })
        let live = measure(shared.compactMap { reading.torsoJoints[$0] })
        guard wanted.spread > 0.02 else { return nil }
        return (CGSize(width: live.center.x - wanted.center.x, height: live.center.y - wanted.center.y),
                live.spread / wanted.spread)
    }

    /// An outline stops at the photo's edge, so a cut-off subject can look centered and the right size.
    private func cutOffFix(_ box: CGRect, target: CGRect) -> CoachInstruction? {
        guard let source = referenceBox else { return nil }
        // The guide is fitted inside the frame, so the reference itself says whether it was cut off.
        let top = box.minY < 0.01 && min(source.minY, target.minY) > 0.03
        let bottom = box.maxY > 0.99 && max(source.maxY, target.maxY) < 0.97
        // Already taller than wanted with part of them missing: no angle will fit the rest.
        if top || bottom, box.height > target.height * (1 + tolerances.sizeFraction) { return .stepBack(meters: nil) }
        if bottom { return top || box.minY < 0.05 ? .stepBack(meters: nil) : .aimDown }
        if top { return box.maxY > 0.95 ? .stepBack(meters: nil) : .aimUp }
        return nil
    }

    private func feetHidden(in reading: LiveReading) -> Bool {
        guard let referencePose, let live = reading.pose else { return false }
        let ankles: [PoseJoint] = [.leftAnkle, .rightAnkle]
        return ankles.contains { referencePose[$0] != nil } && !ankles.contains { live[$0] != nil }
    }

    /// How many meters each side of someone is past the edge of the picture. Below zero is room to spare.
    private struct Edges { var left, right, top, bottom: Double }

    private struct BodySpot {
        /// The middle of the torso, or of the head and shoulders.
        var center: CGPoint
        /// How long the torso is, or the neck and shoulders, in frame heights.
        var size: CGFloat
        /// Frame heights per meter.
        var scale: CGFloat

        init(center: CGPoint, size: CGFloat, scale: CGFloat) {
            self.center = center
            self.size = size
            self.scale = scale
        }

        init(_ body: Body3D, aspect: CGFloat, byHead: Bool) {
            let joints: [PoseJoint] = byHead ? [.leftShoulder, .rightShoulder] : [.leftShoulder, .rightShoulder, .leftHip, .rightHip]
            let spots = joints.compactMap { body.points[$0] } + (byHead ? [body.head] : [])
            center = CGPoint(x: spots.map(\.x).reduce(0, +) / CGFloat(spots.count), y: spots.map(\.y).reduce(0, +) / CGFloat(spots.count))
            let shape = BodyShape(body, aspect: aspect)
            scale = body.pointsPerMeter
            size = scale * CGFloat(byHead ? shape.neckAndShoulders : shape.torsoLength)
        }
    }
}

/// Maps reference-image coordinates into the live frame by angular size. The reference is
/// treated as a centered crop of a 3:4 capture; focalRatio accounts for a different lens.
enum FrameMapping {
    static func boundingBox(of points: [CGPoint]) -> CGRect? {
        guard points.count >= 3, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max(),
              maxX - minX > 0.03, maxY - minY > 0.03 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func map(_ point: CGPoint, fromAspect: CGFloat, intoAspect: CGFloat,
                    focalRatio: CGFloat = 1) -> CGPoint {
        let source = CGSize(width: fromAspect, height: 1)
        let destination = CGSize(width: intoAspect, height: 1)
        let sourceDiagonal = diagonal(LensModel.captureFrame(containing: source))
        let destinationDiagonal = diagonal(LensModel.captureFrame(containing: destination))
        let scale = destinationDiagonal / sourceDiagonal * focalRatio
        return CGPoint(x: 0.5 + (point.x - 0.5) * scale * source.width / destination.width,
                       y: 0.5 + (point.y - 0.5) * scale * source.height / destination.height)
    }

    static func map(_ rect: CGRect, fromAspect: CGFloat, intoAspect: CGFloat,
                    focalRatio: CGFloat = 1) -> CGRect {
        let topLeft = map(CGPoint(x: rect.minX, y: rect.minY), fromAspect: fromAspect,
                          intoAspect: intoAspect, focalRatio: focalRatio)
        let bottomRight = map(CGPoint(x: rect.maxX, y: rect.maxY), fromAspect: fromAspect,
                              intoAspect: intoAspect, focalRatio: focalRatio)
        return CGRect(x: topLeft.x, y: topLeft.y, width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)
    }

    /// The part of a 3:4 frame the viewfinder shows on most phones. The photo is cropped to the same part.
    static let visibleRegion = CGRect(x: 0.1, y: 0, width: 0.8, height: 1)

    static func visibleRegion(frameAspect: CGFloat, viewSize: CGSize) -> CGRect {
        guard frameAspect > 0, viewSize.width > 0, viewSize.height > 0 else { return visibleRegion }
        let shown = viewSize.width / viewSize.height / frameAspect
        let width = min(1, shown), height = min(1, 1 / shown)
        return CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
    }

    /// Maps a reference outline into the live frame, then keeps it inside `visibleRegion`.
    /// A landscape or wide-lens reference with an off-center subject otherwise maps past the
    /// edge of a portrait preview, leaving a guide nobody can line up with.
    static func mapOutline(_ points: [CGPoint], fromAspect: CGFloat, intoAspect: CGFloat,
                           focalRatio: CGFloat = 1, region: CGRect = visibleRegion) -> [CGPoint] {
        let mapped = points.map { map($0, fromAspect: fromAspect, intoAspect: intoAspect, focalRatio: focalRatio) }
        guard let box = boundingBox(of: mapped) else { return mapped }
        let fit = fitting(box, into: region)
        return mapped.map(fit)
    }

    /// The live-frame target box, placed exactly where `mapOutline` draws the guide.
    static func mapTarget(silhouette: [CGPoint], fallback: CGRect?, fromAspect: CGFloat,
                          intoAspect: CGFloat, focalRatio: CGFloat = 1, region: CGRect = visibleRegion) -> CGRect? {
        if let box = boundingBox(of: mapOutline(silhouette, fromAspect: fromAspect,
                                                intoAspect: intoAspect, focalRatio: focalRatio, region: region)) {
            return box
        }
        guard let fallback else { return nil }
        let mapped = map(fallback, fromAspect: fromAspect, intoAspect: intoAspect, focalRatio: focalRatio)
        let fit = fitting(mapped, into: region)
        let topLeft = fit(CGPoint(x: mapped.minX, y: mapped.minY))
        let bottomRight = fit(CGPoint(x: mapped.maxX, y: mapped.maxY))
        return CGRect(x: topLeft.x, y: topLeft.y, width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)
    }

    /// Shrinks a box only if it is larger than the visible region, then slides it inside.
    private static func fitting(_ box: CGRect, into region: CGRect) -> (CGPoint) -> CGPoint {
        guard box.width > 0, box.height > 0 else { return { $0 } }
        let scale = min(1, region.width / box.width, region.height / box.height)
        let halfWidth = box.width * scale / 2
        let halfHeight = box.height * scale / 2
        let centerX = min(max(box.midX, region.minX + halfWidth), region.maxX - halfWidth)
        let centerY = min(max(box.midY, region.minY + halfHeight), region.maxY - halfHeight)
        return { point in
            CGPoint(x: centerX + (point.x - box.midX) * scale,
                    y: centerY + (point.y - box.midY) * scale)
        }
    }

    /// Where a normalized live-frame point appears in a preview that shows the frame with aspect fill.
    static func viewPoint(_ point: CGPoint, frameAspect: CGFloat, viewSize: CGSize) -> CGPoint {
        let scale = max(viewSize.width / frameAspect, viewSize.height)
        let shown = CGSize(width: frameAspect * scale, height: scale)
        return CGPoint(x: (viewSize.width - shown.width) / 2 + point.x * shown.width,
                       y: (viewSize.height - shown.height) / 2 + point.y * shown.height)
    }

    static func framePoint(_ point: CGPoint, frameAspect: CGFloat, viewSize: CGSize) -> CGPoint {
        guard viewSize.width.isFinite, viewSize.height.isFinite, frameAspect.isFinite,
              viewSize.width > 0, viewSize.height > 0, frameAspect > 0 else { return .zero }
        let scale = max(viewSize.width / frameAspect, viewSize.height)
        return CGPoint(x: (point.x - (viewSize.width - frameAspect * scale) / 2) / (frameAspect * scale),
                       y: (point.y - (viewSize.height - scale) / 2) / scale)
    }

    static func frameTranslation(_ translation: CGSize, frameAspect: CGFloat, viewSize: CGSize) -> CGSize {
        guard viewSize.width.isFinite, viewSize.height.isFinite, frameAspect.isFinite,
              viewSize.width > 0, viewSize.height > 0, frameAspect > 0 else { return .zero }
        let scale = max(viewSize.width / frameAspect, viewSize.height)
        return CGSize(width: translation.width / (frameAspect * scale), height: translation.height / scale)
    }

    /// The reference silhouette in preview coordinates, for drawing the pose cutout.
    static func cutout(for spec: ShotSpec, frameAspect: CGFloat = 3.0 / 4.0, viewSize: CGSize) -> [CGPoint] {
        let focalRatio: CGFloat
        switch spec.focalSource {
        case .exif(let millimeters) where millimeters > 0:
            focalRatio = CGFloat(LensModel.phoneMainEquivalentMM / millimeters)
        default:
            focalRatio = 1
        }
        return mapOutline(spec.silhouette, fromAspect: spec.imageAspect, intoAspect: frameAspect,
                          focalRatio: focalRatio, region: visibleRegion(frameAspect: frameAspect, viewSize: viewSize))
            .map { viewPoint($0, frameAspect: frameAspect, viewSize: viewSize) }
    }

    private static func diagonal(_ size: CGSize) -> CGFloat { hypot(size.width, size.height) }
}

/// Everything the coach was told during a shoot, one line of JSON at a time, so it can be replayed on a Mac after the code
/// changes (Tools/ShotCoachEvaluation). It holds joints, outlines and tips, and no photos.
final class ShootRecorder {
    enum Line: Codable {
        case coach(spec: ShotSpec, pose: PoseSkeleton?, aspect: CGFloat)
        case frame(Frame)
        /// One look for a missing detail, such as a cup.
        case look(tip: String?, saw: PhotoDetails?, seconds: Double)
        case shot(Date)
        /// Seconds from the press until the photo was ready, and until the moment it shows.
        case photo(ready: Double, moment: Double?)
        case load(Load)
    }

    /// What the last second cost, and what the big body model saw if it looked. See `LoadMeter`.
    struct Load: Codable {
        let time: Date
        /// Whether it looked.
        var isOn: Bool
        /// How long each look took.
        var seconds: [Double] = []
        /// `ProcessInfo.ThermalState`, from 0 for cool to 3.
        var heat = 0
        var freeMegabytes = 0
        var battery: Float = -1
        var framesSeen = 0, framesDropped = 0
        /// Screen updates that came late, and the longest wait for one.
        var lateUpdates = 0
        var longestUpdate = 0.0
        /// The same frame read by both models.
        var big, small: Body3D?
    }

    struct Frame: Codable {
        let time: Date
        let reading: LiveReading
        let pitch: Double?
        let roll: Double
        let zoom: CGFloat
        let canZoomOut, canZoomIn, canBrighten, canEnlarge: Bool
        let region: CGRect
        let details: PhotoDetails?
        /// What the coach said at the time.
        let tip: String
        /// What was on screen, which can also be a detail.
        var shown: String?
        var looksAtHands, handIsEmpty: Bool?
    }

    private static let kept = 20
    private let folder: URL
    private let queue = DispatchQueue(label: "poser.recorder", qos: .utility)
    private var file: FileHandle?

    init(folder: URL = .documentsDirectory.appending(path: "Recordings")) { self.folder = folder }

    func write(_ line: Line) {
        queue.async { [self] in
            guard let data = try? JSONEncoder().encode(line) else { return }
            file = file ?? open()
            try? file?.write(contentsOf: data + Data("\n".utf8))
        }
    }

    func finish() { queue.sync { } }

    private func open() -> FileHandle? {
        let manager = FileManager.default
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = ((try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "jsonl" }
        for url in old.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).dropFirst(Self.kept - 1) { try? manager.removeItem(at: url) }
        let name = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
                                              locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: .init(identifier: .gregorian)))
        let url = folder.appending(path: "\(name).jsonl")
        manager.createFile(atPath: url.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        return try? FileHandle(forWritingTo: url)
    }

    /// What the coach said then, and what it says now about the same frames.
    static func replay(_ data: Data) throws -> [(time: Date, then: String, now: String)] {
        var coach: LiveCoach?, result: [(time: Date, then: String, now: String)] = []
        for line in data.split(separator: UInt8(ascii: "\n")) {
            switch try JSONDecoder().decode(Line.self, from: line) {
            case .coach(let spec, let pose, let aspect):
                coach = LiveCoach(spec: spec, referencePose: pose, liveAspect: aspect)
                coach?.framesItself = true
            case .frame(let frame):
                guard let coach else { continue }
                // Choosing a zoom puts the picture back.
                if coach.canEnlarge, !frame.canEnlarge { coach.frame = AutoFrame() }
                coach.canEnlarge = frame.canEnlarge
                coach.visibleRegion = frame.region
                coach.details = frame.details
                (coach.looksAtHands, coach.handIsEmpty) = (frame.looksAtHands ?? false, frame.handIsEmpty)
                (coach.zoom, coach.canZoomOut, coach.canZoomIn, coach.canBrighten) = (frame.zoom, frame.canZoomOut, frame.canZoomIn, frame.canBrighten)
                let tip = coach.update(reading: frame.reading, pitchDegrees: frame.pitch, rollDegrees: frame.roll, now: frame.time)
                result.append((frame.time, frame.tip, tip.shootText))
            case .look, .shot, .photo, .load: continue
            }
        }
        return result
    }
}
