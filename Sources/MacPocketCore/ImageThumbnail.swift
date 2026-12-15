import CoreGraphics
import Foundation
import ImageIO

/// Decodes a downscaled copy of an image without decoding the full-size bitmap first.
public enum ImageThumbnail {
    /// The longest side, in pixels, to decode for an image shown `displayPoints` wide at `scale`. Never zero.
    public static func maxPixelSize(displayPoints: CGFloat, scale: CGFloat) -> Int {
        max(1, Int((max(0, displayPoints) * max(1, scale)).rounded(.up)))
    }

    /// An image whose longest side is at most `maxPixelSize` (smaller images are not enlarged), upright.
    /// Returns nil when the data is not an image.
    public static func make(from data: Data, maxPixelSize: Int) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard maxPixelSize > 0, let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
}
