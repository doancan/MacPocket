import Foundation

package struct GhosttyColor: Hashable, Sendable {
    package let hex: UInt32

    package init(hex: UInt32) { self.hex = hex & 0xFFFFFF }

    /// `#1e1e2e`, `1e1e2e` or `#fff`. Ghostty also takes X11 names, which stay text.
    package init?(_ text: String) {
        var digits = text.hasPrefix("#") ? String(text.dropFirst()) : text
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        hex = value
    }

    package var text: String { String(format: "#%06x", hex) }

    /// Relative luminance, 0 (black) to 1.
    package var luminance: Double {
        func linear(_ shift: UInt32) -> Double {
            let value = Double((hex >> shift) & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }
}

package struct GhosttyTheme: Equatable, Sendable, Identifiable {
    package let name: String
    package let isCustom: Bool
    package var background: GhosttyColor
    package var foreground: GhosttyColor
    package var cursor: GhosttyColor?
    package var selection: GhosttyColor?
    /// The 16 ANSI colours.
    package var palette: [GhosttyColor]

    package var id: String { (isCustom ? "custom:" : "") + name }
    package var isDark: Bool { background.luminance < 0.4 }

    /// Ghostty's built-in look, for a config without a theme.
    package static let standard = GhosttyTheme(name: "", isCustom: false, config: GhosttyConfigDocument())

    private static let standardPalette: [UInt32] = [
        0x1d1f21, 0xcc6666, 0xb5bd68, 0xf0c674, 0x81a2be, 0xb294bb, 0x8abeb7, 0xc5c8c6,
        0x666666, 0xd54e53, 0xb9ca4a, 0xe7c547, 0x7aa6da, 0xc397d8, 0x70c0b1, 0xeaeaea,
    ]

    package init(name: String, isCustom: Bool, config: GhosttyConfigDocument) {
        self.name = name
        self.isCustom = isCustom
        background = GhosttyColor(hex: 0x282c34)
        foreground = GhosttyColor(hex: 0xffffff)
        palette = Self.standardPalette.map(GhosttyColor.init(hex:))
        apply(config)
    }

    /// The colours a config sets on top of its theme.
    package func overridden(by config: GhosttyConfigDocument) -> GhosttyTheme {
        var copy = self
        copy.apply(config)
        return copy
    }

    private mutating func apply(_ config: GhosttyConfigDocument) {
        func color(_ key: String) -> GhosttyColor? { config.value(key).flatMap(GhosttyColor.init) }
        background = color("background") ?? background
        foreground = color("foreground") ?? foreground
        cursor = color("cursor-color") ?? cursor
        selection = color("selection-background") ?? selection
        for value in config.values("palette") {
            let parts = value.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, let index = Int(parts[0]), palette.indices.contains(index), let color = GhosttyColor(parts[1]) else { continue }
            palette[index] = color
        }
    }

    /// Reads every theme of the folders; a custom theme hides a built-in one of the same name, as in Ghostty.
    package static func load(custom: URL, builtIn: URL?) -> [GhosttyTheme] {
        func read(_ folder: URL, isCustom: Bool) -> [GhosttyTheme] {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            return files.prefix(5_000).compactMap { file in
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
                return GhosttyTheme(name: file.lastPathComponent, isCustom: isCustom, config: GhosttyConfigDocument(text: text))
            }
        }
        let own = read(custom, isCustom: true), names = Set(own.map(\.name))
        let others = (builtIn.map { read($0, isCustom: false) } ?? []).filter { !names.contains($0.name) }
        return (own + others).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// The `theme` setting: one theme, or one for light and one for dark mode.
package struct GhosttyThemeChoice: Equatable, Sendable {
    package var light: String
    package var dark: String

    package init(light: String, dark: String) {
        self.light = light
        self.dark = dark
    }

    package init(_ value: String?) {
        light = ""
        dark = ""
        guard let value, !value.isEmpty else { return }
        var pair: [String: String] = [:]
        for part in value.split(separator: ",") {
            let sides = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if sides.count == 2 { pair[sides[0]] = sides[1] }
        }
        light = pair["light"] ?? pair["dark"] ?? value
        dark = pair["dark"] ?? pair["light"] ?? value
    }

    package var followsAppearance: Bool { light != dark }

    package var value: String? {
        if light.isEmpty, dark.isEmpty { return nil }
        return followsAppearance && !light.isEmpty && !dark.isEmpty ? "light:\(light),dark:\(dark)" : (dark.isEmpty ? light : dark)
    }
}
