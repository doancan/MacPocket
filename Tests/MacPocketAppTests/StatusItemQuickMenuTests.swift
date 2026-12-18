import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// The right-click menu of a Stats Bar item.
@MainActor final class StatusItemQuickMenuTests: XCTestCase {
    private func english() throws -> [String: String] {
        let table = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/en.lproj/Localizable.strings")
        return try XCTUnwrap(NSDictionary(contentsOf: table) as? [String: String])
    }

    func testAModuleItemOffersPauseAndCustomizingThatModule() {
        let entries = StatusItemQuickMenu.entries(for: MenuBarModule.cpu.rawValue, available: [], paused: false)
        XCTAssertEqual(entries, [.openMainWindow, .settings, .separator, .pauseMonitoring, .customize(.cpu), .separator, .quit])
    }

    func testAPausedItemOffersResume() {
        let entries = StatusItemQuickMenu.entries(for: "grouped", available: [.commandBar, .shelf], paused: true)
        XCTAssertEqual(entries, [.openMainWindow, .settings, .commandBar, .shelf, .separator, .resumeMonitoring, .customize(nil),
                                 .separator, .quit])
    }

    func testWindowSizePresetsAreOfferedOnlyWithWindowLayoutAndPresets() {
        let presets = [WindowSizePreset(width: 1_280, height: 800), WindowSizePreset(width: 1_440, height: 900)]
        let offered = StatusItemQuickMenu.entries(for: "grouped", available: [.windowLayout], paused: false, sizePresets: presets)
        XCTAssertEqual(offered, [.openMainWindow, .settings, .windowSizes(presets), .separator, .pauseMonitoring, .customize(nil),
                                 .separator, .quit])
        XCTAssertFalse(StatusItemQuickMenu.entries(for: "grouped", available: [], paused: false, sizePresets: presets)
            .contains(.windowSizes(presets)), "Window Layout is off")
        XCTAssertEqual(StatusItemQuickMenu.entries(for: "grouped", available: [.windowLayout], paused: false, sizePresets: []),
                       StatusItemQuickMenu.entries(for: "grouped", available: [], paused: false), "no presets, no submenu")
    }

    func testEveryTitleHasAnEnglishTranslation() throws {
        let english = try english()
        let entries: [StatusItemQuickMenu.Entry] = [.openMainWindow, .settings, .commandBar, .shelf, .pauseMonitoring, .resumeMonitoring,
                                                    .customize(.cpu), .windowSizes([]), .quit]
        for entry in entries {
            let key = try XCTUnwrap(entry.title?.key, "\(entry)")
            XCTAssertNotNil(english[key], key)
        }
        XCTAssertEqual(english[try XCTUnwrap(StatusItemQuickMenu.Entry.quit.title?.key)], "Quit MacPocket")
    }
}
