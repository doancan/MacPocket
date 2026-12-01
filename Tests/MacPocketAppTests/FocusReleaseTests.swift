import AppKit
import XCTest
@testable import MacPocketApp

@MainActor final class FocusReleaseTests: XCTestCase {
    func testClicksInsideAnEditableFieldKeepEditing() {
        let container = NSView(), field = NSTextField(string: "query")
        container.addSubview(field)
        XCTAssertTrue(FocusRelease.isTextInput(field))
        XCTAssertTrue(FocusRelease.isTextInput(NSTextView()))
    }

    func testClicksOnLabelsAndEmptySpaceEndEditing() {
        XCTAssertFalse(FocusRelease.isTextInput(NSTextField(labelWithString: "label")))
        XCTAssertFalse(FocusRelease.isTextInput(NSView()))
        XCTAssertFalse(FocusRelease.isTextInput(nil))
    }

    /// Regression: clicking an empty part of a window left the field editing.
    func testClickOutsideTheFieldResignsTheFieldEditor() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let field = NSTextField(frame: NSRect(x: 10, y: 150, width: 200, height: 24))
        window.contentView?.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        XCTAssertTrue((window.firstResponder as? NSTextView)?.isFieldEditor == true)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 150, y: 40), modifierFlags: [], timestamp: 0,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        FocusRelease.release(for: event)
        XCTAssertFalse(window.firstResponder is NSTextView, "editing must end after a click on empty space")
        window.close()
    }
}
