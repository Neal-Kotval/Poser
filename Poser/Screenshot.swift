import CoreGraphics
import Foundation
import ImageIO

/// Finds the photo in a screenshot of another app, so its buttons and captions stay out of the import.
enum Screenshot {
    /// Just the photo. Nil when this isn't a screenshot, or the photo already fills the screen.
    static func photo(in data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              isScreenshot(properties, width: image.width, height: image.height),
              let frame = photoFrame(in: image) else { return nil }
        return image.cropping(to: frame)
    }

    private static func isScreenshot(_ properties: [CFString: Any], width: Int, height: Int) -> Bool {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        if exif?[kCGImagePropertyExifUserComment] as? String == "Screenshot" { return true }
        // Sending a screenshot through another app drops its label, but it keeps the shape of a phone screen.
        let camera = (properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake]
        return camera == nil && (1.95...2.4).contains(Double(height) / Double(max(width, 1)))
    }

    /// Apps put photos on one flat color, so the photo is the biggest block of rows without it.
    /// shortcut: sky that is exactly the app's background color gets cut off, add a crop handle if people run into it.
    static func photoFrame(in image: CGImage) -> CGRect? {
        let scale = max(1, CGFloat(image.width) / 400)
        let width = Int(CGFloat(image.width) / scale), height = Int(CGFloat(image.height) / scale)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            // Blending neighbors would hide where the flat color ends.
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn, width > 20, height > 20 else { return nil }

        func matches(_ x: Int, _ y: Int, _ color: [Int]) -> Bool {
            let start = (y * width + x) * 4
            return (0..<3).allSatisfy { abs(Int(pixels[start + $0]) - color[$0]) <= 3 }
        }
        var blankRows: [[Int]: Int] = [:]
        for y in 0..<height {
            let start = y * width * 4
            let color = (0..<3).map { Int(pixels[start + $0]) }
            if (0..<width).allSatisfy({ matches($0, y, color) }) { blankRows[color, default: 0] += 1 }
        }
        guard let (background, count) = blankRows.max(by: { $0.value < $1.value }), count * 50 >= height else { return nil }

        let flat = (0..<height).map { y in
            Double((0..<width).filter { matches($0, y, background) }.count) / Double(width)
        }
        var blocks: [Range<Int>] = []
        for y in 0..<height where flat[y] < 0.4 {
            if let last = blocks.last {
                let gap = last.upperBound..<y
                let isHairline = gap.count * 200 <= height
                let isInPhoto = gap.count * 25 <= height && flat[gap].allSatisfy { $0 < 0.95 }
                if gap.isEmpty || isHairline || isInPhoto {
                    blocks[blocks.count - 1] = last.lowerBound..<(y + 1)
                    continue
                }
            }
            blocks.append(y..<(y + 1))
        }
        guard let rows = blocks.max(by: { $0.count < $1.count }), rows.count * 5 >= height else { return nil }
        let columns = (0..<width).filter { x in rows.filter { matches(x, $0, background) }.count * 2 < rows.count }
        guard let left = columns.first, let right = columns.last, (right - left) * 2 >= width else { return nil }

        var frame = CGRect(x: left, y: rows.lowerBound, width: right - left + 1, height: rows.count)
        // Rounded corners would leave bits of the app behind.
        for _ in 0..<(width / 25) {
            let corners = [(frame.minX, frame.minY), (frame.maxX - 1, frame.minY), (frame.minX, frame.maxY - 1), (frame.maxX - 1, frame.maxY - 1)]
            guard corners.contains(where: { matches(Int($0.0), Int($0.1), background) }) else { break }
            frame = frame.insetBy(dx: 1, dy: 1)
        }
        guard frame.height < CGFloat(height) * 0.97 || frame.width < CGFloat(width) * 0.97 else { return nil }
        return CGRect(x: frame.minX * scale, y: frame.minY * scale, width: frame.width * scale, height: frame.height * scale)
            .insetBy(dx: 1, dy: 1).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
}
