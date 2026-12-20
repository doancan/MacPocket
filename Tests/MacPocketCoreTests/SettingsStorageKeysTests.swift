import Foundation
import MacPocketCore
import XCTest
import MacPocketTestSupport

/// Settings listeners reload only when a key in `storageKeys` changes. A key `load` reads but the list misses would
/// make that setting stop applying live, so every read of each `load` is checked against its list.
final class SettingsStorageKeysTests: XCTestCase {
    /// The check relies on every typed getter the loads use going through `object(forKey:)`.
    func testEveryGetterIsRecorded() throws {
        let defaults = try recordingDefaults()
        _ = defaults.string(forKey: "string")
        _ = defaults.bool(forKey: "bool")
        _ = defaults.integer(forKey: "integer")
        _ = defaults.data(forKey: "data")
        _ = defaults.array(forKey: "array")
        XCTAssertEqual(defaults.keysRead, ["string", "bool", "integer", "data", "array"])
    }

    func testMenuBarPreferences() throws {
        let defaults = try recordingDefaults()
        _ = MenuBarPreferences.load(from: defaults) // migrates the schema once
        var preferences = MenuBarPreferences()
        preferences.enabled = Set(MenuBarModule.allCases)
        preferences.save(to: defaults)
        assertReads(defaults, within: MenuBarPreferences.storageKeys) { _ = MenuBarPreferences.load(from: defaults) }
    }

    func testSwitcherStores() throws {
        let defaults = try recordingDefaults()
        assertReads(defaults, within: SwitcherShortcutStore.storageKeys) { _ = SwitcherShortcutStore.load(defaults) }
        assertReads(defaults, within: SwitcherGestureOptions.storageKeys) { _ = SwitcherGestureOptions.load(defaults) }
        assertReads(defaults, within: SwitcherExceptionStore.storageKeys) { _ = SwitcherExceptionStore.load(defaults) }
        defaults.set(Data("unreadable".utf8), forKey: SwitcherExceptionStore.key)
        assertReads(defaults, within: SwitcherExceptionStore.storageKeys) { _ = SwitcherExceptionStore.load(defaults) }
        assertReads(defaults, within: [SwitcherActionBindings.key]) { _ = SwitcherActionBindings.load(defaults) }
        assertReads(defaults, within: [DockPreviewSettings.storageKey]) { _ = DockPreviewSettings.load(from: defaults) }
    }
}
