import CoreImage
import Foundation

// Cuts out the person in every bundled reference photo and writes
// Poser/PinterestLibrary/stickers plus stickers.json. Run it again whenever the photos change:
//
//   swiftc -O -parse-as-library Poser/StickerCutout.swift Tools/ReferenceLibrary/stickers.swift -o /tmp/stickers
//   /tmp/stickers Poser/PinterestLibrary

@main
struct Stickers {
    static func main() async throws {
        try await SubjectMask.download.value
        let library = URL(fileURLWithPath: CommandLine.arguments[1])
        let output = library.appendingPathComponent("stickers")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let photos = try FileManager.default.contentsOfDirectory(at: library.appendingPathComponent("images"),
                                                                 includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jpg" }
        let context = CIContext(options: [.cacheIntermediates: false])
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        var frames: [String: [Double]] = [:]
        for photo in photos {
            let name = photo.deletingPathExtension().lastPathComponent
            guard let input = CIImage(contentsOf: photo, options: [.applyOrientationProperty: true]),
                  let cutout = await StickerCutout.make(from: input, limit: 1200, context: context) else {
                print("no person: \(name)")
                continue
            }
            let size = cutout.photo.extent.size
            frames[name] = [cutout.frame.minX / size.width, cutout.frame.minY / size.height,
                            cutout.frame.width / size.width, cutout.frame.height / size.height,
                            cutout.frame.height]
            let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
            try context.writeHEIFRepresentation(of: CIImage(cgImage: cutout.image),
                                                to: output.appendingPathComponent("\(name).heic"),
                                                format: .RGBA8, colorSpace: space, options: [quality: 0.9])
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(frames).write(to: library.appendingPathComponent("stickers.json"))
        print("\(frames.count) stickers from \(photos.count) photos")
    }
}
