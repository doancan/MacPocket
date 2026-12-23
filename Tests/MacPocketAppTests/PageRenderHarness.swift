import AppKit
@testable import MacPocketApp
import ScreenCaptureKit
import SwiftUI
import XCTest

/// Draws a SwiftUI page off screen at chosen sizes and appearances and writes PNGs, so a page can be reviewed
/// without touching a person's running window. Opt-in: set `MACPOCKET_RENDER_DIR=<dir>` (see
/// docs/development/testing.md).
@MainActor
enum PageRenderHarness {
    struct Variant {
        let name: String
        let width: CGFloat
        let height: CGFloat
        let dark: Bool
        /// Pixels per point; nil keeps the window's own backing scale.
        var scale: CGFloat? = nil

        static let standard = [
            Variant(name: "narrow", width: 720, height: 900, dark: false),
            Variant(name: "narrow-dark", width: 720, height: 900, dark: true),
            Variant(name: "medium", width: 1_000, height: 900, dark: false),
            Variant(name: "wide", width: 1_400, height: 900, dark: false),
            Variant(name: "medium-dark", width: 1_000, height: 900, dark: true),
        ]
    }

    /// The directory the images go to, or a skip when the run did not ask for them. The app's text language is
    /// installed for `test` only and put back when it ends.
    static func outputDirectory(for test: XCTestCase) throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["MACPOCKET_RENDER_DIR"] else {
            throw XCTSkip("Set MACPOCKET_RENDER_DIR to write page images.")
        }
        keepPreferences(for: test)
        try matchLanguage(for: test)
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Pages save their tab, page and settings as they are drawn. The test runner's own preferences outlive the run, so
    /// what `test` changed in them is put back when it ends.
    private static func keepPreferences(for test: XCTestCase) {
        let before = storedPreferences()
        test.addTeardownBlock { @MainActor in
            let after = storedPreferences()
            for key in Set(before.keys).union(after.keys) where before[key] != after[key] {
                UserDefaults.standard.set(before[key], forKey: key)
            }
        }
    }

    private static func storedPreferences() -> [String: NSObject] {
        CFPreferencesCopyMultiple(nil, kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: NSObject] ?? [:]
    }

    /// Language a dedicated image run asked for, installed for the rest of the process.
    private static var requestedLanguage: String?

    /// The test runner carries no translations, so pages would show the Turkish source text with dates, lists and
    /// numbers in the Mac's language ("Son açılış Dec 15 at 13:23"). The app's table for the language
    /// `pocketLocale` formats in is installed, so text and formats agree.
    /// - A requested language (`MACPOCKET_RENDER_LANGUAGE=tr|en`, or the site images' `MACPOCKET_SITE_LANGUAGE`) is
    ///   installed once for the whole process, before `pocketLocale` is first read, so the dates and numbers follow
    ///   it too. Only a dedicated image run asks for one.
    /// - Without one, the Mac's language table is installed for `test` only and removed when it ends, so no other
    ///   test sees it; assertions on rendered text must not depend on the language.
    private static func matchLanguage(for test: XCTestCase) throws {
        let environment = ProcessInfo.processInfo.environment
        guard let requested = environment["MACPOCKET_RENDER_LANGUAGE"] ?? environment["MACPOCKET_SITE_LANGUAGE"] else {
            try SiteLanguage.use(pocketLocale.language.languageCode?.identifier == "tr" ? "tr" : "en", in: test)
            return
        }
        if let requestedLanguage {
            guard requestedLanguage == requested else {
                throw XCTSkip("Page images are already drawn in \(requestedLanguage) in this run.")
            }
            return
        }
        _ = try SiteLanguage.install(requested)
        requestedLanguage = requested
        let formats = pocketLocale.language.languageCode?.identifier ?? "en"
        guard formats == requested else {
            throw XCTSkip("Dates and numbers already follow \(formats) in this run; draw \(requested) images in a run of their own.")
        }
    }

    /// Liquid Glass does not draw into an offscreen bitmap (a blank band), so pages render in the plain style.
    static func withPlainChrome(_ test: XCTestCase) {
        let key = "MacPocket.liquidGlass"
        let previous = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(false, forKey: key)
        test.addTeardownBlock {
            if let previous { UserDefaults.standard.set(previous, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    /// Renders `content` once per variant and returns the PNG paths.
    @discardableResult
    static func render<Content: View>(_ content: @autoclosure () -> Content, name: String, into directory: URL,
                                      variants: [Variant] = Variant.standard) throws -> [URL] {
        try variants.map { variant in
            // The app keeps `Locale.current` aligned with its language (`AppLanguage.alignLocale`); the test runner
            // does not, so relative dates and other environment-formatted text get the same locale here.
            let host = NSHostingView(rootView: content()
                .environment(\.locale, pocketLocale)
                .frame(width: variant.width, height: variant.height, alignment: .topLeading)
                .background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: variant.width, height: variant.height),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: variant.dark ? .darkAqua : .aqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            host.layoutSubtreeIfNeeded()
            let bitmap: NSBitmapImageRep
            if let scale = variant.scale {
                // A bitmap with more pixels per point than the window's backing store; the view draws into it
                // at that resolution.
                bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(variant.width * scale), pixelsHigh: Int(variant.height * scale),
                                                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                bitmap.size = host.bounds.size
            } else {
                bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let file = directory.appendingPathComponent("\(name)-\(variant.name).png")
            try png.write(to: file)
            return file
        }
    }

    /// Like `render`, but through the window server, as the screen shows the window: the only way to draw what
    /// `cacheDisplay` leaves out, such as an inspector's vibrant material. The window is placed far off every
    /// display and needs no screen recording permission (MacPocket captures only its own windows).
    @discardableResult
    static func capture<Content: View>(_ content: @autoclosure () -> Content, name: String, into directory: URL,
                                       variants: [Variant]) async throws -> [URL] {
        var files: [URL] = []
        for variant in variants {
            let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: variant.width, height: variant.height),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: variant.dark ? .darkAqua : .aqua)
            window.contentView = NSHostingView(rootView: content()
                .frame(width: variant.width, height: variant.height, alignment: .topLeading)
                .background(Color(nsColor: .windowBackgroundColor)))
            window.orderFrontRegardless()
            defer { window.orderOut(nil) }
            try await Task.sleep(for: .milliseconds(600))
            window.display()
            let shareable = try await SCShareableContent.currentProcess
            let target = try XCTUnwrap(shareable.windows.first { Int($0.windowID) == window.windowNumber })
            let configuration = SCStreamConfiguration()
            // The window's frame includes its title bar; the capture is cropped to the content below.
            configuration.sourceRect = CGRect(x: 0, y: target.frame.height - variant.height, width: variant.width, height: variant.height)
            configuration.width = Int(variant.width * (variant.scale ?? window.backingScaleFactor))
            configuration.height = Int(variant.height * (variant.scale ?? window.backingScaleFactor))
            configuration.showsCursor = false
            configuration.ignoreShadowsSingleWindow = true
            guard let image = try? await captureImage(SCContentFilter(desktopIndependentWindow: target), configuration) else {
                // No capture while the screen is locked: drawn without the window server instead (inspectors lose
                // their material there).
                files += try render(content(), name: name, into: directory, variants: [variant])
                continue
            }
            let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            let file = directory.appendingPathComponent("\(name)-\(variant.name).png")
            try png.write(to: file)
            files.append(file)
        }
        return files
    }

    /// The window server now and then refuses a capture while it is busy; a second try a moment later succeeds.
    private static func captureImage(_ filter: SCContentFilter, _ configuration: SCStreamConfiguration) async throws -> CGImage {
        for _ in 1..<3 {
            if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) { return image }
            try await Task.sleep(for: .seconds(1))
        }
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}
