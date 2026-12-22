import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
import MacPocketScreenshot

/// Writes images of the Screenshot page's Desktop tidy group, light and dark, for review. Opt-in
/// (`MACPOCKET_RENDER_DIR`); the Desktop is not read.
@MainActor
final class DesktopTidyRenderTests: XCTestCase {
    func testDesktopTidyGroupRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let service = ScreenshotService.shared
        let saved = service.settings
        addTeardownBlock { service.settings = saved }
        let tidy = DesktopTidyService.shared
        let moves = (0..<12).map { DesktopTidyMove(from: URL(fileURLWithPath: "/tmp/a\($0).png"), to: URL(fileURLWithPath: "/tmp/b\($0).png")) }
        let variants = [PageRenderHarness.Variant(name: "light", width: 760, height: 420, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 760, height: 420, dark: true)]
        let states: [(String, Bool, DesktopTidyAction, DesktopTidyService.Due, DesktopTidyService.LastRun?, String?)] = [
            ("off", false, .moveToFolder, .off, nil, nil),
            ("on-folder", true, .moveToFolder, .counted(4), .init(date: Date().addingTimeInterval(-3_600), moves: moves), nil),
            ("on-trash-error", true, .moveToTrash, .counted(0), nil, "“Ekran Resmi 2026-12-01 10.00.00.png” taşınamadı: dosya listelendikten sonra değişti"),
            ("on-unreadable", true, .moveToFolder, .unreadable("İşlem izni yok."), nil, nil),
        ]
        for (name, on, action, due, lastRun, message) in states {
            service.settings.tidyDesktop = on
            service.settings.tidyAction = action
            tidy.showForRendering(due: due, lastRun: lastRun, message: message)
            try PageRenderHarness.render(DesktopTidyGroup(service: service).padding(20), name: "desktop-tidy-\(name)",
                                         into: directory, variants: variants)
        }
    }
}
