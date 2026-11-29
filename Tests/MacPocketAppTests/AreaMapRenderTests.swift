import AppKit
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
import MacPocketTestSupport

/// Renders the tab off screen in every state, so a layout or runtime failure shows up without a person
/// driving the app. Set `MACPOCKET_RENDER_DIR` to also keep the images.
@MainActor
final class AreaMapRenderTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocket-render-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let canonical = try canonicalFileURL(root)
        for (path, megabytes, byte) in [("Movies/clip.mov", 6.0, UInt8(1)), ("Movies/clip copy.mov", 6.0, 1), ("Documents/report.pdf", 2.0, 2),
                                        ("Documents/Archive/old.zip", 3.0, 3), ("photo.png", 1.5, 4), ("Code/app.swift", 1.2, 5)] {
            let url = canonical.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: byte, count: Int(megabytes * 1_048_576)).write(to: url)
        }
        return canonical
    }

    private func render(_ model: AreaMapModel, name: String) throws {
        let host = NSHostingView(rootView: AreaMapView(model: model).padding(16).frame(width: 1_100, height: 720).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1_100, height: 720), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        XCTAssertGreaterThan(bitmap.pixelsWide, 0, name)
        if let directory = ProcessInfo.processInfo.environment["MACPOCKET_RENDER_DIR"],
           let png = bitmap.representation(using: .png, properties: [:]) {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
        }
    }

    func testEveryStateRendersOffScreen() async throws {
        let defaults = temporaryDefaults()
        let model = AreaMapModel(defaults: defaults)
        try render(model, name: "0-empty")
        model.scan(try fixture())
        await model.waitUntilIdle()
        for mode in AreaMapMode.allCases {
            model.mode = mode
            try render(model, name: "1-\(mode.rawValue)")
        }
        model.mode = .duplicates
        model.selectExtraCopies()
        try render(model, name: "2-selected-duplicates")
        model.mode = .map
        model.toggle(model.tree!.path + "/Movies")
        try render(model, name: "3-selected-map")
        XCTAssertFalse(model.selection.isEmpty)
    }
}
