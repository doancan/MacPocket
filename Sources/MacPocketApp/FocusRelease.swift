import AppKit

/// Ends text editing when the user clicks outside the field being edited, as people expect from a Mac app.
/// SwiftUI keeps a text field first responder until another focusable control takes over, so clicking an empty
/// part of a page left the caret blinking and arrow keys going to the field.
///
/// One local monitor for the app's lifetime; it only reads the click and never consumes it. Panels (the command
/// bar, the clipboard panel, the window switcher) are left alone: their search field is meant to keep focus.
@MainActor
enum FocusRelease {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            release(for: event)
            return event
        }
    }

    static func release(for event: NSEvent) {
        guard let window = event.window, !(window is NSPanel),
              let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
              let frame = window.contentView?.superview else { return }
        // hitTest takes a point in the receiver's superview space; the frame view's space is the window's.
        let hit = frame.hitTest(frame.convert(event.locationInWindow, from: nil))
        guard !isTextInput(hit) else { return }
        window.makeFirstResponder(nil)
    }

    /// The click lands in a text field or text view (or inside one), so editing continues there.
    static func isTextInput(_ view: NSView?) -> Bool {
        var current = view
        while let view = current {
            if view is NSTextView { return true }
            if let field = view as? NSTextField, field.isEditable { return true }
            current = view.superview
        }
        return false
    }
}
