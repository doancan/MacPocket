import XCTest
@testable import MacPocketCore
@testable import MacPocketWindowSwitcher
import MacPocketTestSupport

extension SettingsTransferPolicy {
    /// Only the switcher's validators, so these tests check what the switcher adds to settings transfer.
    static let switcher = SettingsTransferPolicy(localStateKeys: [],validators: WindowSwitcherSettingsTransfer.validators)
}

/// An imported shortcut list, action bindings or exception list either loads as the switcher would load it or the
/// whole import changes nothing.
final class WindowSwitcherSettingsTransferTests: XCTestCase {
    private func defaults() -> (UserDefaults,String) {
        let store = temporaryDefaultsStore()
        return (store.defaults,store.suiteName)
    }
    private func rejectWithoutChanges(_ data: Data) throws {
        let (d,name) = defaults()
        d.set("dark",forKey: "MacPocket.appearance")
        d.set(false,forKey: "switcher.globalEnabled")
        d.set(["en"],forKey: "AppleLanguages")
        let original = d.persistentDomain(forName: name)!
        XCTAssertThrowsError(try SettingsTransfer.importAndApply(data,to: d,domain: name,policy: .switcher))
        XCTAssertTrue(NSDictionary(dictionary: original).isEqual(to: d.persistentDomain(forName: name)!))
    }
    func testOnlyTheShortcutsActionsAndExceptionsAreValidated() {
        XCTAssertEqual(Set(WindowSwitcherSettingsTransfer.validators.keys),[SwitcherShortcutStore.key,SwitcherActionBindings.key,SwitcherExceptionStore.key])
    }
    func testAllNineShortcutsActionsAndConditionalExceptionsRoundTripWithoutReencoding() throws {
        let codes: [UInt16] = [48,50,49,122,120,99,118,96,97]
        var shortcuts = codes.map { SwitcherShortcut(keyCode: $0,modifiers: .option) }
        shortcuts[0].releaseBehavior = .search
        shortcuts[0].filter.minimized = .atEnd
        shortcuts[0].filter.separateTabs = true
        shortcuts[0].presentation.showBadges = false
        shortcuts[0].presentation.style = .titles
        var bindings = SwitcherActionBinding.defaults
        bindings[4].keyCode = 7
        let rules = [SwitcherExceptionRule(target: .bundlePrefix,value: "org.example.",visibility: .titleContains,titlePatterns: ["Draft","[Sensitive]"],shortcuts: .fullscreen)]
        let shortcutData = try JSONEncoder().encode(shortcuts),bindingData = try JSONEncoder().encode(bindings),ruleData = try JSONEncoder().encode(rules)
        let data = try SettingsTransfer.exportData(from: [SwitcherShortcutStore.key: shortcutData,SwitcherActionBindings.key: bindingData,
            SwitcherExceptionStore.key: ruleData,"switcher.gestureFingers": 4,"switcher.gestureAxis": "vertical","switcher.gestureHaptics": true,
            SwitcherCursorPolicy.key: "differentDisplay","switcher.future": ["value": "keep"]],policy: .switcher)
        let (d,name) = defaults()
        try SettingsTransfer.importAndApply(data,to: d,domain: name,policy: .switcher)
        XCTAssertEqual(d.data(forKey: SwitcherShortcutStore.key),shortcutData)
        XCTAssertEqual(d.data(forKey: SwitcherActionBindings.key),bindingData)
        XCTAssertEqual(d.data(forKey: SwitcherExceptionStore.key),ruleData)
        XCTAssertEqual(SwitcherShortcutStore.load(d),shortcuts)
        XCTAssertEqual(SwitcherActionBindings.load(d),bindings)
        XCTAssertEqual(SwitcherExceptionStore.load(d).rules,rules)
        XCTAssertEqual(SwitcherGestureOptions.load(d),.init(fingers: 4,axis: .vertical,haptics: true))
        XCTAssertEqual(SwitcherCursorPolicy.load(d),.differentDisplay)
        XCTAssertEqual(d.dictionary(forKey: "switcher.future")?["value"] as? String,"keep")
    }
    func testMalformedShortcutJSONIsNotImportedAsAnOpaqueSuccessfulSetting() throws {
        let data = try SettingsTransfer.exportData(from: [SwitcherShortcutStore.key: Data("not json".utf8),"MacPocket.appearance": "light"],policy: .switcher)
        try rejectWithoutChanges(data)
    }
    func testDuplicateMissingShortcutIDsAndTooManyShortcutsAreRejected() throws {
        try rejectWithoutChanges(SettingsTransfer.exportData(from: [SwitcherShortcutStore.key: Data(#"[{"keyCode":48,"modifiers":2}]"#.utf8)],policy: .switcher))
        let first = SwitcherShortcut.defaultOptionTab
        var second = first
        second.keyCode = SwitcherKeys.grave
        for list in [[first,second],Array(repeating: first,count: 10),[]] {
            let data = try SettingsTransfer.exportData(from: [SwitcherShortcutStore.key: JSONEncoder().encode(list)],policy: .switcher)
            try rejectWithoutChanges(data)
        }
    }
    func testConflictingActionBindingsPreserveExistingSettings() throws {
        var bindings = SwitcherActionBinding.defaults
        bindings.append(bindings[0])
        try rejectWithoutChanges(SettingsTransfer.exportData(from: [SwitcherActionBindings.key: JSONEncoder().encode(bindings)],policy: .switcher))
        let partial = [SwitcherActionBinding(action: .close,keyCode: 46,modifiers: .command)]
        try rejectWithoutChanges(SettingsTransfer.exportData(from: [SwitcherActionBindings.key: JSONEncoder().encode(partial)],policy: .switcher))
    }
    func testInvalidExceptionRuleCannotReplaceExistingSettings() throws {
        let rule = SwitcherExceptionRule(target: .applicationPath,value: "relative.app",visibility: .alwaysHide)
        try rejectWithoutChanges(SettingsTransfer.exportData(from: [SwitcherExceptionStore.key: JSONEncoder().encode([rule])],policy: .switcher))
    }
}
