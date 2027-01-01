import CoreML
import UIKit

/// Looks for nudity, hate and violence in a photo on the phone, before it is sent anywhere. Nude paintings and statues are fine.
/// It stops the clear cases. A person still checks every photo that gets through, see `Tools/Review`.
/// `Tools/ContentFilter/content_filter.py` makes the model and has the descriptions it compares a photo to.
enum ContentFilter {
    enum Kind: String { case nudity, hate, violence }

    /// What the model says, each from 0 to 1.
    struct Scores {
        /// One model's guess that it is nude or sexual. The rest come from the other model and add up to less than 1.
        var explicit = 0.0
        var nude = 0.0, art = 0.0, hate = 0.0, violence = 0.0

        /// Measured in docs/content-filter.md. Lower numbers block more photos that are fine.
        var blocked: Kind? {
            // Each nudity model alone is wrong about some clothed people, so both have to agree.
            if explicit >= 0.9, nude >= 0.2, nude > art { return .nudity }
            if hate >= 0.7 { return .hate }
            if violence >= 0.85 { return .violence }
            return nil
        }
    }

    private static let side = 384

    /// Not kept, because it is 90 MB and sharing is rare.
    static func load() throws -> MLModel {
        guard let url = Bundle.main.url(forResource: "ContentModel", withExtension: "mlmodelc") else { throw SharingError.unknown }
        let settings = MLModelConfiguration()
        settings.computeUnits = .cpuAndGPU
        return try MLModel(contentsOf: url, configuration: settings)
    }

    /// Loading takes seconds, so keep it off the main thread. Throws when the photo couldn't be checked.
    static func scores(for photo: UIImage, with model: MLModel? = nil) throws -> Scores {
        let model = try model ?? load()
        let input = try MLDictionaryFeatureProvider(dictionary: ["photo": MLFeatureValue(pixelBuffer: square(photo))])
        let output = try model.prediction(from: input)
        func value(_ name: String) throws -> Double {
            guard let value = output.featureValue(for: name)?.multiArrayValue?[0].doubleValue, value.isFinite else { throw SharingError.unknown }
            return value
        }
        return try Scores(explicit: value("explicit"), nude: value("nude"), art: value("art"), hate: value("hate"), violence: value("violence"))
    }

    /// The whole photo squeezed into a square, because cropping could cut off what matters.
    private static func square(_ photo: UIImage) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, [kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &buffer)
        guard let buffer else { throw SharingError.noPhoto }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { throw SharingError.noPhoto }
        context.interpolationQuality = .high
        context.translateBy(x: 0, y: CGFloat(side))
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        photo.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        UIGraphicsPopContext()
        return buffer
    }
}
