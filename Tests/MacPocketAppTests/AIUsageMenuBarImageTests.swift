import AppKit
import MacPocketAIUsage
import MacPocketTestSupport
import UsageCore
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// The AI usage menu bar item is a colored (non-template) image, so `MenuBarSurface.flatten` cannot recolor it:
/// the item itself has to be drawn for the bar it sits on.
@MainActor
final class AIUsageMenuBarImageTests: XCTestCase {
    private let now = Date()

    private func service(_ accounts: [(AIUsageAccount, Double, FetchStatus)]) -> AIUsageService {
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil, secrets: NoKeys())
        var settings = AIUsageSettings()
        settings.accounts = accounts.map(\.0)
        service.setSettings(settings)
        service.setFixtureBoards(Dictionary(uniqueKeysWithValues: accounts.map { account, used, status in
            let limit = UsageLimit(id: "session", label: "session", percentUsed: used, resetsAt: now.addingTimeInterval(3_600), severity: .normal)
            return (account.id, UsageBoard(snapshots: [UsageSnapshot(provider: account.provider.providerID, fetchedAt: now,
                                                                     limits: [limit], status: status)]))
        }))
        return service
    }

    private func claude(_ name: String) -> AIUsageAccount {
        AIUsageAccount(name: name, source: .claudeProfile(directory: "/tmp/menubar-image/" + name, service: nil))
    }

    private func provider(_ service: AIUsageService) -> MenuBarImageProvider {
        MenuBarImageProvider(model: PocketModel(startMonitoring: false), preferences: MenuBarPreferences(), history: MenuBarHistory(),
                             aiUsage: service)
    }

    private func bitmap(_ image: NSImage, scale: CGFloat = 2) throws -> NSBitmapImageRep {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(image.size.width * scale),
                                                 pixelsHigh: Int(image.size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                                 hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = image.size
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// Mean relative luminance of the mostly opaque, colorless pixels: the text (label colors are partly
    /// transparent; provider marks and threshold colors are tinted and left out).
    private func inkLuminance(_ image: NSImage) throws -> (luminance: Double, pixels: Int) {
        let rep = try bitmap(image)
        var total = 0.0, count = 0
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.6 else { continue }
                let (r, g, b) = (Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent))
                guard max(r, g, b) - min(r, g, b) < 0.08 else { continue }
                total += WCAG.luminance((r, g, b))
                count += 1
            }
        }
        return (count == 0 ? 0 : total / Double(count), count)
    }

    func testPreviewDrawsTheItemLightOnTheDarkBarAndDarkOnTheLightBar() throws {
        let service = service([(claude("Claude"), 20, .ok), (claude("Claude (t)"), 30, .ok)])
        let provider = provider(service)
        for dark in [false, true] {
            let surface = MenuBarSurface(dark: dark)
            let image = surface.flatten(provider.image(.aiUsage, dark: dark))
            let ink = try inkLuminance(image)
            XCTAssertGreaterThan(ink.pixels, 100, "the item has text to sample")
            if dark {
                XCTAssertGreaterThan(ink.luminance, 0.7, "text on the dark bar must be light")
            } else {
                XCTAssertLessThan(ink.luminance, 0.1, "text on the light bar must be dark")
            }
        }
    }

    private func rgb(_ color: NSColor) throws -> (WCAG.RGB, alpha: Double) {
        let srgb = try XCTUnwrap(color.usingColorSpace(.sRGB))
        return ((Double(srgb.redComponent), Double(srgb.greenComponent), Double(srgb.blueComponent)), Double(srgb.alphaComponent))
    }

    /// Every color of the item against the preview bar over each stop of its wallpaper (the bar is translucent).
    func testItemColorsKeepTheirContrastOnBothBars() throws {
        var report: [String] = []
        for dark in [false, true] {
            let surface = MenuBarSurface(dark: dark), ink = AIUsageMenuBarImage.Ink(dark: dark)
            let fill = try rgb(NSColor(surface.barFill))
            for stop in surface.wallpaper {
                let bar = WCAG.over(fill.0, alpha: fill.alpha, on: try rgb(NSColor(stop)).0)
                for (name, color, minimum) in [("text", ink.text, 4.5), ("warning", ink.warning, 4.5), ("critical", ink.critical, 4.5)] {
                    let foreground = try rgb(color)
                    let ratio = WCAG.ratio(WCAG.over(foreground.0, alpha: foreground.alpha, on: bar), bar)
                    report.append("\(dark ? "dark" : "light") \(name): \(String(format: "%.2f", ratio)):1")
                    XCTAssertGreaterThanOrEqual(ratio, minimum, "\(name) on the \(dark ? "dark" : "light") bar")
                }
            }
        }
        print("CONTRAST\n" + report.joined(separator: "\n"))
    }

    func testImageDescribesEveryPinnedAccountWithItsQuota() throws {
        let work = claude("Claude (work)"), main = claude("Claude")
        let service = service([(main, 20, .ok), (work, 30, .stale(reason: "network"))])
        let image = try XCTUnwrap(AIUsageMenuBarImage.make(service: service, settings: MenuBarModuleSettings.defaults(for: .aiUsage), dark: false))
        let description = try XCTUnwrap(image.accessibilityDescription)
        XCTAssertTrue(description.contains("Claude: ") && description.contains(AIUsageService.percent(80)), description)
        XCTAssertTrue(description.contains("Claude (work): ") && description.contains(AIUsageService.percent(70)), description)
        XCTAssertTrue(description.contains(AIUsageText.status(service.snapshot(for: work))), "a stale reading says why: \(description)")
    }

    func testStatusSymbolMarksOnlyReadingsThatNeedAttention() throws {
        func width(_ status: FetchStatus) throws -> CGFloat {
            let image = AIUsageMenuBarImage.make(service: service([(claude("Claude"), 20, status)]),
                                                 settings: MenuBarModuleSettings.defaults(for: .aiUsage), dark: false)
            return try XCTUnwrap(image).size.width
        }
        let current = try width(.ok)
        XCTAssertEqual(try width(.rateLimited(until: now.addingTimeInterval(60), wait: 60)), current, "waiting is not a problem")
        XCTAssertGreaterThan(try width(.stale(reason: "network")), current)
        XCTAssertGreaterThan(try width(.needsSignIn), current)
    }

    func testRenderKeyChangesWhenAnAccountCrossesAThresholdAtTheSameShownPercent() {
        var settings = MenuBarModuleSettings.defaults(for: .aiUsage)
        settings.colorMode = .thresholds
        let account = claude("Claude")
        // 64.6% and 65.4% used both show "35%" remaining, but only the second is a warning.
        let below = AIUsageMenuBarImage.renderKey(service: service([(account, 64.6, .ok)]), settings: settings)
        let above = AIUsageMenuBarImage.renderKey(service: service([(account, 65.4, .ok)]), settings: settings)
        XCTAssertNotEqual(below, above)
        let stale = AIUsageMenuBarImage.renderKey(service: service([(account, 65.4, .stale(reason: "network"))]), settings: settings)
        XCTAssertNotEqual(above, stale)
    }

    func testThresholdLevelFollowsTheShareUsed() {
        var settings = MenuBarModuleSettings.defaults(for: .aiUsage)
        settings.colorMode = .thresholds
        func level(_ used: Double) -> MenuBarLevel {
            let limit = UsageLimit(id: "session", label: "session", percentUsed: used, resetsAt: nil, severity: .normal)
            return AIUsageMenuBarImage.level(limit, settings: settings)
        }
        XCTAssertEqual(level(64), .normal)
        XCTAssertEqual(level(65), .warning)
        XCTAssertEqual(level(85), .critical)
        XCTAssertEqual(AIUsageMenuBarImage.level(nil, settings: settings), .normal)
    }

    func testALimitWhoseResetPassedIsNotColouredAsUsedUp() {
        var settings = MenuBarModuleSettings.defaults(for: .aiUsage)
        settings.colorMode = .thresholds
        let reset = now.addingTimeInterval(60)
        let limit = UsageLimit(id: "session", label: "session", percentUsed: 98, resetsAt: reset, severity: .critical)
        XCTAssertEqual(AIUsageMenuBarImage.level(limit, settings: settings, now: now), .critical)
        XCTAssertEqual(AIUsageMenuBarImage.level(limit, settings: settings, now: reset.addingTimeInterval(1)), .normal,
                       "The old window's value waits for the next reading without its alarm colour")
    }
}

/// WCAG 2.x relative luminance and contrast.
enum WCAG {
    typealias RGB = (r: Double, g: Double, b: Double)
    static func luminance(_ c: RGB) -> Double {
        func channel(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
    }
    static func ratio(_ a: RGB, _ b: RGB) -> Double {
        let (hi, lo) = (max(luminance(a), luminance(b)), min(luminance(a), luminance(b)))
        return (hi + 0.05) / (lo + 0.05)
    }
    static func over(_ top: RGB, alpha: Double, on bottom: RGB) -> RGB {
        (top.r * alpha + bottom.r * (1 - alpha), top.g * alpha + bottom.g * (1 - alpha), top.b * alpha + bottom.b * (1 - alpha))
    }
}

private struct NoKeys: AIUsageSecrets {
    func save(_ key: String, for reference: UUID) throws {}
    func read(_ reference: UUID) throws -> String { throw TokenReaderError.notFound }
    func delete(_ reference: UUID) {}
}
