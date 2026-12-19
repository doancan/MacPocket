import AppKit
import XCTest
@testable import MacPocketApp

/// The clipboard side of pasting an expansion, on a private pasteboard: no key is ever sent here.
@MainActor
final class TextSnippetClipboardTests: XCTestCase {
    private var pasteboard: NSPasteboard!
    private var clipboard: TextSnippetClipboard!

    override func setUp() async throws {
        // `withUniqueName()` names come from the clock, so test processes started together by `swift test --parallel`
        // could share one pasteboard and read each other's text; a UUID name is private to this test.
        pasteboard = NSPasteboard(name: .init("MacPocketTests.TextSnippetClipboard.\(UUID().uuidString)"))
        clipboard = TextSnippetClipboard(pasteboard: pasteboard)
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
    }

    private let custom = NSPasteboard.PasteboardType("com.example.private-data")

    private func copyTwoItems() {
        pasteboard.clearContents()
        let first = NSPasteboardItem()
        first.setString("Çiçek İstanbul", forType: .string)
        first.setData(Data([1, 2, 3]), forType: custom)
        let second = NSPasteboardItem()
        second.setString("https://example.com", forType: .URL)
        pasteboard.writeObjects([first, second])
    }

    func testEveryItemAndTypeComesBackAfterTheExpansion() throws {
        copyTwoItems()
        let snapshot = try XCTUnwrap(clipboard.snapshot())
        let written = try XCTUnwrap(clipboard.writeExpansion("Saygılarımla,\nAyşe"))
        XCTAssertEqual(pasteboard.string(forType: .string), "Saygılarımla,\nAyşe")
        XCTAssertEqual(clipboard.restore(snapshot, ifChangeCountIs: written), .restored)
        let items = try XCTUnwrap(pasteboard.pasteboardItems)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].string(forType: .string), "Çiçek İstanbul")
        XCTAssertEqual(items[0].data(forType: custom), Data([1, 2, 3]))
        XCTAssertEqual(items[1].string(forType: .URL), "https://example.com")
        XCTAssertTrue(items.allSatisfy { $0.types.contains(TextSnippetClipboard.transientType) },
                      "histories skip the restore; the content was recorded when it was copied")
    }

    func testTheExpansionIsMarkedForClipboardHistories() throws {
        _ = try XCTUnwrap(clipboard.writeExpansion("x"))
        let types = try XCTUnwrap(pasteboard.types)
        XCTAssertTrue(types.contains(TextSnippetClipboard.transientType))
        XCTAssertTrue(types.contains(TextSnippetClipboard.concealedType))
    }

    func testSomethingCopiedAfterThePasteIsKept() throws {
        copyTwoItems()
        let snapshot = try XCTUnwrap(clipboard.snapshot())
        let written = try XCTUnwrap(clipboard.writeExpansion("x"))
        pasteboard.clearContents()
        pasteboard.setString("copied meanwhile", forType: .string)
        XCTAssertNotEqual(pasteboard.changeCount, written)
        XCTAssertEqual(clipboard.restore(snapshot, ifChangeCountIs: written), .keptNewerContent)
        XCTAssertEqual(pasteboard.string(forType: .string), "copied meanwhile")
    }

    func testAnEmptyClipboardIsRestoredEmpty() throws {
        pasteboard.clearContents()
        let snapshot = try XCTUnwrap(clipboard.snapshot())
        let written = try XCTUnwrap(clipboard.writeExpansion("x"))
        XCTAssertEqual(clipboard.restore(snapshot, ifChangeCountIs: written), .restored)
        XCTAssertTrue(pasteboard.pasteboardItems?.isEmpty ?? true)
    }

    func testAConcealedPasswordIsNotCopied() {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString("hunter2", forType: .string)
        item.setData(Data(), forType: TextSnippetClipboard.concealedType)
        pasteboard.writeObjects([item])
        XCTAssertNil(clipboard.snapshot(), "writing it back would defeat its source app's clearing")
    }
}
