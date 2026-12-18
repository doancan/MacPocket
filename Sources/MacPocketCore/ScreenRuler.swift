import CoreGraphics
import Foundation

/// The on-screen ruler's measuring, on one row or column of a frozen screen image: how far the surface under the
/// pointer reaches on each side, and the size shown and copied.
public enum ScreenRuler {
    /// Largest difference in any channel (0–255) still counted as the same surface, so antialiasing noise and
    /// barely visible gradients don't end a run early.
    public static let tolerance: UInt32 = 8

    public struct Run: Equatable, Sendable {
        /// Pixels of the same surface before and after the pointer's pixel.
        public let before: Int
        public let after: Int
        /// The whole run in pixels, the pointer's pixel included; 0 when the pointer is off the line.
        public let length: Int

        static let empty = Run(before: 0, after: 0, length: 0)
    }

    /// The run of pixels like the one at `index`, in a line of packed 8-bit, 4-channel pixels.
    public static func run(in line: [UInt32], at index: Int) -> Run {
        guard line.indices.contains(index) else { return .empty }
        let origin = line[index]
        var start = index
        while start > 0, matches(line[start - 1], origin) { start -= 1 }
        var end = index
        while end < line.count - 1, matches(line[end + 1], origin) { end += 1 }
        return Run(before: index - start, after: end - index, length: end - start + 1)
    }

    static func matches(_ pixel: UInt32, _ other: UInt32) -> Bool {
        for shift in stride(from: UInt32(0), to: 32, by: 8) {
            let left = (pixel >> shift) & 0xFF, right = (other >> shift) & 0xFF
            if (left > right ? left - right : right - left) > tolerance { return false }
        }
        return true
    }

    /// "120 × 48 pt", plus the pixels when the screen has more than one per point.
    public static func label(widthPixels: Int, heightPixels: Int, scale: CGFloat) -> String {
        let points = copyText(widthPixels: widthPixels, heightPixels: heightPixels, scale: scale) + " pt"
        guard scale != 1 else { return points }
        return points + "  ·  \(widthPixels) × \(heightPixels) px"
    }

    /// "120 × 48", in points.
    public static func copyText(widthPixels: Int, heightPixels: Int, scale: CGFloat) -> String {
        "\(points(widthPixels, scale)) × \(points(heightPixels, scale))"
    }

    private static func points(_ pixels: Int, _ scale: CGFloat) -> String {
        let value = Double(pixels) / Double(max(scale, 1))
        return value.rounded() == value ? String(Int(value)) : String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
