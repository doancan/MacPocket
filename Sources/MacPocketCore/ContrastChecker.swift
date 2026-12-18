import Foundation

/// A color in sRGB, components 0…1. Opacity has no place in a contrast ratio, so there is none.
public struct SRGBColor: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) {
        func clamp(_ value: Double) -> Double { min(1, max(0, value)) }
        self.red = clamp(red)
        self.green = clamp(green)
        self.blue = clamp(blue)
    }

    /// `#RGB` or `#RRGGBB`, the `#` optional, surrounding spaces ignored.
    public init?(hex: String) {
        var digits = hex.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        self.init(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    /// `#RRGGBB`, upper case.
    public var hex: String {
        String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }

    /// WCAG 2.2 relative luminance.
    public var relativeLuminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}

/// WCAG 2.2 contrast between two colors and the success criteria it meets.
public enum ContrastChecker {
    public enum Criterion: CaseIterable, Sendable {
        /// 1.4.3, body text.
        case normalAA
        /// 1.4.3, text of at least 18 pt, or 14 pt bold.
        case largeAA
        /// 1.4.6, body text.
        case normalAAA
        /// 1.4.6, large text.
        case largeAAA
        /// 1.4.11, icons, control borders and parts of graphics.
        case nonText

        public var minimumRatio: Double {
            switch self {
            case .normalAA, .largeAAA: 4.5
            case .largeAA, .nonText: 3
            case .normalAAA: 7
            }
        }
    }

    public struct Result: Equatable, Sendable {
        public let ratio: Double

        public init(foreground: SRGBColor, background: SRGBColor) {
            ratio = ContrastChecker.ratio(foreground, background)
        }

        /// The ratio is compared as computed: WCAG does not round, so 4.499:1 fails a 4.5:1 criterion.
        public func passes(_ criterion: Criterion) -> Bool { ratio >= criterion.minimumRatio }
    }

    public static func ratio(_ first: SRGBColor, _ second: SRGBColor) -> Double {
        let lighter = max(first.relativeLuminance, second.relativeLuminance)
        let darker = min(first.relativeLuminance, second.relativeLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// The ratio cut (not rounded) to two decimals for display, so a failing 4.499 never reads as 4.50.
    public static func displayedRatio(_ ratio: Double) -> Double {
        (ratio * 100).rounded(.down) / 100
    }
}
