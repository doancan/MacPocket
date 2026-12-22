import XCTest
import MacPocketCore
import MacPocketUI

final class KeyComboRecordingTests: XCTestCase {
    private func outcome(_ keyCode: UInt16, _ modifiers: KeyCombo.Modifiers, clearing: Bool = false, requiresModifier: Bool = true) -> KeyComboRecording.Outcome {
        KeyComboRecording.outcome(keyCode: keyCode, modifiers: modifiers, allowsClearing: clearing, requiresModifier: requiresModifier)
    }

    func testPlainLetterIsRejectedAndWarns() {
        let result = outcome(0, [])
        XCTAssertEqual(result, .reject)
        XCTAssertTrue(KeyComboRecording.showsWarning(after: result))
    }

    func testValidShortcutIsSavedAndClearsTheWarning() {
        let result = outcome(0, [.command, .shift])
        XCTAssertEqual(result, .accept(KeyCombo(keyCode: 0, modifiers: [.command, .shift])))
        XCTAssertFalse(KeyComboRecording.showsWarning(after: result))
    }

    func testEscapeCancelsAndClearsTheWarning() {
        let result = outcome(53, [])
        XCTAssertEqual(result, .cancel)
        XCTAssertFalse(KeyComboRecording.showsWarning(after: result))
    }

    func testDeleteClearsOnlyWhenAllowedAndUnmodified() {
        XCTAssertEqual(outcome(51, [], clearing: true), .clear)
        XCTAssertEqual(outcome(51, [], clearing: false), .reject)
        XCTAssertEqual(outcome(51, .command, clearing: true), .accept(KeyCombo(keyCode: 51, modifiers: .command)))
    }

    func testMacroStepsAcceptPlainSupportedKeys() {
        XCTAssertEqual(outcome(36, [], requiresModifier: false), .accept(KeyCombo(keyCode: 36, modifiers: [])))
    }
}
