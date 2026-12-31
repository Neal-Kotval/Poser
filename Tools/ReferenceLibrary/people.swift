import CryptoKit
import UIKit

// Finds the library photos with more than one person to copy, the same way the app checks a photo someone adds.
// Each person gets their own cutout and pose, listed in Poser/PinterestLibrary/people.json, so the app can ask who to copy.
// A photo with exactly two is a duo pose: the app shows it under Duo with one cutout of both, and never asks.
// Run it after stickers.swift and bodies.py, because it replaces the cutout of the biggest person. Build the app in Xcode first,
// since <symbols> is the GeneratedAssetSymbols.swift it leaves in DerivedData:
//
//   mkdir /tmp/people && cp -R Poser/BodyModels /tmp/people
//   xcrun coremlcompiler compile Poser/BodyPose.mlpackage /tmp/people
//   export SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
//   swiftc -O -parse-as-library -target arm64-apple-ios26.0-macabi -sdk "$SDKROOT" -Fsystem "$SDKROOT/System/iOSSupport/System/Library/Frameworks" \
//     -I "$SDKROOT/System/iOSSupport/usr/lib/swift" -L "$SDKROOT/System/iOSSupport/usr/lib/swift" \
//     $(ls Poser/*.swift | grep -v -e PoserApp -e Firebase) Tools/ReferenceLibrary/without_firebase.swift <symbols> Tools/ReferenceLibrary/people.swift -o /tmp/people/people
//   /tmp/people/people Poser/PinterestLibrary              lists the photos where it sees more than one person
//   /tmp/people/people Poser/PinterestLibrary <name> ...    writes the ones that really have, since one person can be seen twice

@main
struct People {
    struct Person: Encodable {
        let id: UUID
        let name: String
        let frame: [Double]
        let body: [Double]
    }

    struct Entry: Decodable {
        let id: UUID
        let pinID: String
    }

    static func main() async throws {
        let library = URL(fileURLWithPath: CommandLine.arguments[1])
        let chosen = Set(CommandLine.arguments.dropFirst(2))
        let alone = library.appendingPathComponent("alone")
        try FileManager.default.createDirectory(at: alone, withIntermediateDirectories: true)
        struct Catalog: Decodable { let references: [Entry] }
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: library.appendingPathComponent("catalog.json")))
        // Without the big model the app reads poses with the small one, which gets hidden arms and people who touch wrong.
        guard let models = BodyReader.Large() else { throw Failure("Put BodyModels next to this program") }
        let context = CIContext(options: [.cacheIntermediates: false])
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        var photos: [String: [Person]] = [:]
        let framesFile = library.appendingPathComponent("stickers.json")
        var frames = try JSONDecoder().decode([String: [Double]].self, from: Data(contentsOf: framesFile))
        func inspect(_ entry: Entry, cut: Bool) async throws -> ImportInspection {
            guard let image = UIImage(contentsOfFile: library.appendingPathComponent("images/\(entry.pinID).jpg").path) else { throw Failure(entry.pinID) }
            return try await ImportInspection.inspect(image, includeStickers: cut)
        }
        // Vision stops cutting people out after a few hundred photos, so this only looks for them.
        guard !chosen.isEmpty else {
            for entry in catalog.references where try await inspect(entry, cut: false).people.count > 1 { print(entry.pinID) }
            return
        }
        for entry in catalog.references where chosen.contains(entry.pinID) {
            let found = try await inspect(entry, cut: true)
            guard found.stickers.count > 1 else { throw Failure("Fewer than two people could be cut out of \(entry.pinID)") }
            // Someone too far away to cut out isn't worth asking about.
            let people = found.people.filter { found.stickers[$0.id] != nil }
                .sorted { $0.box.width * $0.box.height > $1.box.width * $1.box.height }
            guard let photo = found.photo.cgImage.map(CIImage.init(cgImage:)) else { continue }
            var kept: [Person] = []
            let isPair = people.count == 2
            if isPair {
                guard let both = await found.together(people.map(\.id))?.sticker, let cutout = both.image.cgImage.map(CIImage.init(cgImage:)) else { throw Failure(entry.pinID) }
                let source = both.source, frame = both.frame
                try context.writeHEIFRepresentation(of: cutout, to: library.appendingPathComponent("stickers/\(entry.pinID).heic"),
                                                    format: .RGBA8, colorSpace: space, options: [quality: 0.9])
                frames[entry.pinID] = [frame.minX / source.width, frame.minY / source.height, frame.width / source.width, frame.height / source.height, frame.height]
            }
            let bodies = try people.map { person in
                guard let body = BodyReader.closely(photo, person: person.box, cutout: found.stickers[person.id]?.cutout, with: models) else { throw Failure(entry.pinID) }
                return body
            }
            let settled = BodyReader.together(bodies, cutouts: people.compactMap { found.stickers[$0.id]?.cutout }, in: photo, with: models)
            for (index, person) in people.enumerated() {
                let name = isPair ? "\(entry.pinID)-\(index + 1)" : index == 0 ? entry.pinID : "\(entry.pinID)-\(index + 1)"
                guard let sticker = found.stickers[person.id], let cutout = sticker.image.cgImage.map(CIImage.init(cgImage:)) else { throw Failure(name) }
                let source = sticker.source, frame = sticker.frame
                if !isPair {
                    try context.writeHEIFRepresentation(of: cutout, to: library.appendingPathComponent("stickers/\(name).heic"),
                                                        format: .RGBA8, colorSpace: space, options: [quality: 0.9])
                }
                // Without the white edge, which would count as part of the person.
                let shape = cutout.transformed(by: CGAffineTransform(translationX: frame.minX, y: source.height - frame.maxY))
                    .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: max(frame.width, frame.height) * 0.016])
                let gray = CIImage(color: CIColor(red: Body3D.blank, green: Body3D.blank, blue: Body3D.blank)).cropped(to: photo.extent)
                let single = photo.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: gray, kCIInputMaskImageKey: shape])
                    .cropped(to: photo.extent)
                try context.writeJPEGRepresentation(of: single, to: alone.appendingPathComponent("\(name).jpg"), colorSpace: space, options: [quality: 0.85])
                kept.append(Person(id: index == 0 && !isPair ? entry.id : id(for: name), name: name,
                                   frame: [frame.minX / source.width, frame.minY / source.height, frame.width / source.width,
                                           frame.height / source.height, frame.height], body: settled[index].libraryValues))
            }
            photos[entry.pinID] = kept
            print("\(entry.pinID): \(kept.count) people")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(photos).write(to: library.appendingPathComponent("people.json"))
        try encoder.encode(frames).write(to: framesFile)
    }

    struct Failure: Error {
        let reason: String
        init(_ reason: String) { self.reason = reason }
    }

    /// Always the same for the same person, so saved poses survive another run.
    static func id(for name: String) -> UUID {
        SHA256.hash(data: Data(name.utf8)).withUnsafeBytes { $0.loadUnaligned(as: UUID.self) }
    }
}
