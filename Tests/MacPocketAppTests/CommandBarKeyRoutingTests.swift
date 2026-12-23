import AppKit
import XCTest
@testable import MacPocketApp

@MainActor final class CommandBarKeyRoutingTests: XCTestCase {
    private func window() -> NSWindow { NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true) }

    func testKeysFromAssistiveInputWithoutAWindowReachTheKeyPanel() {
        let panel = window()
        // Accessibility Keyboard / Switch Control post events with no window; Return and Esc must still work.
        XCTAssertTrue(CommandBarPanelController.targetsPanel(eventWindow: nil, keyWindow: panel, panel: panel))
    }

    func testKeysForAnotherWindowAreLeftAlone() {
        let panel = window(), other = window()
        XCTAssertFalse(CommandBarPanelController.targetsPanel(eventWindow: other, keyWindow: panel, panel: panel))
        XCTAssertFalse(CommandBarPanelController.targetsPanel(eventWindow: nil, keyWindow: other, panel: panel))
        XCTAssertFalse(CommandBarPanelController.targetsPanel(eventWindow: nil, keyWindow: nil, panel: nil))
    }

    func testKeysTypedIntoThePanelAreHandled() {
        let panel = window()
        XCTAssertTrue(CommandBarPanelController.targetsPanel(eventWindow: panel, keyWindow: nil, panel: panel))
    }

    func testReturnRunsTheRowAndItsModifiersChooseHow() {
        let command = CommandBarPanelController.command
        XCTAssertEqual(command(36, []), .run(.standard))
        XCTAssertEqual(command(76, []), .run(.standard), "keypad Enter")
        XCTAssertEqual(command(36, .option), .run(.plainText))
        XCTAssertEqual(command(36, .command), .run(.reveal))
        XCTAssertEqual(command(36, [.capsLock, .numericPad]), .run(.standard), "Caps Lock and keypad flags are not modifiers")
        XCTAssertEqual(command(36, .shift), .run(.standard), "other modifiers run the row as before")
        XCTAssertEqual(command(36, [.command, .option]), .run(.standard))
    }

    func testCommandDigitsRunTheNthResult() {
        let command = CommandBarPanelController.command
        XCTAssertEqual(command(18, .command), .runResult(0), "⌘1")
        XCTAssertEqual(command(25, .command), .runResult(8), "⌘9")
        XCTAssertNil(command(29, .command), "⌘0 is not a result")
        XCTAssertNil(command(18, []), "a plain 1 is typed into the search")
        XCTAssertNil(command(18, [.command, .shift]))
        XCTAssertNil(command(0, .command), "⌘A stays with the search field")
    }

    func testArrowsAndEscape() {
        let command = CommandBarPanelController.command
        XCTAssertEqual(command(125, []), .move(1))
        XCTAssertEqual(command(126, []), .move(-1))
        XCTAssertEqual(command(53, []), .close)
    }

    /// ⌥↩ and ⌘↩ are named only on the rows where they do something of their own.
    func testTheFooterNamesTheKeysOfTheSelectedRow() {
        let hint = CommandBarView.keyHint
        XCTAssertEqual(hint(.clipboard(UUID()), true), "↩ yapıştır · ⌥↩ düz metin · ⌘1–9 hızlı seç · esc kapat")
        XCTAssertEqual(hint(.clipboard(UUID()), false), "↩ yapıştır · ⌘1–9 hızlı seç · esc kapat", "an image has no plain text")
        XCTAssertEqual(hint(.application(URL(fileURLWithPath: "/Applications/Safari.app")), false), "↩ aç · ⌘↩ Finder’da göster · ⌘1–9 hızlı seç · esc kapat")
        XCTAssertEqual(hint(.tool("clipboard"), false), "↑↓ gezin · ↩ çalıştır · ⌘1–9 hızlı seç · esc kapat")
        XCTAssertEqual(hint(nil, false), "esc kapat")
    }

    /// A clipboard row is searched by its whole text, a credential's too; neither that nor the masked title is spoken.
    func testVoiceOverHearsNothingOfACredential() {
        let row = CommandBarService.Entry(search: .init(id: "clipboard:1", title: "Token · ghp_…9f3e", keywords: "ghp_wholeSecret", kind: .clipboard),
                                          symbol: "key", target: .clipboard(UUID()), spokenTitle: "Token")
        XCTAssertTrue(row.spoken.hasPrefix("Token, "))
        XCTAssertFalse(row.spoken.contains("wholeSecret") || row.spoken.contains("9f3e"))
    }
}
