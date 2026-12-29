import AppKit
import MacPocketUI
import SwiftUI

extension GhosttyColor {
    var color: Color { Color(hex: hex) }
}

/// A drawing of a Ghostty window with the draft's theme, font, spacing and cursor. It is not Ghostty itself, so it
/// shows what the settings do, not every pixel.
struct GhosttyPreview: View {
    let model: GhosttyConfigModel
    let dark: Bool

    private var theme: GhosttyTheme { model.appliedTheme(dark: dark) }
    private var opacity: Double { number("background-opacity", 1) }
    private var isBlurred: Bool { opacity < 1 && !["false", "0"].contains(model.value("background-blur") ?? "false") }
    private var titlebar: String { model.value("macos-titlebar-style") ?? "transparent" }

    private func number(_ key: String, _ standard: Double) -> Double {
        // `2,4` sets two sides; the first is enough for a drawing.
        model.value(key).flatMap { Double($0.prefix { $0 != "," && $0 != "%" }) } ?? standard
    }

    private var fontSize: CGFloat { min(max(number("font-size", 13), 6), 40) }
    private var font: Font {
        guard let family = model.fontFamily,
              let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: fontSize) else {
            return .system(size: fontSize, design: .monospaced)
        }
        return Font(font as CTFont)
    }

    var body: some View {
        let theme = theme
        VStack(alignment: .leading, spacing: 0) {
            if titlebar != "hidden" {
                HStack(spacing: 7) {
                    if model.value("macos-window-buttons") != "hidden" {
                        ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) { Circle().fill(Color(hex: $0)).frame(width: 11, height: 11) }
                    }
                    Spacer()
                }
                .overlay { Text(verbatim: "~/Projects/app").font(.caption.weight(.semibold)).foregroundStyle(theme.foreground.color.opacity(0.7)) }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(titlebar == "native" ? Color(nsColor: .windowBackgroundColor) : .clear)
            }
            screen(theme)
                .padding(.horizontal, min(number("window-padding-x", 2), 60))
                .padding(.vertical, min(number("window-padding-y", 2), 60))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(theme.background.color.opacity(opacity))
        .background { if opacity < 1 { backdrop } }
        .clipShape(RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous).strokeBorder(PocketTheme.line, lineWidth: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ghostty önizlemesi")
        .accessibilityValue(Text(verbatim: [dark ? model.themeChoice.dark : model.themeChoice.light, model.fontFamily ?? ""].joined(separator: " ")))
    }

    /// Something to see through the window.
    private var backdrop: some View {
        LinearGradient(colors: [.purple, .blue, .teal, .orange], startPoint: .topLeading, endPoint: .bottomTrailing)
            .blur(radius: isBlurred ? 24 : 0)
    }

    private func screen(_ theme: GhosttyTheme) -> some View {
        func ansi(_ index: Int) -> Color { theme.palette[index].color }
        let plain = theme.foreground.color
        let extra = fontSize * number("adjust-cell-height", 0) / 100
        return VStack(alignment: .leading, spacing: max(0, 3 + extra)) {
            line([("➜ ", ansi(2)), ("app ", ansi(6)), ("git:(", ansi(4)), ("main", ansi(1)), (") ", ansi(4)), ("git status -s", plain)])
            line([(" M ", ansi(1)), ("Sources/App.swift", plain)])
            line([("?? ", ansi(3)), ("docs/ghostty.md", plain)])
            line([("➜ ", ansi(2)), ("app ", ansi(6)), ("swift test", plain)])
            line([("✔ ", ansi(10)), ("128 tests passed ", plain), ("(1.42s)", ansi(8))])
            line([("let ", ansi(5)), ("ok = a ", plain), ("!=", ansi(3)), (" b ", plain), ("=>", ansi(3)), (" \"0O1lI\"", ansi(2))])
            HStack(spacing: 0) {
                line([("➜ ", ansi(2)), ("app ", ansi(6))])
                cursor(theme)
            }
            HStack(spacing: 4) {
                ForEach(0..<8, id: \.self) { index in
                    VStack(spacing: 0) { ansi(index); ansi(index + 8) }
                        .frame(width: 18, height: 14)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }
            }
            .padding(.top, 4)
        }
        .font(font)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    private func line(_ parts: [(String, Color)]) -> some View {
        let text = parts.reduce(into: AttributedString()) { text, part in
            var piece = AttributedString(part.0)
            piece.foregroundColor = part.1
            text += piece
        }
        return Text(text).tracking(fontSize * 0.6 * number("adjust-cell-width", 0) / 100)
    }

    @ViewBuilder private func cursor(_ theme: GhosttyTheme) -> some View {
        let color = (theme.cursor ?? theme.foreground).color.opacity(number("cursor-opacity", 1))
        let width = fontSize * 0.6, height = fontSize * 1.2
        switch model.value("cursor-style") ?? "block" {
        case "bar": Rectangle().fill(color).frame(width: 2, height: height)
        case "underline": Rectangle().fill(color).frame(width: width, height: 2).frame(height: height, alignment: .bottom)
        case "block_hollow": Rectangle().strokeBorder(color, lineWidth: 1).frame(width: width, height: height)
        default: Rectangle().fill(color).frame(width: width, height: height)
        }
    }
}

/// A theme's colours in a small tile.
struct GhosttyThemeSwatch: View {
    let theme: GhosttyTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "~ $ ghostty").font(.caption.monospaced()).foregroundStyle(theme.foreground.color).lineLimit(1)
            HStack(spacing: 3) {
                ForEach(1..<7, id: \.self) { index in Circle().fill(theme.palette[index].color).frame(width: 9, height: 9) }
            }
        }
        .padding(PocketSpacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.background.color, in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
        .accessibilityHidden(true)
    }
}
