import CoreImage
import Vision

/// The cutout used for every sticker. Tools/ReferenceLibrary/stickers.swift compiles this file too,
/// so bundled stickers and stickers made on the phone match.
struct StickerCutout {
    let image: CGImage
    let frame: CGRect
    let photo: CIImage

    static func make(from input: CIImage, limit: CGFloat, context: CIContext) -> StickerCutout? {
        let extent = input.extent
        guard !extent.isInfinite, extent.width > 0, extent.height > 0 else { return nil }
        let scale = min(1, limit / max(extent.width, extent.height))
        let photo = input
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let size = photo.extent.size
        guard let mask = SubjectMask.mask(for: photo),
              let subject = subjectBounds(mask, size: size, context: context) else { return nil }

        let radius = max(2, max(subject.width, subject.height) * 0.016)
        let crop = subject.insetBy(dx: -radius - 3, dy: -radius - 3).integral
        let expanded = mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: radius])
        let border = CIImage(color: .white).cropped(to: crop).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: crop), kCIInputMaskImageKey: expanded
        ])
        let result = photo.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: border, kCIInputMaskImageKey: mask
        ])
        guard let cgImage = context.createCGImage(result, from: crop) else { return nil }
        let frame = CGRect(x: crop.minX, y: size.height - crop.maxY, width: crop.width, height: crop.height)
        return StickerCutout(image: cgImage, frame: frame, photo: photo)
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
    static func mask(for photo: CIImage) -> CIImage? {
        let handler = VNImageRequestHandler(ciImage: photo)
        let request = VNGenerateForegroundInstanceMaskRequest()
        guard VisionRunner.perform(request, on: handler) == nil, let found = request.results?.first,
              let buffer = try? found.generateScaledMaskForImage(forInstances: people(in: found, handler: handler),
                                                                 from: handler) else { return nil }
        let raw = CIImage(cvPixelBuffer: buffer)
        return raw.transformed(by: CGAffineTransform(scaleX: photo.extent.width / raw.extent.width,
                                                     y: photo.extent.height / raw.extent.height))
            .cropped(to: photo.extent)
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
