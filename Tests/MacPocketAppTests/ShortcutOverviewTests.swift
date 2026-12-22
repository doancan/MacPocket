import SwiftUI
import XCTest
@testable import MacPocketApp
import MacPocketCore

@MainActor
final class ShortcutOverviewTests: XCTestCase {
    private let shared = KeyCombo(keyCode: 9, modifiers: [.command, .shift])
    private let spotlight = KeyCombo(keyCode: 49, modifiers: .command)

    private func entry(_ owner: PocketShortcutOwner, _ combo: KeyCombo, registered: Bool = true) -> PocketShortcutRegistry.Entry {
        .init(owner: owner, combo: combo, registered: registered)
    }

    func testRowsAreGroupedByToolAndSayWhyAShortcutCannotWork() throws {
        let groups = PocketShortcutOverview.groups(entries: [
            entry(.clipboard, shared),
            entry(.shelf, shared),
            entry(.commandBar, spotlight),
            entry(.screenshot(.window), KeyCombo(keyCode: 21, modifiers: [.control, .option])),
            entry(.screenshot(.area), KeyCombo(keyCode: 20, modifiers: [.control, .option])),
            entry(.recorder, KeyCombo(keyCode: 15, modifiers: [.control, .option]), registered: false),
        ], system: SystemShortcuts.enabled(in: nil))

        XCTAssertEqual(groups.map(\.title), groups.map(\.title).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        let clipboard = try XCTUnwrap(groups.first { $0.destination == .tool(.clipboard) }?.rows.first)
        XCTAssertNotNil(clipboard.problem)
        XCTAssertTrue(try XCTUnwrap(clipboard.problem).contains(PocketShortcutOwner.shelf.title))
        let commandBar = try XCTUnwrap(groups.first { $0.destination == .tool(.commandBar) }?.rows.first)
        XCTAssertTrue(try XCTUnwrap(commandBar.problem).contains("Spotlight"))
        let recorder = try XCTUnwrap(groups.first { $0.destination == .tool(.recorder) }?.rows.first)
        XCTAssertNotNil(recorder.problem)
        // A tool's shortcuts keep the order of the tool's own list, area before window.
        let screenshot = try XCTUnwrap(groups.first { $0.destination == .tool(.screenshot) })
        XCTAssertEqual(screenshot.rows.map(\.id), ["screenshot.area", "screenshot.window"])
        XCTAssertNil(screenshot.rows[0].problem)
    }

    func testARefusedShortcutDoesNotMakeTheOneThatWorksLookShared() {
        let groups = PocketShortcutOverview.groups(entries: [entry(.clipboard, shared), entry(.shelf, shared, registered: false)],
                                                   system: [])
        let clipboard = groups.first { $0.destination == .tool(.clipboard) }?.rows.first
        XCTAssertNil(clipboard?.problem)
    }

    func testTheRegistryFollowsRegistrationsAndReplacesASetByPrefix() {
        let registry = PocketShortcutRegistry()
        registry.record(.clipboard, combo: shared, registered: true)
        registry.record(.windowSwitcher(index: 0), combo: spotlight, registered: true)
        registry.record(.windowSwitcher(index: 1), combo: shared, registered: true)
        registry.replace(prefix: PocketShortcutOwner.windowSwitcherPrefix, with: [entry(.windowSwitcher(index: 0), spotlight, registered: false)])
        XCTAssertEqual(Set(registry.entries.keys), ["clipboard", "window-switcher.0"])
        XCTAssertEqual(registry.entries["window-switcher.0"]?.registered, false)
        registry.remove("clipboard")
        XCTAssertNil(registry.entries["clipboard"])
    }

    func testMenuShortcutsAndPageShortcutsNeverShareKeys() {
        let menu = PocketMenuShortcut.allCases.map(\.keyboardShortcut.displayName)
        let pages = PocketPage.allCases.compactMap(\.menuShortcutKey).map { "⌘" + String($0) }
        let all = menu + pages + ["⌘,"]
        XCTAssertEqual(Set(all).count, all.count, "\(all)")
    }
}

/// Writes images of Settings › Kısayollar with a few shortcuts, one shared and one that clashes with Spotlight, in
/// both appearances. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class ShortcutSettingsRenderTests: XCTestCase {
    func testShortcutSettingsRenderInLightAndDark() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let registry = PocketShortcutRegistry.shared
        let saved = registry.entries
        addTeardownBlock { @MainActor in registry.replace(prefix: "", with: Array(saved.values)) }
        registry.replace(prefix: "", with: [])
        let shared = KeyCombo(keyCode: 9, modifiers: [.command, .shift])
        registry.record(.clipboard, combo: shared, registered: true)
        registry.record(.shelf, combo: shared, registered: true)
        registry.record(.commandBar, combo: KeyCombo(keyCode: 49, modifiers: .command), registered: true)
        registry.record(.screenshot(.area), combo: KeyCombo(keyCode: 20, modifiers: [.control, .option]), registered: true)
        registry.record(.screenshot(.window), combo: KeyCombo(keyCode: 21, modifiers: [.control, .option]), registered: true)
        registry.record(.windowLayout(.leftHalf), combo: KeyCombo(keyCode: 123, modifiers: [.control, .option]), registered: true)
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        try PageRenderHarness.render(PocketShortcutSettings(model: model), name: "settings-shortcuts", into: directory,
                                     variants: [.init(name: "light", width: 760, height: 1_100, dark: false),
                                                .init(name: "dark", width: 760, height: 1_100, dark: true)])
    }
}
