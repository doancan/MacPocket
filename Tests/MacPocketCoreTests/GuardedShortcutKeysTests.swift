import XCTest
@testable import MacPocketCore

final class GuardedShortcutKeysTests: XCTestCase {
    private struct MapLayout: KeyboardLayout {
        let codes: [Character: UInt16]
        func keyCode(typing character: Character) -> UInt16? { codes[character] }
    }

    func testQwertyKeepsTheAnsiKeys() {
        let keys = GuardedShortcutKeys(layout: MapLayout(codes: ["q": 12, "w": 13]))
        XCTAssertEqual(keys, .ansi)
        XCTAssertEqual(keys.shortcut(forKeyCode: 12), .quit)
        XCTAssertEqual(keys.shortcut(forKeyCode: 13), .closeWindow)
    }

    func testTurkishFGuardsTheKeysThatTypeQAndWNotFAndG() {
        // Turkish-F: key 12 types f, key 13 types g; q is on key 15 and w on key 46.
        let keys = GuardedShortcutKeys(layout: MapLayout(codes: ["f": 12, "g": 13, "q": 15, "w": 46]))
        XCTAssertEqual(keys.shortcut(forKeyCode: 15), .quit)
        XCTAssertEqual(keys.shortcut(forKeyCode: 46), .closeWindow)
        XCTAssertNil(keys.shortcut(forKeyCode: 12), "⌘F must not be guarded")
        XCTAssertNil(keys.shortcut(forKeyCode: 13), "⌘G must not be guarded")
    }

    func testAzertyGuardsTheKeysThatTypeQAndW() {
        // AZERTY: key 12 types a, key 13 types z; q is on key 0 and w on key 6.
        let keys = GuardedShortcutKeys(layout: MapLayout(codes: ["a": 12, "z": 13, "q": 0, "w": 6]))
        XCTAssertEqual(keys.keyCode(for: .quit), 0)
        XCTAssertEqual(keys.keyCode(for: .closeWindow), 6)
        XCTAssertNil(keys.shortcut(forKeyCode: 12), "⌘A must not be guarded")
        XCTAssertNil(keys.shortcut(forKeyCode: 13), "⌘Z must not be guarded")
    }

    func testLayoutWithoutLatinLettersFallsBackToAnsiPerShortcut() {
        XCTAssertEqual(GuardedShortcutKeys(layout: MapLayout(codes: [:])), .ansi)
        let onlyQ = GuardedShortcutKeys(layout: MapLayout(codes: ["q": 0]))
        XCTAssertEqual(onlyQ.quit, 0)
        XCTAssertEqual(onlyQ.closeWindow, 13)
    }
}
