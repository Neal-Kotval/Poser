import UIKit

// The app's versions belong to its screens. Library photos come with their body, so none of these are needed here.
struct Sticker {
    let image: UIImage
    let frame: CGRect
    let source: CGSize
}
enum ImportedStickers {
    static func file(for image: UIImage) -> URL? { nil }
    static func sticker(for image: UIImage) -> Sticker? { nil }
}
enum StickerRenderer {
    static func sticker(from image: UIImage) async -> Sticker? { nil }
}
struct ReferenceAsset {
    let assetName: String
    var sharedPhoto: String? { nil }
}
enum BundledPeople {
    struct Person { let body: [Double] }
    static let named: [String: Person] = [:]
}
extension UIImage {
    var uprightCIImage: CIImage? { CIImage(image: self)?.oriented(CGImagePropertyOrientation(imageOrientation)) }
}
