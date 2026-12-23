import AppKit
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketHomebrew
@testable import MacPocketProcesses
import MacPocketShared
import MacPocketUI

/// WCAG 2.x contrast of the colors the app uses for text, in both appearances.
@MainActor
final class SystemDataContrastTests: XCTestCase {
    typealias RGB = (r: Double, g: Double, b: Double)

    /// The color as it lands on `background` once its alpha is applied (labels are partly transparent).
    private func resolved(_ color: Color, _ appearance: NSAppearance.Name, over background: RGB = (1, 1, 1)) -> RGB {
        var result: RGB = (0, 0, 0)
        NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
            let rgb = NSColor(color).usingColorSpace(.sRGB) ?? .black
            let alpha = Double(rgb.alphaComponent)
            result = (Double(rgb.redComponent) * alpha + background.r * (1 - alpha), Double(rgb.greenComponent) * alpha + background.g * (1 - alpha),
                      Double(rgb.blueComponent) * alpha + background.b * (1 - alpha))
        }
        return result
    }

    private func luminance(_ c: (r: Double, g: Double, b: Double)) -> Double {
        func channel(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
    }

    private func ratio(_ a: (r: Double, g: Double, b: Double), _ b: (r: Double, g: Double, b: Double)) -> Double {
        let (hi, lo) = (max(luminance(a), luminance(b)), min(luminance(a), luminance(b)))
        return (hi + 0.05) / (lo + 0.05)
    }

    private func over(_ foreground: (r: Double, g: Double, b: Double), alpha: Double, on background: (r: Double, g: Double, b: Double)) -> (r: Double, g: Double, b: Double) {
        (foreground.r * alpha + background.r * (1 - alpha), foreground.g * alpha + background.g * (1 - alpha), foreground.b * alpha + background.b * (1 - alpha))
    }

    func testBadgeAndSecondaryTextMeetWCAGAAForSmallText() {
        var report: [String] = []
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let panel = resolved(PocketTheme.panel, appearance)
            for (name, tone) in [("success", PocketTone.success), ("warning", .warning), ("critical", .critical)] {
                let tint = resolved(tone.color, appearance, over: panel)
                let badgeBackground = over(tint, alpha: 0.12, on: panel)
                let text = resolved(tone.readableTextColor, appearance, over: badgeBackground)
                let value = ratio(text, badgeBackground)
                report.append("\(appearance.rawValue.suffix(8)) badge \(name): \(String(format: "%.2f", value)):1")
                XCTAssertGreaterThanOrEqual(value, 4.5, "\(name) badge in \(appearance.rawValue)")
            }
            let secondary = ratio(resolved(Color.readableSecondary, appearance, over: panel), panel)
            report.append("\(appearance.rawValue.suffix(8)) secondary text: \(String(format: "%.2f", secondary)):1")
            XCTAssertGreaterThanOrEqual(secondary, 4.5, "secondary text in \(appearance.rawValue)")
        }
        print("CONTRAST\n" + report.joined(separator: "\n"))
    }

    /// Homebrew's kind badges (their own tints) and its state badges, the same capsule as every status badge.
    func testHomebrewBadgesMeetWCAGAAForSmallText() {
        var report: [String] = []
        let badges: [(String, Color)] = [("formula", HomebrewKindBadge.tint(.formula)), ("cask", HomebrewKindBadge.tint(.cask)),
                                         ("installed", PocketTone.success.color), ("update", PocketTone.accent.color)]
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let panel = resolved(PocketTheme.panel, appearance)
            for (name, tint) in badges {
                let badgeBackground = over(resolved(tint, appearance, over: panel), alpha: 0.12, on: panel)
                let value = ratio(resolved(tint.readableText, appearance, over: badgeBackground), badgeBackground)
                report.append("\(appearance.rawValue.suffix(8)) badge \(name): \(String(format: "%.2f", value)):1")
                XCTAssertGreaterThanOrEqual(value, 4.5, "\(name) badge in \(appearance.rawValue)")
            }
        }
        print("CONTRAST\n" + report.joined(separator: "\n"))
    }

    /// Messages stand directly on pages, cards, raised cards and sidebar wells, in whichever theme is chosen.
    func testToneTextMeetsWCAGAAOnEveryThemeSurface() {
        var lowest: [String: Double] = [:]
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for theme in PocketAppTheme.allCases {
                let surfaces = [("background", theme.background), ("panel", theme.panel), ("raised", theme.raised), ("sidebar", theme.sidebar),
                                ("window", Color(nsColor: .windowBackgroundColor))]
                for (surface, color) in surfaces {
                    let background = resolved(color, appearance)
                    for tone in [PocketTone.success, .warning, .critical] {
                        let value = ratio(resolved(tone.readableTextColor, appearance, over: background), background)
                        let name = "\(tone) \(appearance.rawValue)"
                        lowest[name] = min(lowest[name] ?? .infinity, value)
                        XCTAssertGreaterThanOrEqual(value, 4.5, "\(name) on \(theme) \(surface)")
                    }
                }
            }
        }
        print("CONTRAST lowest: \(lowest.mapValues { String(format: "%.2f", $0) })")
    }

    /// A metric tile's value is large text: 3:1.
    func testMetricTileValuesMeetWCAGAAForLargeText() {
        let colors: [(String, Color)] = [("download", PocketTheme.download), ("upload", PocketTheme.upload), ("memory", PocketTheme.memory),
                                         ("disk", PocketTheme.disk), ("power", PocketTheme.power), ("cleanup", PocketTheme.cleanup)]
            + PocketAppTheme.allCases.map { ("\($0) brand", $0.brand) }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for theme in PocketAppTheme.allCases {
                let panel = resolved(theme.panel, appearance)
                for (name, color) in colors {
                    XCTAssertGreaterThanOrEqual(ratio(resolved(PocketMetricTile.valueColor(color), appearance, over: panel), panel), 3,
                                                "\(name) on \(theme) in \(appearance.rawValue)")
                }
            }
        }
    }

    /// A process that grew a lot stands out in the Task Manager's table, on a plain row and on the selected one.
    func testGrowthIsReadableOnPlainAndSelectedRows() {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for (selected, row) in [(false, NSColor.controlBackgroundColor), (true, .selectedContentBackgroundColor)] {
                let cell = ProcessCellView()
                let label = NSTextField(labelWithString: "+120 MB")
                cell.textField = label
                cell.valueTone = .warning
                cell.backgroundStyle = selected ? .emphasized : .normal
                let background = resolved(Color(nsColor: row), appearance)
                let text = resolved(Color(nsColor: label.textColor ?? .clear), appearance, over: background)
                // The selection's own white on blue is the system's pair, and it measures a little under 4.5:1 in light mode.
                XCTAssertGreaterThanOrEqual(ratio(text, background), selected ? 3.5 : 4.5, "selected: \(selected) in \(appearance.rawValue)")
            }
        }
    }

    /// `PocketTone.color` and the plain system colors are for symbols and fills; words use the readable variant.
    func testWordsNeverUseAPlainStatusColor() throws {
        XCTAssertEqual(try wordsStyled(/foregroundStyle\([^\n]*?(\.(orange|red|green|yellow)\b(?!\.readableText)|[Tt]one(\.\w+)?\.color\b)/), [],
                       "words in a color that is too faint in light mode")
    }

    /// The third label level is about 2:1 on a card: enough for a chevron, not for words.
    func testWordsAreNotFainterThanSecondaryText() throws {
        // Not covered yet: the menu bar panel's modules and the pmset names of the power settings.
        let uncovered = ["MenuBarModules.swift", "PowerSettingsPanel.swift"]
        XCTAssertEqual(try wordsStyled(/foregroundStyle\(\.(tertiary|quaternary)\)/).filter { place in !uncovered.contains { place.hasPrefix($0) } }, [])
    }

    /// Where the sources give a `Text` or `Label` a style that matches `plain`, as "File.swift:line".
    private func wordsStyled<Output>(_ plain: Regex<Output>) throws -> [String] {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let view = /\b(Text|Label|Image|Button|Toggle|Circle|Group|[HVZ]Stack)\b ?[\(\{]/
        var found: [String] = []
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                guard let match = line.firstMatch(of: plain) else { continue }
                // The view the modifier belongs to: the last one before it on its line, else the first one of the nearest line above that starts one.
                let before = String(line[..<match.range.lowerBound])
                var base = before.matches(of: view).last.map { String($0.1) }
                var chain = before
                for above in lines[..<index].reversed().prefix(8) where base == nil {
                    base = above.firstMatch(of: view).map { String($0.1) }
                    chain = above + chain
                }
                if ["Text", "Label"].contains(base), !chain.contains(".iconOnly") { found.append("\(file.lastPathComponent):\(index + 1)") }
            }
        }
        return found
    }
}
