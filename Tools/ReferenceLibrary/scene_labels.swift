// swift Tools/ReferenceLibrary/scene_labels.swift Poser/PinterestLibrary
// Writes scene-labels.json, which scene matching compares scans against. Rerun when references change.
import Foundation
import Vision

let library = URL(fileURLWithPath: CommandLine.arguments[1])
let previews = library.appendingPathComponent("previews")
var output: [String: [String: Double]] = [:]
for url in try FileManager.default.contentsOfDirectory(at: previews, includingPropertiesForKeys: nil) where url.pathExtension == "jpg" {
    try autoreleasepool {
        let request = VNClassifyImageRequest()
        try VNImageRequestHandler(url: url).perform([request])
        let labels = (request.results ?? []).filter { $0.confidence > 0.01 }
        output[url.deletingPathExtension().lastPathComponent] = Dictionary(uniqueKeysWithValues: labels.map {
            ($0.identifier, (Double($0.confidence) * 1000).rounded() / 1000)
        })
    }
}
let encoder = JSONEncoder()
encoder.outputFormatting = .sortedKeys
try encoder.encode(output).write(to: library.appendingPathComponent("scene-labels.json"))
print("Labeled \(output.count) references")
