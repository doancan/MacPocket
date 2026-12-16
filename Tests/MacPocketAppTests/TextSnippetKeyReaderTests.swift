import Carbon.HIToolbox
import CoreGraphics
import MacPocketCore
import XCTest
@testable import MacPocketApp

/// Reads key presses with the US layout's key data, which every Mac has, so dead keys behave the same everywhere.
@MainActor
final class TextSnippetKeyReaderTests: XCTestCase {
    private func usLayout() throws -> KeyLayoutData {
        let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout.US"] as CFDictionary
        let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] ?? []
        let source = try XCTUnwrap(sources.first, "the US layout is installed on every Mac")
        let property = try XCTUnwrap(TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData))
        return KeyLayoutData(data: Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue())
    }

    private func reader() throws -> TextSnippetKeyReader {
        var reader = TextSnippetKeyReader()
        reader.layout = try usLayout()
        return reader
    }

    func testADeadKeyComposesWithTheNextKeyAndKeepsTheBuffer() throws {
        var reader = try reader()
        let matcher = TextSnippetMatcher(snippets: [TextSnippet(trigger: ";café", expansion: "x")])
        var buffer = TypingBuffer(capacity: matcher.longestTrigger)
        for (key, text) in [(kVK_ANSI_Semicolon, ";"), (kVK_ANSI_C, "c"), (kVK_ANSI_A, "a"), (kVK_ANSI_F, "f")] {
            XCTAssertNil(buffer.handle(reader.read(keyCode: Int64(key), flags: [], eventText: text), matcher: matcher))
        }
        // ⌥E is the acute dead key on the US layout: nothing appears yet.
        XCTAssertEqual(reader.read(keyCode: Int64(kVK_ANSI_E), flags: .maskAlternate, eventText: ""), .text(""))
        // The event carries "e"; the field shows "é".
        let input = reader.read(keyCode: Int64(kVK_ANSI_E), flags: [], eventText: "e")
        XCTAssertEqual(input, .text("é"))
        XCTAssertEqual(buffer.handle(input, matcher: matcher)?.triggerLength, 5)
    }

    func testBackspaceAfterADeadKeyOnlyCancelsTheAccent() throws {
        var reader = try reader()
        _ = reader.read(keyCode: Int64(kVK_ANSI_E), flags: .maskAlternate, eventText: "")
        XCTAssertEqual(reader.read(keyCode: Int64(kVK_Delete), flags: [], eventText: "\u{8}"), .text(""))
        XCTAssertEqual(reader.read(keyCode: Int64(kVK_Delete), flags: [], eventText: "\u{8}"), .backspace)
        XCTAssertEqual(reader.read(keyCode: Int64(kVK_ANSI_E), flags: [], eventText: "e"), .text("e"), "no accent left pending")
    }

    func testNavigationShortcutsAndWordDeleteAreBoundaries() throws {
        var reader = try reader()
        XCTAssertEqual(reader.read(keyCode: Int64(kVK_LeftArrow), flags: [], eventText: "\u{F702}"), .boundary)
        XCTAssertEqual(reader.read(keyCode: Int64(kVK_Return), flags: [], eventText: "\r"), .boundary)
        XCTAssertEqual(reader.read(keyCode: Int64(kVK_ANSI_V), flags: .maskCommand, eventText: "v"), .boundary)
        XCTAssertEqual(reader.read(keyCode: Int64(kVK_Delete), flags: .maskAlternate, eventText: "\u{8}"), .boundary)
        XCTAssertEqual(reader.read(keyCode: Int64(kVK_ANSI_2), flags: .maskAlternate, eventText: "™"), .text("™"),
                       "⌥ alone types characters (on a Turkish layout ⌥Q is @)")
    }

    func testWithoutKeyDataAnEmptyKeyAndTheNextOneAreBoundaries() {
        var reader = TextSnippetKeyReader()
        reader.layout = nil
        XCTAssertEqual(reader.read(keyCode: Int64(kVK_ANSI_E), flags: .maskAlternate, eventText: ""), .boundary)
        XCTAssertEqual(reader.read(keyCode: Int64(kVK_ANSI_E), flags: [], eventText: "e"), .boundary)
        XCTAssertEqual(reader.read(keyCode: Int64(kVK_ANSI_E), flags: [], eventText: "e"), .text("e"))
    }
}
