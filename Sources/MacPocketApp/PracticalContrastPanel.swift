import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// The contrast checker: two colors, picked or typed as hex, their WCAG ratio and the criteria it meets. The ratio
/// follows every change; there is nothing to run.
struct PracticalContrastPanel: View {
    nonisolated static let defaultForeground = "#1D1D1F"
    nonisolated static let defaultBackground = "#FFFFFF"

    @Binding var foreground: String
    @Binding var background: String

    private var foregroundColor: SRGBColor? { SRGBColor(hex: foreground) }
    private var backgroundColor: SRGBColor? { SRGBColor(hex: background) }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: PocketSpacing.l) { colorFields }
                VStack(alignment: .leading, spacing: PocketSpacing.m) { colorFields }
            }
            HStack(spacing: PocketSpacing.s) {
                Button { swap(&foreground, &background) } label: { Label("Renkleri Değiştir", systemImage: "arrow.left.arrow.right") }
                Button("Sıfırla") { foreground = Self.defaultForeground; background = Self.defaultBackground }
            }
            if let foregroundColor, let backgroundColor {
                let result = ContrastChecker.Result(foreground: foregroundColor, background: backgroundColor)
                preview(foregroundColor, on: backgroundColor)
                verdict(result)
            } else {
                PocketMessage("Rengi #RGB ya da #RRGGBB biçiminde yaz, örneğin #1D1D1F.", tone: .warning)
            }
            Text("Büyük metin: en az 18 punto ya da 14 punto kalın. Saydamlık hesaba katılmaz; renkler sRGB’ye çevrilerek ölçülür ve oran yuvarlanmadan eşiklerle karşılaştırılır.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var colorFields: some View {
        colorField("Metin rengi", hex: $foreground)
        colorField("Arka plan rengi", hex: $background)
    }

    private func colorField(_ title: LocalizedStringKey, hex: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            Text(title).font(.callout.weight(.semibold))
            HStack(spacing: PocketSpacing.s) {
                ColorPicker(title, selection: Self.color(hex), supportsOpacity: false).labelsHidden()
                TextField("#RRGGBB", text: hex)
                    .font(.system(.callout, design: .monospaced)).pocketRoundedTextField()
                    .frame(width: 120)
                    .accessibilityLabel(Text(title))
            }
        }
    }

    private func preview(_ text: SRGBColor, on surface: SRGBColor) -> some View {
        let textColor = Color(.sRGB, red: text.red, green: text.green, blue: text.blue)
        return VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Text("Büyük metin örneği").font(.system(size: 24, weight: .regular))
            Text("Normal metin örneği: Pijamalı hasta yağız şoföre çabucak güvendi.").font(.body)
            HStack(spacing: PocketSpacing.s) {
                Image(systemName: "star.fill")
                Image(systemName: "gearshape.fill")
                RoundedRectangle(cornerRadius: PocketRadius.small).strokeBorder(textColor, lineWidth: 2).frame(width: 64, height: 22)
            }
            .font(.title3)
            .accessibilityHidden(true)
        }
        .foregroundStyle(textColor)
        .padding(PocketSpacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.sRGB, red: surface.red, green: surface.green, blue: surface.blue),
                    in: RoundedRectangle(cornerRadius: PocketRadius.medium))
        .overlay { RoundedRectangle(cornerRadius: PocketRadius.medium).strokeBorder(PocketTheme.line) }
    }

    private func verdict(_ result: ContrastChecker.Result) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
                Text("Kontrast oranı").font(.headline)
                Text(verbatim: Self.ratioText(result.ratio)).font(.title2.weight(.semibold)).monospacedDigit()
                    .textSelection(.enabled)
            }
            Grid(alignment: .leading, horizontalSpacing: PocketSpacing.l, verticalSpacing: PocketSpacing.s) {
                ForEach(ContrastChecker.Criterion.allCases, id: \.self) { criterion in
                    GridRow {
                        Text(criterion.title)
                        Text(verbatim: Self.ratioText(criterion.minimumRatio)).foregroundStyle(.secondary).monospacedDigit()
                        if result.passes(criterion) {
                            PocketStatusBadge(text: "Geçer", systemImage: "checkmark", tone: .success)
                        } else {
                            PocketStatusBadge(text: "Geçmez", systemImage: "xmark", tone: .critical)
                        }
                    }
                }
            }
            .font(.callout)
        }
        .pocketCard(padding: PocketSpacing.m)
    }

    /// The ratio as `4,54:1` in the app's language, cut rather than rounded.
    nonisolated static func ratioText(_ ratio: Double) -> String {
        ContrastChecker.displayedRatio(ratio).formatted(.number.precision(.fractionLength(0...2)).locale(pocketLocale)) + ":1"
    }

    /// A color well bound to a hex string; a picked color is converted to sRGB first, so a color from a display
    /// profile or another space is measured as it is stored in a stylesheet.
    private static func color(_ hex: Binding<String>) -> Binding<Color> {
        Binding(get: {
            let value = SRGBColor(hex: hex.wrappedValue) ?? SRGBColor(red: 0, green: 0, blue: 0)
            return Color(.sRGB, red: value.red, green: value.green, blue: value.blue)
        }, set: { color in
            guard let converted = NSColor(color).usingColorSpace(.sRGB) else { return }
            hex.wrappedValue = SRGBColor(red: converted.redComponent, green: converted.greenComponent, blue: converted.blueComponent).hex
        })
    }

    /// Run from the workspace (the tools audit and the command bar run every tool): the ratio and each criterion.
    nonisolated static func summary(foreground: String, background: String) throws -> PracticalResult {
        guard let text = SRGBColor(hex: foreground), let surface = SRGBColor(hex: background) else { throw PracticalContrastError.color }
        let result = ContrastChecker.Result(foreground: text, background: surface)
        let lines = ContrastChecker.Criterion.allCases.map { criterion in
            criterion.title + ": " + (result.passes(criterion) ? String(localized: "Geçer") : String(localized: "Geçmez"))
        }
        return PracticalResult(text: ratioText(result.ratio), notes: lines)
    }
}

enum PracticalContrastError: Error, LocalizedError {
    case color
    var errorDescription: String? { String(localized: "Rengi #RGB ya da #RRGGBB biçiminde yaz, örneğin #1D1D1F.") }
}

extension ContrastChecker.Criterion {
    var title: String {
        switch self {
        case .normalAA: String(localized: "Normal metin · AA")
        case .largeAA: String(localized: "Büyük metin · AA")
        case .normalAAA: String(localized: "Normal metin · AAA")
        case .largeAAA: String(localized: "Büyük metin · AAA")
        case .nonText: String(localized: "Simge ve arayüz öğeleri · AA")
        }
    }
}
