import Foundation
import MacPocketCore
import Synchronization
import XCTest

/// Settings listeners reload only when a key in `storageKeys` changes. A key `load` reads but the list misses would
/// make that setting stop applying live, so every read of each `load` is checked against its list.
final class SettingsStorageKeysTests: XCTestCase {
    /// Records the keys read through it. The typed getters (`string`, `bool`, `data`…) go through `object(forKey:)`.
    private final class RecordingDefaults: UserDefaults, @unchecked Sendable {
        // Written and read on the test's thread only; `UserDefaults` itself is not final, hence unchecked.
        private let reads = Mutex<Set<String>>([])
        var keysRead: Set<String> { reads.withLock { $0 } }
        func reset() { reads.withLock { $0 = [] } }
        override func object(forKey defaultName: String) -> Any? {
            reads.withLock { _ = $0.insert(defaultName) }
            return super.object(forKey: defaultName)
        }
    }

    private var suites: [String] = []

    private func recordingDefaults() throws -> RecordingDefaults {
        let name = "MacPocket.storageKeys.\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(RecordingDefaults(suiteName: name))
    }

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        suites = []
        super.tearDown()
    }

    private func assertReads(_ defaults: RecordingDefaults, within keys: [String], _ load: () -> Void,
                             file: StaticString = #filePath, line: UInt = #line) {
        defaults.reset()
        load()
        XCTAssertFalse(defaults.keysRead.isEmpty, "the recording saw no reads", file: file, line: line)
        XCTAssertEqual(defaults.keysRead.subtracting(keys), [], file: file, line: line)
    }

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

    func testMenuBarOrganizerSettings() throws {
        let defaults = try recordingDefaults()
        assertReads(defaults, within: MenuBarOrganizerSettings.storageKeys) { _ = MenuBarOrganizerSettings.load(from: defaults, ownBundleID: nil) }
        MenuBarOrganizerSettings().save(to: defaults)
        assertReads(defaults, within: MenuBarOrganizerSettings.storageKeys) { _ = MenuBarOrganizerSettings.load(from: defaults, ownBundleID: nil) }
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
