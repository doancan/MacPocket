import AppKit
import SwiftUI
import XCTest
import MacPocketCore
import MacPocketScreenshot
@testable import MacPocketApp

/// The ruler over a made-up screen (a card on a page), and the Grab from Screen page with its Ruler tile, light and
/// dark. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor final class ScreenRulerRenderTests: XCTestCase {
    func testTheRulerMeasuresTheCardUnderThePointer() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        let size = NSSize(width: 480, height: 300), scale: CGFloat = 2
        let image = try XCTUnwrap(Self.screen(size: size, scale: scale))
        let view = RulerView(screen: FrozenScreen(display: 1, frame: NSRect(origin: .zero, size: size), scale: scale, image: image))
        // The card spans x 80…320 and y 60…180 (points, top-left origin); the pointer is inside it.
        view.pointerForTesting = NSPoint(x: 150, y: size.height - 100)
        try write(view, to: directory.appendingPathComponent("ruler-gaps.png"))
        XCTAssertEqual(view.copyText, "240 × 120")

        view.measureForTesting(NSRect(x: 340, y: 40, width: 100, height: 50))
        try write(view, to: directory.appendingPathComponent("ruler-area.png"))
        XCTAssertEqual(view.copyText, "100 × 50")
    }

    func testTheGrabPageShowsTheRuler() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        try PageRenderHarness.render(ScreenGrabView(), name: "screen-grab-ruler", into: directory,
                                     variants: [.init(name: "light", width: 1_000, height: 600, dark: false),
                                                .init(name: "dark", width: 1_000, height: 600, dark: true),
                                                .init(name: "narrow", width: 720, height: 600, dark: false),
                                                .init(name: "wide", width: 1_400, height: 600, dark: false)])
    }

    private func write(_ view: NSView, to file: URL) throws {
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: file)
    }

    /// A light page with a white card, in pixels.
    private static func screen(size: NSSize, scale: CGFloat) -> CGImage? {
        let width = Int(size.width * scale), height = Int(size.height * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        // CoreGraphics has its origin at the bottom left: the card's top is 60 pt from the top.
        context.fill(CGRect(x: 80 * scale, y: (size.height - 180) * scale, width: 240 * scale, height: 120 * scale))
        return context.makeImage()
    }
}
