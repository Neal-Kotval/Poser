import UIKit
import Vision

struct Break {
    let name: String
    let expected: Set<CoachInstruction.Kind>
    let apply: (UIImage, PhotoAnalysis) -> UIImage?
}

func render(_ image: UIImage, _ draw: (CGRect, CGContext) -> Void) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.preferredRange = .standard
    return UIGraphicsImageRenderer(size: image.size, format: format).image {
        draw(CGRect(origin: .zero, size: image.size), $0.cgContext)
    }
}

/// Same-shape crop, given as fractions of the photo.
func crop(_ image: UIImage, x: CGFloat, y: CGFloat, scale: CGFloat) -> UIImage {
    render(image) { frame, _ in
        image.draw(in: CGRect(x: -x * frame.width / scale, y: -y * frame.height / scale,
                              width: frame.width / scale, height: frame.height / scale))
    }
}

func exposure(_ image: UIImage, stops: CGFloat) -> UIImage? {
    guard let input = CIImage(image: image) else { return nil }
    let output = input.applyingFilter("CIExposureAdjust", parameters: ["inputEV": stops])
    return CIContext().createCGImage(output, from: input.extent).map { UIImage(cgImage: $0) }
}

/// Moves the subject sideways, which also brings them a third closer. Nil when the crop would also cut off a head or feet the photo shows.
func sideways(_ image: UIImage, _ analysis: PhotoAnalysis, x: CGFloat) -> UIImage? {
    let box = FrameMapping.boundingBox(of: analysis.shotSpec.silhouette) ?? analysis.subjectBox
    if let box, box.maxY < 0.99, box.height > 0.7 { return nil }
    let middle = box?.midY ?? 0.5
    return crop(image, x: x, y: min(0.25, max(0, middle - 0.375)), scale: 0.75)
}

/// Pastes the subject again, smaller and at the edge, like someone walking past.
func passerby(_ image: UIImage, _ analysis: PhotoAnalysis) -> UIImage? {
    guard let box = FrameMapping.boundingBox(of: analysis.shotSpec.silhouette) else { return nil }
    let scale = 0.6 * min(1, 0.7 / box.height)
    let width = box.width * scale, height = box.height * scale
    let onLeft = box.minX > 1 - box.maxX
    let x = onLeft ? 0.02 : 0.98 - width
    // Leave some of the subject uncovered: overlapping copies test nothing real.
    guard onLeft ? x + width < box.minX + box.width * 0.15 : x > box.maxX - box.width * 0.15 else { return nil }
    let y = min(0.98 - height, box.maxY - height)
    return render(image) { frame, context in
        image.draw(in: frame)
        func place(_ point: CGPoint) -> CGPoint {
            CGPoint(x: (x + (point.x - box.minX) * scale) * frame.width, y: (y + (point.y - box.minY) * scale) * frame.height)
        }
        context.addLines(between: analysis.shotSpec.silhouette.map(place))
        context.closePath()
        context.clip()
        image.draw(in: CGRect(origin: place(.zero), size: CGSize(width: frame.width * scale, height: frame.height * scale)))
    }
}

let good: Set<CoachInstruction.Kind> = [.hold, .detail, .checkSetup]
let breaks = [
    Break(name: "unchanged", expected: good) { image, _ in render(image) { frame, _ in image.draw(in: frame) } },
    Break(name: "tiny crop", expected: good) { image, _ in crop(image, x: 0.01, y: 0.01, scale: 0.98) },
    Break(name: "slightly darker", expected: good) { image, _ in exposure(image, stops: -0.4) },
    Break(name: "passerby", expected: good, apply: passerby),
    Break(name: "too close", expected: [.stepBack, .tiltDown, .tiltUp]) { image, _ in crop(image, x: 0.175, y: 0.175, scale: 0.65) },
    Break(name: "subject too far left", expected: [.panLeft, .stepBack]) { image, analysis in sideways(image, analysis, x: 0.25) },
    Break(name: "subject too far right", expected: [.panRight, .stepBack]) { image, analysis in sideways(image, analysis, x: 0) },
    Break(name: "bottom cut off", expected: [.tiltDown, .stepBack]) { image, _ in crop(image, x: 0.15, y: 0, scale: 0.7) },
    Break(name: "much darker", expected: [.sceneLight, .faceShadow]) { image, _ in exposure(image, stops: -2.5) },
    Break(name: "much brighter", expected: [.sceneLight]) { image, _ in exposure(image, stops: 2.5) },
]

/// The same steps the camera runs on each frame.
func liveReading(_ image: UIImage, target: CGRect = LiveSubjectSelector.anywhere) -> LiveReading? {
    guard let cgImage = image.cgImage else { return nil }
    let size = CGSize(width: cgImage.width, height: cgImage.height)
    let focal = LensModel.focalLengthPixels(imageSize: size, equivalentMM: LensModel.phoneMainEquivalentMM)
    let intrinsics = LensModel.intrinsicsData(width: cgImage.width, height: cgImage.height, focalPixels: focal)
    let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [.cameraIntrinsics: intrinsics as CFData])
    var reading = LiveFrameAnalyzer.reading(using: handler, image: CIImage(cgImage: cgImage), frameSize: size, focalPixels: focal,
                                            subjectHeightMeters: ShotSpecEstimator.defaultSubjectHeight, target: target)
    LiveFrameAnalyzer.measureLight(in: CIImage(cgImage: cgImage), using: handler, for: &reading)
    return reading
}

/// Upright and about the size of a camera frame.
func load(_ url: URL) -> UIImage? {
    guard let image = UIImage(contentsOfFile: url.path) else { return nil }
    let scale = min(1, 1920 / max(image.size.width, image.size.height))
    let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.preferredRange = .standard
    return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
}

setvbuf(stdout, nil, _IOLBF, 0)
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
if CommandLine.arguments.contains("replay") {
    let files = folder.pathExtension == "jsonl" ? [folder] : try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "jsonl" }.sorted { $0.path < $1.path }
    for file in files {
        let frames = try ShootRecorder.replay(Data(contentsOf: file))
        guard let start = frames.first?.time else { continue }
        print("\(file.lastPathComponent): \(frames.count) frames, the same tip on \(100 * frames.filter { $0.then == $0.now }.count / frames.count)%")
        for (index, frame) in frames.enumerated() where index == 0 || frames[index - 1].then != frame.then || frames[index - 1].now != frame.now {
            print(String(format: "%6.1f s  ", frame.time.timeIntervalSince(start)) + (frame.then == frame.now ? frame.now : "then: \(frame.then) | now: \(frame.now)"))
        }
    }
    exit(0)
}
let limit = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) ?? 40 : 40
let photos = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    .filter { ["jpg", "jpeg"].contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path }
/// The library's own poses. Other folders have none, so the bundled model reads those.
let bodies = (try? JSONDecoder().decode([String: [Double]].self, from: Data(contentsOf: folder.deletingLastPathComponent().appending(path: "bodies.json")))) ?? [:]
let step = max(1, photos.count / limit)
if CommandLine.arguments.contains("pairs") {
    await comparePairs(Array(stride(from: 0, to: photos.count, by: step).prefix(limit)).map { photos[$0] }, bodies: bodies)
    exit(0)
}
struct Outcome {
    let guideMoved: Bool
    var given: [(name: String, instruction: CoachInstruction)] = []
}

func evaluate(_ url: URL) async -> Outcome? {
    guard let image = load(url), let reference = try? await AnalysisService.analyze(image, body: bodies[url.deletingPathExtension().lastPathComponent].flatMap(Body3D.init(values:))) else { return nil }
    let spec = reference.shotSpec.withSubjectBox(reference.subjectBox)
    func coach(_ placement: PoseGuidePlacement) -> LiveCoach {
        LiveCoach(spec: spec, referencePose: reference.poseSkeleton, liveAspect: spec.imageAspect, switchAfter: 1,
                  guidePlacement: placement)
    }
    // The app moves the guide to fit the screen. Put it back, as a user could, so the untouched photo is on target.
    guard let fitted = coach(.identity).targetBox,
          let source = FrameMapping.boundingBox(of: spec.silhouette) ?? spec.subjectBox,
          case let placement = PoseGuidePlacement(scale: source.height / fitted.height, offset: CGSize(
              width: source.midX - fitted.midX, height: source.midY - fitted.midY)),
          let target = coach(placement).targetBox,
          abs(target.midX - source.midX) < 0.03, abs(target.midY - source.midY) < 0.03,
          abs(target.height / source.height - 1) < 0.05 else { return Outcome(guideMoved: true) }
    var outcome = Outcome(guideMoved: false)
    for item in breaks {
        guard let broken = item.apply(image, reference),
              let reading = liveReading(broken, target: target) else { continue }
        outcome.given.append((item.name, coach(placement).update(reading: reading, pitchDegrees: nil, rollDegrees: 0)))
    }
    return outcome
}

var results: [String: (total: Int, hit: Int)] = [:]
var wrong: [String: [String: Int]] = [:]
var ready: [String: Int] = [:]
var moved = 0, tested = 0

func record(_ outcome: Outcome?) {
    guard let outcome else { return }
    if outcome.guideMoved { moved += 1; return }
    tested += 1
    for (name, instruction) in outcome.given {
        guard let item = breaks.first(where: { $0.name == name }) else { continue }
        var row = results[name] ?? (0, 0)
        row.total += 1
        if instruction.kind.isMatch { ready[name, default: 0] += 1 }
        if item.expected.contains(instruction.kind) { row.hit += 1 }
        else { wrong[name, default: [:]][instruction.text, default: 0] += 1 }
        results[name] = row
    }
}

let selected = Array(stride(from: 0, to: photos.count, by: step).prefix(limit)).map { photos[$0] }
await withTaskGroup(of: Outcome?.self) { group in
    for (index, url) in selected.enumerated() {
        if index >= 4 { record(await group.next() ?? nil) }
        group.addTask { await evaluate(url) }
    }
    for await outcome in group { record(outcome) }
}

print("\(tested) photos tested, \(moved) skipped because the guide could not be lined up")
for item in breaks {
    guard let row = results[item.name] else { continue }
    print("\(item.name): \(row.hit)/\(row.total) right" + (item.expected == good ? ", \(ready[item.name] ?? 0) said take the shot" : ""))
    for (tip, count) in (wrong[item.name] ?? [:]).sorted(by: { $0.value > $1.value }).prefix(4) {
        print("    \(count)x \(tip)")
    }
}
