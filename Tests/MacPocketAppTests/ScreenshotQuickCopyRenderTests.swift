import AppKit
import SwiftUI
import XCTest
@testable import MacPocketApp
import MacPocketCore
import MacPocketScreenshot

/// Images of the Screenshot page's after-capture and saving settings in each quick copy and save destination state,
/// and of quick copy's brief picture for a wide and a tall capture, light and dark at 1x. Opt-in
/// (`MACPOCKET_RENDER_DIR`).
@MainActor
final class ScreenshotQuickCopyRenderTests: XCTestCase {
    private let variants = [PageRenderHarness.Variant(name: "light", width: 1_000, height: 760, dark: false, scale: 1),
                            PageRenderHarness.Variant(name: "dark", width: 1_000, height: 760, dark: true, scale: 1)]

    func testSettingsRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let service = ScreenshotService.shared
        let saved = service.settings
        addTeardownBlock { service.settings = saved }
        let states: [(String, Bool, ScreenshotSaveDestination)] = [("standard", false, .folder), ("quick-ask", true, .ask), ("quick-none", true, .none)]
        for (name, quickCopy, destination) in states {
            var settings = saved
            settings.quickCopy = quickCopy
            settings.copyToClipboard = false
            settings.saveDestination = destination
            service.settings = settings
            try PageRenderHarness.render(ScreenshotView(), name: "screenshot-settings-\(name)", into: directory, variants: variants)
        }
    }

    func testThumbnailRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let variants = [PageRenderHarness.Variant(name: "light", width: 520, height: 300, dark: false, scale: 1),
                        PageRenderHarness.Variant(name: "dark", width: 520, height: 300, dark: true, scale: 1)]
        let wide = try sampleImage(width: 1_440, height: 900)
        let tall = try sampleImage(width: 400, height: 2_400)
        let content = HStack(alignment: .bottom, spacing: 24) {
            thumbnail(wide)
            thumbnail(tall)
        }
        .padding(24)
        try PageRenderHarness.render(content, name: "screenshot-quick-copy-thumbnail", into: directory, variants: variants)
    }

    private func thumbnail(_ image: NSImage) -> some View {
        let size = ScreenshotThumbnailView.imageSize(for: image.size)
        let panel = ScreenshotThumbnailView.size(forImage: size)
        return ScreenshotThumbnailView(image: image, imageSize: size).frame(width: panel.width, height: panel.height)
    }

    /// A capture-like picture: a window with a title bar and some text lines on a coloured desktop.
    private func sampleImage(width: Int, height: Int) throws -> NSImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.20, green: 0.42, blue: 0.75, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let window = CGRect(x: width / 10, y: height / 10, width: width * 8 / 10, height: height * 8 / 10)
        context.setFillColor(CGColor(gray: 0.97, alpha: 1))
        context.fill(window)
        context.setFillColor(CGColor(gray: 0.85, alpha: 1))
        context.fill(CGRect(x: window.minX, y: window.maxY - 60, width: window.width, height: 60))
        context.setFillColor(CGColor(gray: 0.55, alpha: 1))
        var y = window.maxY - 120
        while y > window.minY + 40 {
            context.fill(CGRect(x: window.minX + 40, y: y, width: window.width * 0.6, height: 18))
            y -= 50
        }
        let image = try XCTUnwrap(context.makeImage())
        return NSImage(cgImage: image, size: NSSize(width: width / 2, height: height / 2))
    }
}
