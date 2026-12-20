import Foundation
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
import MacPocketTestSupport

final class ClipboardPasteStackTests: XCTestCase {
    private let first = UUID(), second = UUID(), third = UUID()

    func testItemsComeOutInTheOrderTheyWereCopied() {
        var stack = ClipboardPasteStack()
        [first, second, third].forEach { stack.add($0) }
        XCTAssertEqual(stack.nextPosition, 1)
        XCTAssertEqual(stack.total, 3)
        XCTAssertEqual(stack.takeNext { _ in true }, first)
        XCTAssertEqual(stack.nextPosition, 2)
        XCTAssertEqual(stack.takeNext { _ in true }, second)
        XCTAssertEqual(stack.takeNext { _ in true }, third)
        XCTAssertNil(stack.nextPosition)
        XCTAssertTrue(stack.isFinished)
        XCTAssertNil(stack.takeNext { _ in true })
    }

    func testItemsGoneFromTheHistoryArePassedOver() {
        var stack = ClipboardPasteStack()
        [first, second, third].forEach { stack.add($0) }
        XCTAssertEqual(stack.takeNext { $0 != self.first }, second)
        XCTAssertEqual(stack.nextPosition, 3)
    }

    func testTheSameItemCopiedTwiceIsPastedTwice() {
        var stack = ClipboardPasteStack()
        [first, second, first].forEach { stack.add($0) }
        XCTAssertEqual([stack.takeNext { _ in true }, stack.takeNext { _ in true }, stack.takeNext { _ in true }], [first, second, first])
    }

    func testAnItemWhosePasteFailedIsNextAgain() {
        var stack = ClipboardPasteStack()
        [first, second].forEach { stack.add($0) }
        XCTAssertEqual(stack.takeNext { _ in true }, first)
        stack.returnLast()
        XCTAssertEqual(stack.nextPosition, 1)
        XCTAssertEqual(stack.takeNext { _ in true }, first)
    }

    func testAnEmptyStackIsNotFinished() {
        let stack = ClipboardPasteStack()
        XCTAssertFalse(stack.isFinished)
        XCTAssertNil(stack.nextPosition)
    }

    func testTheShortcutStartsPastesThenEnds() {
        XCTAssertEqual(ClipboardPasteStack.shortcutStep(nil), .start)
        var stack = ClipboardPasteStack()
        XCTAssertEqual(ClipboardPasteStack.shortcutStep(stack), .end)
        stack.add(first)
        XCTAssertEqual(ClipboardPasteStack.shortcutStep(stack), .pasteNext)
        _ = stack.takeNext { _ in true }
        XCTAssertEqual(ClipboardPasteStack.shortcutStep(stack), .end)
    }

    func testTheStackShortcutIsOffUntilChosenAndSurvivesALoad() throws {
        XCTAssertNil(ClipboardSettings().pasteStackShortcut)
        let old = try JSONEncoder().encode(ClipboardSettings())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: old) as? [String: Any])
        object["pasteStackShortcut"] = nil
        let decoded = try JSONDecoder().decode(ClipboardSettings.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.pasteStackShortcut)

        var settings = ClipboardSettings()
        settings.pasteStackShortcut = KeyCombo(keyCode: 9, modifiers: [.control, .option])
        let defaults = temporaryDefaults()
        settings.save(to: defaults)
        XCTAssertEqual(ClipboardSettings.load(from: defaults).pasteStackShortcut, settings.pasteStackShortcut)
    }

    func testAShortcutWithoutCommandControlOrOptionIsDropped() throws {
        var settings = ClipboardSettings()
        settings.pasteStackShortcut = KeyCombo(keyCode: 9, modifiers: [.shift])
        let decoded = try JSONDecoder().decode(ClipboardSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertNil(decoded.pasteStackShortcut)
    }
}
