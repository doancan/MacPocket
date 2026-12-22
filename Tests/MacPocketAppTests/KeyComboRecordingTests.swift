import XCTest
import MacPocketCore
import MacPocketUI

final class KeyComboRecordingTests: XCTestCase {
    private func outcome(_ keyCode: UInt16, _ modifiers: KeyCombo.Modifiers, clearing: Bool = false, requiresModifier: Bool = true,
                         current: KeyCombo? = nil, clash: KeyComboClash? = nil) -> KeyComboRecording.Outcome {
        KeyComboRecording.outcome(keyCode: keyCode, modifiers: modifiers, allowsClearing: clearing, requiresModifier: requiresModifier,
                                  current: current, clash: clash)
    }

    private let shiftCommandA = KeyCombo(keyCode: 0, modifiers: [.command, .shift])

    func testPlainLetterIsRejectedAndWarns() {
        let result = outcome(0, [])
        XCTAssertEqual(result, .reject)
        XCTAssertEqual(KeyComboRecording.notice(after: result, requiresModifier: true), .needsModifier)
        XCTAssertEqual(KeyComboRecording.notice(after: outcome(122, [], requiresModifier: false), requiresModifier: false), nil)
    }

    func testValidShortcutIsSavedAndClearsTheWarning() {
        let result = outcome(0, [.command, .shift])
        XCTAssertEqual(result, .accept(shiftCommandA))
        XCTAssertNil(KeyComboRecording.notice(after: result, requiresModifier: true))
    }

    func testEscapeCancelsAndClearsTheWarning() {
        let result = outcome(53, [])
        XCTAssertEqual(result, .cancel)
        XCTAssertNil(KeyComboRecording.notice(after: result, requiresModifier: true))
    }

    func testAnotherMacPocketShortcutIsNotSavedAndNamesItsTool() {
        let result = outcome(0, [.command, .shift], clash: .pocket("Pano Geçmişi’ni aç"))
        XCTAssertEqual(result, .taken(by: "Pano Geçmişi’ni aç"))
        XCTAssertEqual(KeyComboRecording.notice(after: result, requiresModifier: true), .taken(by: "Pano Geçmişi’ni aç"))
    }

    func testAMacOSShortcutIsSavedWithAWarning() {
        let result = outcome(0, [.command, .shift], clash: .system)
        XCTAssertEqual(result, .acceptUsedBySystem(shiftCommandA))
        XCTAssertEqual(KeyComboRecording.notice(after: result, requiresModifier: true), .usedBySystem)
    }

    func testPressingTheShortcutBeingEditedKeepsIt() {
        XCTAssertEqual(outcome(0, [.command, .shift], current: shiftCommandA, clash: .pocket("Ekran görüntüsü: Alan")), .accept(shiftCommandA))
    }

    func testAFreeCombinationIsSaved() {
        XCTAssertEqual(outcome(0, [.command, .shift], current: KeyCombo(keyCode: 1, modifiers: .command)), .accept(shiftCommandA))
    }

    func testKeysMacPocketSendsIgnoreClashes() {
        XCTAssertEqual(outcome(0, [.command, .shift], requiresModifier: false, clash: .pocket("Ekran görüntüsü: Alan")), .accept(shiftCommandA))
    }

    func testModifiersLetGoWithNoKeyHintThatSomethingTookThePress() {
        var held = HeldModifiers()
        XCTAssertFalse(held.change(to: .shift))
        XCTAssertFalse(held.change(to: [.shift, .command]))
        XCTAssertEqual(held.current, [.shift, .command])
        XCTAssertFalse(held.change(to: .command), "letting go of one modifier is not the end of the press")
        XCTAssertTrue(held.change(to: []))
        XCTAssertEqual(held.current, [])
    }

    func testModifiersLetGoAfterAKeyGiveNoHint() {
        var held = HeldModifiers()
        _ = held.change(to: [.shift, .command])
        held.keyArrived()
        XCTAssertFalse(held.change(to: []))
        _ = held.change(to: .command)
        XCTAssertTrue(held.change(to: []), "each new press starts again")
    }

    func testShiftAloneGivesNoHint() {
        var held = HeldModifiers()
        _ = held.change(to: .shift)
        XCTAssertFalse(held.change(to: []), "⇧ alone is typing, not a shortcut")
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
