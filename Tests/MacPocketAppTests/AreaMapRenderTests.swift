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
        // A blank band (a view that failed to draw) is one flat colour; real content has text and shapes.
        // The bands are 100 points tall: a Retina bitmap has twice the pixels per point, so the boundary is in
        // pixels only after scaling (the empty state's first content starts about 63 pt down).
        let headerHeight = 100 * max(1, bitmap.pixelsWide / Int(host.bounds.width))
        XCTAssertGreaterThan(distinctColors(in: bitmap, rows: 0..<headerHeight), 8, "\(name): the header rows are blank")
        XCTAssertGreaterThan(distinctColors(in: bitmap, rows: headerHeight..<bitmap.pixelsHigh), 8, "\(name): the content is blank")
        if let directory = ProcessInfo.processInfo.environment["MACPOCKET_RENDER_DIR"],
           let png = bitmap.representation(using: .png, properties: [:]) {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
        }
    }

    private func distinctColors(in bitmap: NSBitmapImageRep, rows: Range<Int>) -> Int {
        var seen = Set<UInt32>()
        for y in stride(from: rows.lowerBound, to: min(rows.upperBound, bitmap.pixelsHigh), by: 3) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 3) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert(UInt32(color.redComponent * 255) << 16 | UInt32(color.greenComponent * 255) << 8 | UInt32(color.blueComponent * 255))
            }
        }
        return seen.count
    }

    func testEveryStateRendersOffScreen() async throws {
        // Liquid Glass does not draw into an offscreen bitmap (it renders as a blank band), so the tab bar is
        // rendered in its plain style here.
        let glassKey = "MacPocket.liquidGlass"
        let previous = UserDefaults.standard.object(forKey: glassKey)
        UserDefaults.standard.set(false, forKey: glassKey)
        addTeardownBlock {
            if let previous { UserDefaults.standard.set(previous, forKey: glassKey) } else { UserDefaults.standard.removeObject(forKey: glassKey) }
        }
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
