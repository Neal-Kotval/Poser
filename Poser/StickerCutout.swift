import CoreImage
import Vision

/// The cutout used for every sticker. Tools/ReferenceLibrary/stickers.swift compiles this file too,
/// so bundled stickers and stickers made on the phone match.
struct StickerCutout {
    let image: CGImage
    let frame: CGRect
    let photo: CIImage

    static func make(from input: CIImage, limit: CGFloat, context: CIContext, preferForeground: Bool = false) async -> StickerCutout? {
        let extent = input.extent
        guard !extent.isInfinite, extent.width > 0, extent.height > 0 else { return nil }
        let scale = min(1, limit / max(extent.width, extent.height))
        let photo = input
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let size = photo.extent.size
        guard let mask = await SubjectMask.mask(for: photo, context: context, preferForeground: preferForeground),
              let subject = subjectBounds(mask, size: size, context: context) else { return nil }
        return cut(subject, from: photo, mask: mask, context: context)
    }

    /// `subject` is where the mask is filled, in the photo's own coordinates.
    static func cut(_ subject: CGRect, from photo: CIImage, mask: CIImage, context: CIContext) -> StickerCutout? {
        let radius = max(2, max(subject.width, subject.height) * edgeShare)
        let crop = subject.insetBy(dx: -radius - edgeRoom, dy: -radius - edgeRoom).integral
        let expanded = mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: radius])
        let border = CIImage(color: .white).cropped(to: crop).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: crop), kCIInputMaskImageKey: expanded
        ])
        let result = photo.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: border, kCIInputMaskImageKey: mask
        ])
        guard let cgImage = context.createCGImage(result, from: crop) else { return nil }
        let frame = CGRect(x: crop.minX, y: photo.extent.height - crop.maxY, width: crop.width, height: crop.height)
        return StickerCutout(image: cgImage, frame: frame, photo: photo)
    }

    private static let edgeShare: CGFloat = 0.016
    private static let edgeRoom: CGFloat = 3

    /// The same sticker with its white edge `edge` points wide when it is drawn `width` points wide, because the saved edge grows with the person.
    /// `room` is how far a wider edge reaches past the sticker on every side, in points. Nil for a plain photo.
    static func edged(_ image: CGImage, width: CGFloat, edge: CGFloat, density: CGFloat, context: CIContext) -> (image: CGImage, room: CGFloat)? {
        guard width > 0, ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) else { return nil }
        let size = CGSize(width: image.width, height: image.height), longest = max(size.width, size.height)
        let scale = min(width * density / size.width, 1.5, 1600 / longest)
        let points = size.width * scale / width
        let saved = max(2, (longest - edgeRoom * 2) / (1 + edgeShare * 2) * edgeShare) * scale
        let change = edge * points - saved
        let room = change > 0 ? change.rounded(.up) + 1 : 0
        let art = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
        let area = CGRect(x: 0, y: 0, width: (size.width * scale).rounded(), height: (size.height * scale).rounded()).insetBy(dx: -room, dy: -room)
        let clear = CIImage(color: .clear).cropped(to: area.insetBy(dx: -abs(change) - 2, dy: -abs(change) - 2))
        let solid = art.composited(over: clear)
        let shape = abs(change) < 0.5 ? solid : solid.applyingFilter(change > 0 ? "CIMorphologyMaximum" : "CIMorphologyMinimum",
                                                                    parameters: [kCIInputRadiusKey: abs(change)])
        let result = art.composited(over: CIImage(color: .white).cropped(to: area)).applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: shape
        ])
        return context.createCGImage(result, from: area).map { ($0, room / points) }
    }

    private static func subjectBounds(_ mask: CIImage, size: CGSize, context: CIContext) -> CGRect? {
        let shrink = min(1, 256 / max(size.width, size.height))
        let small = mask.transformed(by: CGAffineTransform(scaleX: shrink, y: shrink))
        let width = Int(size.width * shrink), height = Int(size.height * shrink)
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height)
        context.render(small, toBitmap: &pixels, rowBytes: width,
                       bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .R8, colorSpace: nil)
        var left = width, right = 0, top = height, bottom = 0, count = 0
        for y in 0..<height {
            for x in 0..<width where pixels[y * width + x] >= 64 {
                left = min(x, left)
                right = max(x, right)
                top = min(y, top)
                bottom = y
                count += 1
            }
        }
        let coverage = Double(count) / Double(width * height)
        guard (0.02...0.9).contains(coverage), bottom - top > height / 5 else { return nil }
        let cells = CGRect(x: left - 1, y: height - bottom - 2, width: right - left + 3, height: bottom - top + 3)
        return cells.applying(CGAffineTransform(scaleX: 1 / shrink, y: 1 / shrink))
            .intersection(CGRect(origin: .zero, size: size))
    }
}

enum SubjectMask {
    private typealias Body = [VNHumanBodyPoseObservation.JointName: VNRecognizedPoint]

    /// The lift finds the subject with crisp edges and whatever they hold, but can drop limbs that are small, backlit or in shadow.
    /// The segmenter is told where the body is, so it finds those. Together they make the whole person.
    static func mask(for photo: CIImage, context: CIContext, preferForeground: Bool = false) async -> CIImage? {
        let handler = VNImageRequestHandler(ciImage: photo)
        let body = mainBody(handler)
        let joints = body.values.map(\.location)
        let lifted: CIImage?
        if let found = subjects(handler) {
            let chosen = people(in: found, handler: handler)
            // A passerby near the lens can hide the person whose pose is copied.
            if !joints.isEmpty, hits(chosen, in: found, joints) == 0 {
                if preferForeground, let close = closeUp(of: joints, in: photo) { return close }
                return await bodyMask(body, in: photo, context: context) ?? closeUp(of: joints, in: photo)
            }
            lifted = scaled(found, chosen, handler, to: photo.extent)
        } else {
            lifted = nil
        }
        let person = await bodyMask(body, in: photo, context: context)
        guard let lifted else { return person }
        guard let person else { return lifted }
        let repair: CIImage
        if preferForeground {
            // Restore missing limbs only where an independent person mask agrees.
            let request = VNGeneratePersonSegmentationRequest()
            request.qualityLevel = .accurate
            guard VisionRunner.perform(request, on: handler) == nil,
                  let buffer = request.results?.first?.pixelBuffer else { return lifted }
            let silhouette = fitted(buffer, to: photo.extent)
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 4])
                .applyingFilter("CIColorClamp")
            repair = person.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: silhouette])
        } else {
            repair = person
        }
        return lifted.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: repair])
    }

    private static func bodyMask(_ body: Body, in photo: CIImage, context: CIContext) async -> CIImage? {
        guard #available(iOS 27.0, macOS 27.0, *) else { return nil }
        return await segment(at: body, in: photo, context: context)
    }

    /// Cuts out whatever the joints sit on. Nil until the system has downloaded the model.
    @available(iOS 27.0, macOS 27.0, *)
    private static func segment(at body: Body, in photo: CIImage, context: CIContext) async -> CIImage? {
        let points = seeds(body)
        guard let first = points.first, let pixels = context.createCGImage(photo, from: photo.extent) else { return nil }
        let request = GenerateIterativeSegmentationRequest(seedPoint: first)
        request.qualityLevel = .accurate
        let handler = ImageRequestHandler(pixels)
        do {
            // The first run has to have a single point. More can only be added after it.
            var result = try await handler.perform(request)
            if points.count > 1 {
                for point in points.dropFirst() { try request.addIncludedPoint(point) }
                result = try await handler.perform(request)
            }
            guard let result else { return nil }
            // Hardened, so half-sure areas don't show up as haze.
            let mask = result.pixelBuffer.withUnsafeBuffer { fitted($0, to: photo.extent) }
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 4])
                .applyingFilter("CIColorClamp")
            // Specks vanish when the mask shrinks, so growing it back leaves only real body parts.
            let radius = max(photo.extent.width, photo.extent.height) * 0.004
            let solid = mask.applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: radius])
                .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: radius * 2])
            return mask.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: solid])
                .cropped(to: photo.extent)
        } catch {
            _ = download
            return nil
        }
    }

    /// Points that are surely on the person, 13 at most because the request takes no more.
    @available(iOS 27.0, macOS 27.0, *)
    private static func seeds(_ body: Body) -> [NormalizedPoint] {
        let limbs: [VNHumanBodyPoseObservation.JointName] = [
            .leftShoulder, .rightShoulder, .leftHip, .rightHip, .leftElbow, .rightElbow,
            .leftWrist, .rightWrist, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle
        ]
        let found = limbs.compactMap { body[$0] }
        // Vision can put a hidden hand on a fire hydrant. It is much less sure of that joint than of the rest of the body.
        let typical = found.map(\.confidence).sorted().dropFirst(found.count / 2).first ?? 0
        var points = found.filter { $0.confidence >= typical * 0.75 }.map { NormalizedPoint(x: $0.x, y: $0.y) }
        // The nose alone is on the edge of a face seen from the side, so aim for the middle of the head.
        let face = [.nose, .leftEye, .rightEye, .leftEar, .rightEar].compactMap { body[$0] }
        if !face.isEmpty {
            let count = Double(face.count)
            points.append(NormalizedPoint(x: face.map(\.x).reduce(0, +) / count, y: face.map(\.y).reduce(0, +) / count))
        }
        return points
    }

    /// Starts once per launch, the first time the model turns out to be missing.
    @available(iOS 27.0, macOS 27.0, *)
    static let download = Task(priority: .utility) {
        try await GenerateIterativeSegmentationRequest(seedPoint: NormalizedPoint(x: 0.5, y: 0.5)).downloadAssets()
    }

    private static func closeUp(of joints: [CGPoint], in photo: CIImage) -> CIImage? {
        let frame = photo.extent
        let points = joints.map { CGPoint(x: frame.minX + $0.x * frame.width, y: frame.minY + $0.y * frame.height) }
        let x = points.map(\.x), y = points.map(\.y)
        let body = CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
        let margin = max(body.width, body.height) * 0.3
        let area = body.insetBy(dx: -margin, dy: -margin).intersection(frame).integral
        let crop = photo.cropped(to: area).transformed(by: CGAffineTransform(translationX: -area.minX, y: -area.minY))
        let handler = VNImageRequestHandler(ciImage: crop)
        let inside = points.map { CGPoint(x: ($0.x - area.minX) / area.width, y: ($0.y - area.minY) / area.height) }
        guard let found = subjects(handler),
              let best = found.allInstances.max(by: { hits([$0], in: found, inside) < hits([$1], in: found, inside) }),
              hits([best], in: found, inside) * 2 >= inside.count,
              let mask = scaled(found, [best], handler, to: crop.extent) else { return nil }
        return mask.transformed(by: CGAffineTransform(translationX: area.minX, y: area.minY))
            .composited(over: CIImage(color: .black).cropped(to: frame))
    }

    private static func subjects(_ handler: VNImageRequestHandler) -> VNInstanceMaskObservation? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        guard VisionRunner.perform(request, on: handler) == nil else { return nil }
        return request.results?.first
    }

    private static func scaled(_ found: VNInstanceMaskObservation, _ chosen: IndexSet, _ handler: VNImageRequestHandler,
                               to extent: CGRect) -> CIImage? {
        guard let buffer = try? found.generateScaledMaskForImage(forInstances: chosen, from: handler) else { return nil }
        return fitted(buffer, to: extent)
    }

    private static func fitted(_ buffer: CVPixelBuffer, to extent: CGRect) -> CIImage {
        let raw = CIImage(cvPixelBuffer: buffer)
        return raw.transformed(by: CGAffineTransform(scaleX: extent.width / raw.extent.width,
                                                     y: extent.height / raw.extent.height))
            .cropped(to: extent)
    }

    /// Joints of the largest person, the same one the pose comes from. Empty when Vision reads no body.
    private static func mainBody(_ handler: VNImageRequestHandler) -> Body {
        let request = VNDetectHumanBodyPoseRequest()
        VisionRunner.perform(request, on: handler)
        let people = (request.results ?? []).compactMap { person in
            (try? person.recognizedPoints(.all))?.filter { $0.value.confidence > 0.3 }
        }.filter { $0.count >= 5 }
        func area(_ body: Body) -> CGFloat {
            let x = body.values.map(\.x), y = body.values.map(\.y)
            return (x.max()! - x.min()!) * (y.max()! - y.min()!)
        }
        guard let main = people.max(by: { area($0) < area($1) }) else { return [:] }
        // Someone this small is in the background, and the big cutout is the subject after all.
        return main.values.map(\.y).max()! - main.values.map(\.y).min()! < 0.2 ? [:] : main
    }

    /// How many of the points land on the chosen instances.
    private static func hits(_ chosen: IndexSet, in found: VNInstanceMaskObservation, _ points: [CGPoint]) -> Int {
        let labels = found.instanceMask
        guard CVPixelBufferLockBaseAddress(labels, .readOnly) == kCVReturnSuccess else { return 0 }
        defer { CVPixelBufferUnlockBaseAddress(labels, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(labels)?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        let width = CVPixelBufferGetWidth(labels), height = CVPixelBufferGetHeight(labels)
        let stride = CVPixelBufferGetBytesPerRow(labels)
        return points.filter { point in
            let x = min(width - 1, max(0, Int(point.x * CGFloat(width))))
            let y = min(height - 1, max(0, Int((1 - point.y) * CGFloat(height))))
            return chosen.contains(Int(bytes[y * stride + x]))
        }.count
    }

    private static func people(in found: VNInstanceMaskObservation, handler: VNImageRequestHandler) -> IndexSet {
        guard found.allInstances.count > 1 else { return found.allInstances }
        let request = VNDetectHumanRectanglesRequest()
        request.upperBodyOnly = false
        VisionRunner.perform(request, on: handler)
        let labels = found.instanceMask
        guard CVPixelBufferLockBaseAddress(labels, .readOnly) == kCVReturnSuccess else { return found.allInstances }
        defer { CVPixelBufferUnlockBaseAddress(labels, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(labels)?.assumingMemoryBound(to: UInt8.self) else {
            return found.allInstances
        }
        let width = CVPixelBufferGetWidth(labels), height = CVPixelBufferGetHeight(labels)
        let stride = CVPixelBufferGetBytesPerRow(labels)
        let boxes = (request.results ?? []).map(\.boundingBox)
        let areas = boxes.isEmpty ? [CGRect(x: 0, y: 0, width: 1, height: 1)] : boxes
        var chosen = IndexSet()
        for area in areas {
            var counts: [Int: Int] = [:]
            let rows = max(0, Int((1 - area.maxY) * CGFloat(height)))..<min(height, Int((1 - area.minY) * CGFloat(height)))
            let columns = max(0, Int(area.minX * CGFloat(width)))..<min(width, Int(area.maxX * CGFloat(width)))
            for y in rows {
                for x in columns {
                    let label = Int(bytes[y * stride + x])
                    if label > 0 { counts[label, default: 0] += 1 }
                }
            }
            if let label = counts.max(by: { $0.value < $1.value })?.key { chosen.insert(label) }
        }
        return chosen.isEmpty ? found.allInstances : chosen
    }
}

enum VisionRunner {
    /// Performs `request`, retrying on the CPU if the default compute device fails to load the model.
    /// Returns the error description when both attempts fail.
    @discardableResult
    static func perform(_ request: VNRequest, on handler: VNImageRequestHandler) -> String? {
        do {
            try handler.perform([request])
            return nil
        } catch {
            let firstError = error.localizedDescription
            guard let stages = try? request.supportedComputeStageDevices else { return firstError }
            var movedToCPU = false
            for (stage, devices) in stages {
                if let cpu = devices.first(where: { if case .cpu = $0 { true } else { false } }) {
                    request.setComputeDevice(cpu, for: stage)
                    movedToCPU = true
                }
            }
            guard movedToCPU else { return firstError }
            do {
                try handler.perform([request])
                return nil
            } catch {
                return "\(firstError); on CPU: \(error.localizedDescription)"
            }
        }
    }
}
