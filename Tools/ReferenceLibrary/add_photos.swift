import CoreImage
import CryptoKit
import UIKit
import Vision

// Adds our own photos to Poser/PinterestLibrary with everything the app needs: the photo without its location, preview,
// sticker, 3D body, scene labels and catalog entry. It reads them with the app's own code. Build the app in Xcode first,
// since <symbols> is the GeneratedAssetSymbols.swift it leaves in DerivedData:
//
//   mkdir /tmp/people && cp -R Poser/BodyModels /tmp/people
//   xcrun coremlcompiler compile Poser/BodyPose.mlpackage /tmp/people
//   export SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
//   swiftc -O -parse-as-library -target arm64-apple-ios26.0-macabi -sdk "$SDKROOT" -Fsystem "$SDKROOT/System/iOSSupport/System/Library/Frameworks" \
//     -I "$SDKROOT/System/iOSSupport/usr/lib/swift" -L "$SDKROOT/System/iOSSupport/usr/lib/swift" \
//     $(ls Poser/*.swift | grep -v -e PoserApp -e Firebase) Tools/ReferenceLibrary/without_firebase.swift <symbols> \
//     Tools/ReferenceLibrary/add_photos.swift -o /tmp/people/add_photos
//   /tmp/people/add_photos Poser/PinterestLibrary <list.json>
//
// The list says where each photo goes. "crop" is optional, as x, y, width and height from 0 to 1:
//   [{"name": "own-1991", "file": "/path/IMG_1991.jpeg", "setting": "landscape", "pose": "standing", "crop": [0, 0.2, 1, 0.8]}]
//
// Xcode bundles the private library. Import only photos cleared for app distribution.

@main
struct AddPhotos {
    struct Item: Decodable {
        let name: String
        let file: String
        let setting: String
        let pose: String
        let crop: [Double]?
    }

    static func main() async throws {
        let library = URL(fileURLWithPath: CommandLine.arguments[1])
        let items = try JSONDecoder().decode([Item].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
        // The camera compares people with these poses using the big model, and the small one reads limbs differently.
        guard let models = BodyReader.Large() else { throw Failure("Put BodyModels next to this program") }
        let context = CIContext(options: [.cacheIntermediates: false])
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        var frames = try numbers("stickers", in: library), bodies = try numbers("bodies", in: library)
        var labels = try JSONDecoder().decode([String: [String: Double]].self, from: Data(contentsOf: library.appendingPathComponent("scene-labels.json")))
        let catalogURL = library.appendingPathComponent("catalog.json")
        var catalog = try String(contentsOf: catalogURL, encoding: .utf8), entries = ""

        for item in items {
            guard !catalog.contains("\"\(item.name)\"") else { print("\(item.name): already there"); continue }
            guard var photo = CIImage(contentsOf: URL(fileURLWithPath: item.file), options: [.applyOrientationProperty: true]) else { throw Failure(item.file) }
            if let crop = item.crop {
                let size = photo.extent.size
                photo = photo.cropped(to: CGRect(x: crop[0] * size.width, y: (1 - crop[1] - crop[3]) * size.height,
                                                 width: crop[2] * size.width, height: crop[3] * size.height).integral)
                photo = photo.transformed(by: CGAffineTransform(translationX: -photo.extent.minX, y: -photo.extent.minY))
            }
            guard let pixels = context.createCGImage(photo, from: photo.extent, format: .RGBA8, colorSpace: space) else { throw Failure(item.name) }
            // Drawn again, which leaves out where and when it was taken.
            let image = UIImage(cgImage: pixels)
            guard let full = image.resizedJPEGData(maxDimension: 1400, quality: 0.85), let shown = UIImage(data: full),
                  let preview = shown.resizedJPEGData(maxDimension: 320, quality: 0.8) else { throw Failure(item.name) }

            let found = try await ImportInspection.inspect(shown, includeStickers: true)
            guard let person = found.people.filter({ found.stickers[$0.id] != nil }).max(by: { $0.box.width * $0.box.height < $1.box.width * $1.box.height }),
                  let sticker = found.stickers[person.id], let cutout = sticker.image.cgImage.map(CIImage.init(cgImage:)),
                  let upright = found.photo.cgImage.map(CIImage.init(cgImage:)) else { print("\(item.name): nobody could be cut out, skipped"); continue }
            let source = sticker.source, frame = sticker.frame
            guard let body = BodyReader.closely(upright, person: person.box, cutout: .init(image: cutout, frame: frame.applying(
                CGAffineTransform(scaleX: 1 / source.width, y: 1 / source.height))), with: models) else { print("\(item.name): no body, skipped"); continue }

            try full.write(to: library.appendingPathComponent("images/\(item.name).jpg"))
            try preview.write(to: library.appendingPathComponent("previews/\(item.name).jpg"))
            try context.writeHEIFRepresentation(of: cutout, to: library.appendingPathComponent("stickers/\(item.name).heic"),
                                                format: .RGBA8, colorSpace: space, options: [quality: 0.9])
            frames[item.name] = [frame.minX / source.width, frame.minY / source.height, frame.width / source.width, frame.height / source.height, frame.height]
            bodies[item.name] = body.libraryValues
            let request = VNClassifyImageRequest()
            try VNImageRequestHandler(data: preview).perform([request])
            labels[item.name] = Dictionary(uniqueKeysWithValues: (request.results ?? []).filter { $0.confidence > 0.01 }.map {
                ($0.identifier, (Double($0.confidence) * 1000).rounded() / 1000)
            })
            // Always the same for the same name, so saved poses survive another run.
            let id = SHA256.hash(data: Data(item.name.utf8)).withUnsafeBytes { $0.loadUnaligned(as: UUID.self) }
            entries += """

                {
                  "id": "\(id.uuidString.lowercased())",
                  "pinID": "\(item.name)",
                  "title": "\(item.setting == "cafe" ? "Café" : item.setting.capitalized) \\u00b7 \(item.pose.capitalized)",
                  "setting": "\(item.setting)",
                  "pose": "\(item.pose)"
                },
            """
            print("\(item.name): added, \(found.people.count) people seen, sticker \(Int(frame.height)) px tall")
        }
        let start = "\"references\": ["
        guard let list = catalog.range(of: start) else { throw Failure("catalog.json") }
        catalog.insert(contentsOf: entries, at: list.upperBound)
        try catalog.write(to: catalogURL, atomically: true, encoding: .utf8)
        try save(frames, "stickers", in: library)
        try save(bodies, "bodies", in: library)
        try save(labels, "scene-labels", in: library)
    }

    static func numbers(_ name: String, in library: URL) throws -> [String: [Double]] {
        try JSONDecoder().decode([String: [Double]].self, from: Data(contentsOf: library.appendingPathComponent("\(name).json")))
    }

    static func save(_ value: some Encodable, _ name: String, in library: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try encoder.encode(value).write(to: library.appendingPathComponent("\(name).json"))
    }

    struct Failure: Error {
        let reason: String
        init(_ reason: String) { self.reason = reason }
    }
}
