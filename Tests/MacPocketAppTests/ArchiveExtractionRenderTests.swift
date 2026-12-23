import AppKit
@testable import MacPocketApp
@testable import MacPocketCore
import XCTest

/// Images of the extraction's panel and alerts (opt-in: `MACPOCKET_RENDER_DIR`, see `PageRenderHarness`).
@MainActor
final class ArchiveExtractionRenderTests: XCTestCase {
    func testRenderPanelAndAlerts() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        let archive = URL(fileURLWithPath: "/Tatil Fotoğrafları 2026.part1.rar")
        let statuses: [(String, ArchiveExtractionStatus)] = [
            ("panel", .init(archive: archive, position: 2, count: 5,
                            progress: .init(writtenBytes: 1_240_000_000, totalBytes: 3_080_000_000))),
            ("panel-reading", .init(archive: archive, position: 1, count: 1)),
        ]
        for dark in [false, true] {
            let suffix = dark ? "-dark" : "-light"
            for (name, status) in statuses {
                let model = ArchiveProgressModel()
                model.status = status
                try write(LiveArchiveExtractionInterface.makePanel(model), dark: dark, to: directory.appendingPathComponent(name + suffix + ".png"))
            }
            let failures: [(String, [ArchiveExtractionService.Failure])] = [
                ("alert-password", [.init(name: archive.lastPathComponent, error: .passwordProtected)]),
                ("alert-several", [.init(name: "a.rar", error: .damaged), .init(name: "film.part1.rar", error: .missingVolume("film.part3.rar"))]),
            ]
            for (name, failure) in failures {
                let alert = LiveArchiveExtractionInterface.makeAlert(failure)
                alert.layout()
                try write(alert.window, dark: dark, to: directory.appendingPathComponent(name + suffix + ".png"))
            }
        }
    }

    /// The whole window with its title bar, drawn off screen.
    private func write(_ window: NSWindow, dark: Bool, to file: URL) throws {
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let view = try XCTUnwrap(window.contentView?.superview)
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: file)
    }
}
