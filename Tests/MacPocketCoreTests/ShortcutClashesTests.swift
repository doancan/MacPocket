import XCTest
@testable import MacPocketCore

final class ShortcutClashesTests: XCTestCase {
    private let spotlight = KeyCombo(keyCode: 49, modifiers: .command)

    private func entry(enabled: Bool, keyCode: Int, mask: Int) -> [String: Any] {
        ["enabled": NSNumber(value: enabled), "value": ["parameters": [NSNumber(value: 65535), NSNumber(value: keyCode), NSNumber(value: mask)], "type": "standard"]]
    }

    func testDefaultsCountWhenTheDictionaryIsMissing() {
        let enabled = SystemShortcuts.enabled(in: nil)
        XCTAssertTrue(enabled.contains(.init(id: 64, combo: spotlight)))
        XCTAssertTrue(enabled.contains(.init(id: 28, combo: KeyCombo(keyCode: 20, modifiers: [.command, .shift]))))
    }

    func testEntriesReplaceDefaultsAndOffEntriesAreLeftOut() {
        let stored: [String: Any] = [
            // Spotlight moved to ⌃⌥Space.
            "64": entry(enabled: true, keyCode: 49, mask: (1 << 18) | (1 << 19)),
            // ⇧⌘3 switched off.
            "28": entry(enabled: false, keyCode: 20, mask: (1 << 17) | (1 << 20)),
            // Mission Control on ⌃↑.
            "32": entry(enabled: true, keyCode: 126, mask: 1 << 18),
        ]
        let enabled = SystemShortcuts.enabled(in: stored)
        XCTAssertTrue(enabled.contains(.init(id: 64, combo: KeyCombo(keyCode: 49, modifiers: [.control, .option]))))
        XCTAssertFalse(enabled.contains { $0.id == 28 })
        XCTAssertTrue(enabled.contains(.init(id: 32, combo: KeyCombo(keyCode: 126, modifiers: .control))))
    }

    func testAnEntryWithoutAKeyClearsItsDefault() {
        let stored: [String: Any] = ["64": entry(enabled: true, keyCode: 65535, mask: 0)]
        XCTAssertFalse(SystemShortcuts.enabled(in: stored).contains { $0.id == 64 })
    }

    func testSharedKeysAreReportedBeforeAMacOSClash() {
        let shared = KeyCombo(keyCode: 9, modifiers: [.command, .shift])
        let clashes = ShortcutClashes.find([("clipboard", shared), ("shelf", shared), ("command-bar", spotlight),
                                            ("screen-grab.text", KeyCombo(keyCode: 17, modifiers: [.control, .option]))],
                                           system: SystemShortcuts.enabled(in: nil))
        XCTAssertEqual(clashes["clipboard"], .sharedWith(["shelf"]))
        XCTAssertEqual(clashes["shelf"], .sharedWith(["clipboard"]))
        XCTAssertEqual(clashes["command-bar"], .system(64))
        XCTAssertNil(clashes["screen-grab.text"])
    }
}
