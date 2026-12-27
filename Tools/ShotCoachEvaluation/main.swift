import UIKit

struct Break {
    let name: String
    let expected: [String]
    let apply: (UIImage) -> UIImage?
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

let breaks = [
    Break(name: "unchanged", expected: []) { render($0) { [image = $0] frame, _ in image.draw(in: frame) } },
    Break(name: "tiny crop", expected: []) { crop($0, x: 0.01, y: 0.01, scale: 0.98) },
    Break(name: "slightly darker", expected: []) { exposure($0, stops: -0.4) },
    Break(name: "too close", expected: ["Step back", "Leave some space"]) { crop($0, x: 0.175, y: 0.175, scale: 0.65) },
    Break(name: "subject too far left", expected: ["further right"]) { crop($0, x: 0.25, y: 0.125, scale: 0.75) },
    Break(name: "subject too far right", expected: ["further left"]) { crop($0, x: 0, y: 0.125, scale: 0.75) },
    Break(name: "bottom cut off", expected: ["at the bottom", "higher", "Step back"]) { crop($0, x: 0.15, y: 0, scale: 0.7) },
    Break(name: "much darker", expected: ["much darker"]) { exposure($0, stops: -2.5) },
    Break(name: "much brighter", expected: ["much brighter", "too bright"]) { exposure($0, stops: 2.5) },
]

setvbuf(stdout, nil, _IOLBF, 0)
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let limit = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) ?? 40 : 40
let photos = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "jpg" }.sorted { $0.path < $1.path }
let step = max(1, photos.count / limit)
struct Outcome {
    let hasOutline: Bool
    let hasFace: Bool
    var tips: [(name: String, tips: [String])] = []
}

func evaluate(_ url: URL) async -> Outcome? {
    guard let image = UIImage(contentsOfFile: url.path),
          let reference = try? await AnalysisService.analyze(image) else { return nil }
    var outcome = Outcome(hasOutline: reference.shotSpec.silhouette.count >= 3,
                          hasFace: reference.light?.faceSideStops != nil)
    for item in breaks {
        guard let broken = item.apply(image), let shot = try? await AnalysisService.analyze(broken) else { continue }
        outcome.tips.append((item.name, LocalShotCoach.tips(reference: reference, shot: shot) ?? []))
    }
    return outcome
}

var results: [String: (total: Int, hit: Int, silent: Int)] = [:]
var wrong: [String: [String: Int]] = [:]
var outlines = 0, faces = 0, tested = 0

func record(_ outcome: Outcome?) {
    guard let outcome else { return }
    tested += 1
    if outcome.hasOutline { outlines += 1 }
    if outcome.hasFace { faces += 1 }
    for (name, tips) in outcome.tips {
        guard let item = breaks.first(where: { $0.name == name }) else { continue }
        let hit = item.expected.isEmpty ? tips.isEmpty
            : tips.contains { tip in item.expected.contains { tip.contains($0) } }
        var row = results[name] ?? (0, 0, 0)
        row.total += 1
        if hit { row.hit += 1 } else {
            if tips.isEmpty { row.silent += 1 }
            for tip in tips {
                let kind = tip.replacingOccurrences(of: "[0-9.]+", with: "#", options: .regularExpression)
                wrong[name, default: [:]][kind, default: 0] += 1
            }
        }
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

print("\(tested) photos, \(outlines) with an outline, \(faces) with a readable face")
for item in breaks {
    guard let row = results[item.name] else { continue }
    print("\(item.name): \(row.hit)/\(row.total) right, \(row.silent) wrongly silent")
    for (tip, count) in (wrong[item.name] ?? [:]).sorted(by: { $0.value > $1.value }).prefix(4) {
        print("    \(count)x \(tip)")
    }
}
