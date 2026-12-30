import CoreImage
import CoreML
import Vision
import simd

/// Reads the whole body from a photo on the phone, for photos that aren't in the library.
/// Uses SAM 3D Body, the model behind the library's poses, or InstantHMR when that one is missing or won't fit.
/// InstantHMR also follows people in the live camera, at about 15 ms a frame on an iPhone 18 Pro. `CloseLooker` has the big model check on it.
/// Tools/ReferenceLibrary/large_body_model.py and body_model.py convert them.
enum BodyReader {
    /// A person cut out of the photo. `frame` is where, normalized with a top-left origin.
    struct Cutout {
        let image: CIImage
        let frame: CGRect
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let lock = NSLock()
    private static let smallLock = NSLock()
    private static var loadedSmall: MLModel?
    /// Loading can fail while the GPU is busy, so a failure isn't remembered.
    private static var small: MLModel? {
        smallLock.withLock {
            if let loadedSmall { return loadedSmall }
            guard let url = Bundle.main.url(forResource: "BodyPose", withExtension: "mlmodelc") else { return nil }
            // The Neural Engine takes 28 s to prepare it after an install and 6 s after every launch, the GPU 7 s and 0.6 s.
            let settings = MLModelConfiguration()
            settings.computeUnits = .cpuAndGPU
            loadedSmall = try? MLModel(contentsOf: url, configuration: settings)
            return loadedSmall
        }
    }

    /// Loads the small model, so the first live frame doesn't wait for it.
    static func warmUp() {
        Task.detached(priority: .utility) { _ = small }
    }

    /// `photo` is upright. `person` is normalized with a top-left origin.
    static func read(_ photo: CIImage, person: CGRect, cutout: Cutout? = nil) -> Body3D? {
        lock.withLock { closely(photo, person: person, cutout: cutout) ?? quickly(photo, person: person) }
    }

    /// Follows bodies.py, so an imported photo gets the pose it would have in the library.
    private static func closely(_ photo: CIImage, person: CGRect, cutout: Cutout?) -> Body3D? {
        guard let models = Large() else { return nil }
        return closely(photo, person: person, cutout: cutout, with: models)
    }

    /// The two halves of the big model.
    struct Large {
        let features, joints: MLModel

        init?() {
            guard hasRoom, let features = large("BodyFeatures", .cpuAndGPU),
                  // Apple's GPU compiler sometimes crashes on this one.
                  let joints = large("BodyJoints", .cpuOnly) else { return nil }
            (self.features, self.joints) = (features, joints)
        }
    }

    static func closely(_ photo: CIImage, person: CGRect, cutout: Cutout? = nil, with models: Large) -> Body3D? {
        let width = photo.extent.width, height = photo.extent.height
        var box = (cutout?.frame ?? person).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            .applying(CGAffineTransform(scaleX: width, y: height))
        var reading: Reading?
        for _ in 0..<4 {
            guard box.width > 8, box.height > 8 else { break }
            let crop = Crop(photo: photo.extent.size, center: CGPoint(x: box.midX, y: box.midY),
                            side: 1.25 * max(box.height, box.width / 0.75), focal: hypot(width, height))
            guard let next = look(photo, crop, cutout, models.features, models.joints) else { break }
            reading = next
            // The person can be tiny in the box, so look closer until it fits.
            let body = next.box
            let size = max(body.width, body.height)
            if size > 0.45 * max(box.width, box.height) { break }
            box = CGRect(x: body.midX - size, y: body.midY - size, width: size * 2, height: size * 2)
                .intersection(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return reading?.body
    }

    private static func look(_ photo: CIImage, _ crop: Crop, _ cutout: Cutout?, _ features: MLModel, _ joints: MLModel) -> Reading? {
        guard let picture = render(photo, crop, pixels: 512),
              let seen = try? features.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: picture)])),
              let found = seen.featureValue(for: "features") else { return nil }
        let mask = cutout.flatMap { outline($0, photo.extent, crop) }
        let values: [String: Any] = [
            "features": found,
            "mask": MLMultiArray(MLShapedArray<Float>(scalars: mask ?? [Float](repeating: 0, count: 512 * 512), shape: [1, 1, 512, 512])),
            "masked": MLMultiArray(MLShapedArray<Float>(scalars: [mask == nil ? 0 : 1], shape: [1, 1, 1, 1])),
            "view": MLMultiArray(MLShapedArray<Float>(scalars: [Float(crop.offset.x), Float(crop.offset.y), Float(crop.side / crop.focal)], shape: [1, 3]))
        ]
        guard let input = try? MLDictionaryFeatureProvider(dictionary: values), let output = try? joints.prediction(from: input) else { return nil }
        return Reading(output, crop)
    }

    /// The small model's reading once it looks where the body is, not where its outline is. Following someone from
    /// frame to frame looks there too, and a different crop reads a little differently.
    static func quicklySettled(_ photo: CIImage, person: CGRect) -> Body3D? {
        guard let first = quickly(photo, person: person) else { return nil }
        return quickly(photo, person: first.box(aspect: photo.extent.width / photo.extent.height)) ?? first
    }

    /// The lens the small model was trained with.
    static func assumedFocal(_ size: CGSize) -> CGFloat { 1.05 * hypot(size.width, size.height) }

    static func quickly(_ photo: CIImage, person: CGRect) -> Body3D? {
        let width = photo.extent.width, height = photo.extent.height
        let size = max(person.width * width, person.height * height)
        guard size > 8, size.isFinite, let small else { return nil }
        // The crop and the camera it was trained with.
        let crop = Crop(photo: photo.extent.size, center: CGPoint(x: person.midX * width, y: person.midY * height),
                        side: size * 1.2, focal: assumedFocal(photo.extent.size))
        let view = MLShapedArray<Float>(scalars: [Float(atan(crop.offset.x)), Float(atan(crop.offset.y)), Float(size / crop.focal)], shape: [1, 3])
        guard let picture = render(photo, crop, pixels: 288),
              let input = try? MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: picture), "view": MLMultiArray(view)]),
              let output = try? small.prediction(from: input) else { return nil }
        return Reading(output, crop)?.body
    }

    /// Loaded for each photo, which takes under 0.1 s after the first time, so it doesn't stay around once a photo is read. `CloseLooker` keeps its own while the camera is open.
    private static func large(_ name: String, _ units: MLComputeUnits) -> MLModel? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "mlmodelc", subdirectory: "BodyModels") else { return nil }
        let settings = MLModelConfiguration()
        settings.computeUnits = units
        return try? MLModel(contentsOf: url, configuration: settings)
    }

    private static var hasRoom: Bool {
        #if targetEnvironment(simulator)
        false
        #elseif os(iOS) && !targetEnvironment(macCatalyst)
        os_proc_available_memory() > 1_000_000_000
        #else
        true
        #endif
    }

    /// The square of the photo a model looks at, in pixels from the top left.
    private struct Crop {
        let photo: CGSize, center: CGPoint, side: CGFloat, focal: CGFloat

        var corner: CGPoint { CGPoint(x: center.x - side / 2, y: center.y - side / 2) }
        var offset: CGPoint { CGPoint(x: (center.x - photo.width / 2) / focal, y: (center.y - photo.height / 2) / focal) }
    }

    private struct Reading {
        let body: Body3D
        /// Around the joints, in pixels.
        let box: CGRect

        /// Both models give 12 joints and then the ears, which are on either side of the middle of the head.
        init?(_ output: MLFeatureProvider, _ crop: Crop) {
            func numbers(_ name: String) -> [Double]? {
                output.featureValue(for: name)?.multiArrayValue.map { MLShapedArray<Float>(converting: $0).scalars.map(Double.init) }
            }
            guard let flat = numbers("joints2D"), let solid = numbers("joints3D"), let camera = numbers("camera"),
                  flat.count == 28, solid.count == 42, camera.count == 3, (flat + solid + camera).allSatisfy(\.isFinite) else { return nil }
            let spots = (0..<14).map { index in
                CGPoint(x: crop.corner.x + (flat[index * 2] + 1) / 2 * crop.side, y: crop.corner.y + (flat[index * 2 + 1] + 1) / 2 * crop.side)
            }
            let hips = (solid[6 * 3 + 2] + solid[7 * 3 + 2]) / 2
            let joints = spots.enumerated().map { index, spot in
                [spot.x / crop.photo.width, spot.y / crop.photo.height, hips - solid[index * 3 + 2]]
            }
            let head = zip(joints[12], joints[13]).map { ($0 + $1) / 2 }
            guard var body = Body3D(values: joints.prefix(12).flatMap { $0 } + head + [crop.focal / (camera[2] + hips) / crop.photo.height]) else { return nil }
            let ears = (0..<3).map { Float(solid[12 * 3 + $0] - solid[13 * 3 + $0]) }
            body.ears = SIMD3(ears[0], -ears[1], -ears[2])
            self.body = body
            let x = spots.map(\.x), y = spots.map(\.y)
            box = CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
        }
    }

    private static func render(_ photo: CIImage, _ crop: Crop, pixels: Int, over background: CIColor = .black) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, pixels, pixels, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer else { return nil }
        let scale = CGFloat(pixels) / crop.side
        let image = photo
            .transformed(by: CGAffineTransform(translationX: -photo.extent.minX - crop.corner.x,
                                               y: -photo.extent.minY - (crop.photo.height - crop.corner.y - crop.side)))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .composited(over: CIImage(color: background))
        context.render(image, to: buffer, bounds: CGRect(x: 0, y: 0, width: pixels, height: pixels), colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return buffer
    }

    /// The cutout's shape in the crop: 1 on the person and 0 elsewhere.
    private static func outline(_ cutout: Cutout, _ photo: CGRect, _ crop: Crop) -> [Float]? {
        let size = cutout.image.extent.size
        guard size.width > 0, size.height > 0 else { return nil }
        let placed = cutout.image
            .transformed(by: CGAffineTransform(translationX: -cutout.image.extent.minX, y: -cutout.image.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: cutout.frame.width * photo.width / size.width, y: cutout.frame.height * photo.height / size.height))
            .transformed(by: CGAffineTransform(translationX: photo.minX + cutout.frame.minX * photo.width, y: photo.minY + (1 - cutout.frame.maxY) * photo.height))
            .composited(over: CIImage(color: .clear).cropped(to: photo))
        guard let buffer = render(placed, crop, pixels: 512, over: .clear), CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        return (0..<512 * 512).map { Float(bytes[$0 / 512 * stride + $0 % 512 * 4 + 3]) / 255 }
    }
}

/// Where hands are. The body models stop at the wrist, which hardly moves between a hand in the hair and one under the chin.
enum HandReader {
    private static let knuckles: [VNHumanHandPoseObservation.JointName] = [.indexMCP, .middleMCP, .ringMCP, .littleMCP]

    /// The middle of each hand, for each body by the wrist it belongs to.
    static func hands(of bodies: [Body3D], aspect: CGFloat, using handler: VNImageRequestHandler) -> [[PoseJoint: CGPoint]] {
        guard !bodies.isEmpty else { return [] }
        let request = VNDetectHumanHandPoseRequest()
        // Room for the people around them.
        request.maximumHandCount = 6
        VisionRunner.perform(request, on: handler)
        let torsos = bodies.map { length(of: $0, aspect: aspect) }
        var found: [(gap: CGFloat, person: Int, wrist: PoseJoint, index: Int, hand: CGPoint)] = []
        for (index, observation) in (request.results ?? []).enumerated() {
            let points = ((try? observation.recognizedPoints(.all)) ?? [:]).filter { $0.value.confidence > 0.3 }
                .mapValues { CGPoint(x: $0.location.x, y: 1 - $0.location.y) }
            let spots = knuckles.compactMap { points[$0] }
            guard spots.count >= 2 else { continue }
            let hand = CGPoint(x: spots.map(\.x).reduce(0, +) / CGFloat(spots.count), y: spots.map(\.y).reduce(0, +) / CGFloat(spots.count))
            for (person, body) in bodies.enumerated() {
                for wrist in [PoseJoint.leftWrist, .rightWrist] {
                    let place = body.points[wrist]!
                    let gap = [points[.wrist] ?? hand, hand].map { hypot(($0.x - place.x) * aspect, $0.y - place.y) }.min()! / torsos[person]
                    if gap < 0.3 { found.append((gap, person, wrist, index, hand)) }
                }
            }
        }
        var hands = [[PoseJoint: CGPoint]](repeating: [:], count: bodies.count), used: Set<Int> = []
        for match in found.sorted(by: { $0.gap < $1.gap }) where hands[match.person][match.wrist] == nil && !used.contains(match.index) {
            hands[match.person][match.wrist] = match.hand
            used.insert(match.index)
        }
        return hands
    }

    /// A closer look, which finds small and dark hands that the whole picture misses.
    static func shows(_ wrist: PoseJoint, of body: Body3D, aspect: CGFloat, using handler: VNImageRequestHandler) -> Bool {
        let place = body.points[wrist]!, reach = length(of: body, aspect: aspect) * 0.6
        let part = CGRect(x: place.x - reach / aspect, y: 1 - place.y - reach, width: reach * 2 / aspect, height: reach * 2)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard part.width > 0.02, part.height > 0.02 else { return false }
        let request = VNDetectHumanHandPoseRequest()
        request.regionOfInterest = part
        VisionRunner.perform(request, on: handler)
        return request.results?.isEmpty == false
    }

    private static func length(of body: Body3D, aspect: CGFloat) -> CGFloat {
        max(CGFloat(simd_length(BodyShape(body, aspect: aspect).back)) * body.pointsPerMeter, 0.01)
    }
}
