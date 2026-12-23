import Foundation

/// The file names of a multi-part archive: `film.part1.rar`, `film.part2.rar`, or the older `film.rar`, `film.r00`.
public struct RARVolumeName: Equatable, Sendable {
    private enum Style: Equatable { case part(marker: String, digits: Int, suffix: String), extensions(suffix: String) }

    /// The name without the part number and the extension.
    public let base: String
    /// Zero for the first part.
    public let index: Int
    private let style: Style

    private static let letters = Array("rstuvwxyz")

    public init(fileName: String) {
        if let match = fileName.wholeMatch(of: /(?i)(.+)(\.part)([0-9]{1,5})(\.rar)/), let number = Int(match.3), number > 0 {
            base = String(match.1)
            index = number - 1
            style = .part(marker: String(match.2), digits: match.3.count, suffix: String(match.4))
        } else if let match = fileName.wholeMatch(of: /(.+)\.([r-zR-Z])([0-9]{2})/), let number = Int(match.3),
                  let letter = Self.letters.firstIndex(of: Character(match.2.lowercased())) {
            base = String(match.1)
            index = letter * 100 + number + 1
            style = .extensions(suffix: match.2.first?.isUppercase == true ? ".RAR" : ".rar")
        } else {
            let url = fileName as NSString
            base = url.pathExtension.lowercased() == "rar" ? url.deletingPathExtension : fileName
            index = 0
            style = .extensions(suffix: base == fileName ? "" : "." + url.pathExtension)
        }
    }

    public func fileName(at index: Int) -> String {
        switch style {
        case let .part(marker, digits, suffix):
            let number = String(index + 1)
            return base + marker + String(repeating: "0", count: max(0, digits - number.count)) + number + suffix
        case let .extensions(suffix):
            guard index > 0 else { return base + suffix }
            // .r00 to .r99, then .s00 and so on.
            let letter = String(Self.letters[min((index - 1) / 100, Self.letters.count - 1)])
            let number = (index - 1) % 100
            return base + "." + (suffix == ".RAR" ? letter.uppercased() : letter) + (number < 10 ? "0" : "") + String(number)
        }
    }
}
