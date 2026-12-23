import AppKit
import SwiftUI
import XCTest
@testable import MacPocketApp
import MacPocketCore
@testable import MacPocketScreenshot

/// Images of the annotation editor with each new tool and of the preview card's actions, light and dark at 1x. Opt-in
/// (`MACPOCKET_RENDER_DIR`).
@MainActor
final class ScreenshotEditorRenderTests: XCTestCase {
    private func variants(_ width: CGFloat, _ height: CGFloat) -> [PageRenderHarness.Variant] {
        [PageRenderHarness.Variant(name: "light", width: width, height: height, dark: false, scale: 1),
         PageRenderHarness.Variant(name: "dark", width: width, height: height, dark: true, scale: 1)]
    }

    func testEditorRenders() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        let marked = try editor(tool: .rectangle)
        marked.add(.rectangle(CGRect(x: 180, y: 130, width: 620, height: 210), color: .red, width: marked.strokeWidth))
        try await PageRenderHarness.capture(ScreenshotEditorView(model: marked), name: "screenshot-editor-rectangle", into: directory,
                                            variants: variants(1_000, 640))

        let cropping = try editor(tool: .crop)
        cropping.selectCrop(from: CGPoint(x: 200, y: 120), to: CGPoint(x: 1_000, y: 620))
        try await PageRenderHarness.capture(ScreenshotEditorView(model: cropping), name: "screenshot-editor-crop", into: directory,
                                            variants: variants(1_000, 640))
        try await PageRenderHarness.capture(ScreenshotEditorView(model: cropping), name: "screenshot-editor-smallest", into: directory,
                                            variants: variants(760, 520))
    }

    func testCardRenders() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        let model = QuickAccessModel(capture: try capture(), service: .shared)
        let card = QuickAccessCardView(model: model, hovering: true).frame(width: 236, height: 168).padding(16)
        try await PageRenderHarness.capture(card, name: "screenshot-card", into: directory, variants: variants(268, 200))
        let white = QuickAccessModel(capture: try capture(windowMargin: false), service: .shared)
        let whiteCard = QuickAccessCardView(model: white, hovering: true).frame(width: 236, height: 168).padding(16)
        try await PageRenderHarness.capture(whiteCard, name: "screenshot-card-white", into: directory, variants: variants(268, 200))
    }

    private func editor(tool: EditorTool) throws -> ScreenshotEditorModel {
        let model = ScreenshotEditorModel(capture: try capture(), service: .shared) { _ in }
        model.tool = tool
        return model
    }

    /// A capture-like picture: a light window with text on a coloured desktop, or only the window without a margin.
    private func capture(windowMargin: Bool = true) throws -> ScreenshotCapture {
        let width = 1_280, height = 800
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.20, green: 0.42, blue: 0.75, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(srgbRed: 0.97, green: 0.97, blue: 0.97, alpha: 1))
        context.fill(windowMargin ? CGRect(x: 120, y: 80, width: 1_040, height: 640) : CGRect(x: 0, y: 0, width: width, height: height))
        let previous = NSGraphicsContext.current
        defer { NSGraphicsContext.current = previous }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (index, line) in ["Quarterly report", "Orders shipped: 1,284", "Average delivery: 2.4 days", "Returns: 3.1%"].enumerated() {
            (line as NSString).draw(at: NSPoint(x: 200, y: 590 - index * 90),
                                    withAttributes: [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black])
        }
        return ScreenshotCapture(image: try XCTUnwrap(context.makeImage()), scale: 1, fileURL: nil, date: Date(timeIntervalSince1970: 100), mode: .area)
    }
}
