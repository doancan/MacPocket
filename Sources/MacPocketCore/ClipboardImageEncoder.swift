import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A copied image ready for the clipboard history: PNG bytes named by their content hash.
public struct ClipboardEncodedImage: Sendable, Equatable {
    public let png: Data
    public let pixelWidth: Int
    public let pixelHeight: Int

    /// The history's file name for this image; equal images get equal names, so a repeated copy is found again.
    public var fileName: String { ClipboardImageEncoder.fileName(forPNG: png) }

    public var reference: ClipboardImageReference {
        ClipboardImageReference(fileName: fileName, pixelWidth: pixelWidth, pixelHeight: pixelHeight, byteCount: png.count)
    }
}

/// Turns image bytes read from the pasteboard into PNG. Pure and thread-safe: the clipboard runs it off the main
/// thread, because decoding and encoding a large screenshot takes hundreds of milliseconds.
public enum ClipboardImageEncoder {
    /// PNG input is kept byte for byte (no decode, no re-encode); other formats ImageIO reads are converted.
    /// nil when the bytes are not an image ImageIO can read.
    public static func encode(_ data: Data) -> ClipboardEncodedImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        if (CGImageSourceGetType(source) as String?) == UTType.png.identifier, let size = pixelSize(source) {
            return ClipboardEncodedImage(png: data, pixelWidth: size.width, pixelHeight: size.height)
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil), let png = pngData(image) else { return nil }
        return ClipboardEncodedImage(png: png, pixelWidth: image.width, pixelHeight: image.height)
    }

    public static func fileName(forPNG png: Data) -> String {
        SHA256.hash(data: png).prefix(16).map { String(format: "%02x", $0) }.joined() + ".png"
    }

    private static func pixelSize(_ source: CGImageSource) -> (width: Int, height: Int)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        return (width, height)
    }

    private static func pngData(_ image: CGImage) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
