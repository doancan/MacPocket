import ApplicationServices
import CoreGraphics

/// The focused window of the frontmost app, moved and resized through the Accessibility API.
/// Frames are in Accessibility coordinates (top-left origin of the primary display, y down).
public struct FocusedWindow {
    public let element: AXUIElement
    public let processID: pid_t

    /// Seconds an Accessibility call may wait for a busy app.
    public static let messagingTimeout: Float = 0.5

    /// nil without Accessibility access, or when the front app has no focused window (e.g. Finder's desktop).
    public static func current() -> FocusedWindow? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, messagingTimeout)
        guard let app = element(system, kAXFocusedApplicationAttribute),
              let window = element(app, kAXFocusedWindowAttribute) else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        return FocusedWindow(element: window, processID: pid)
    }

    public init(element: AXUIElement, processID: pid_t) {
        self.element = element
        self.processID = processID
    }

    /// An app's ordinary windows, front to back; minimized windows, sheets and panels are skipped.
    public static func windows(of processID: pid_t) -> [FocusedWindow] {
        let app = AXUIElementCreateApplication(processID)
        // An unresponsive (or paused) app would otherwise block the caller for the ~6 s default.
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let list = value as? [AXUIElement] else { return [] }
        return list.filter { window in
            var subrole: CFTypeRef?, minimized: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &subrole)
            AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized)
            return (subrole as? String) == (kAXStandardWindowSubrole as String) && (minimized as? Bool) != true
        }
        .map { FocusedWindow(element: $0, processID: processID) }
    }

    public var title: String {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &value)
        return value as? String ?? ""
    }

    public var frame: CGRect? {
        guard let position = Self.value(element, kAXPositionAttribute), let size = Self.value(element, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &point), AXValueGetValue(size, .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
    }

    /// Size, then position, then size again: apps that clamp a size to the current screen accept the full
    /// size only after the window has moved. Returns false when the app refuses the change; one that moves the window
    /// and only keeps its size (a window of fixed size refuses every other) has taken it.
    @discardableResult
    public func setFrame(_ frame: CGRect) -> Bool {
        // With enhanced user interface on (VoiceOver, some assistive apps), an app animates each change and the
        // second size lands on an in-between frame. It is switched off for the move and back on after.
        let application = AXUIElementCreateApplication(processID)
        let enhanced = Self.enhancedUserInterface(application)
        if enhanced { AXUIElementSetAttributeValue(application, Self.enhancedUserInterfaceAttribute as CFString, kCFBooleanFalse) }
        defer { if enhanced { AXUIElementSetAttributeValue(application, Self.enhancedUserInterfaceAttribute as CFString, kCFBooleanTrue) } }
        return Self.apply(frame) { AXUIElementSetAttributeValue(element, $0 as CFString, $1) }
    }

    /// `set` writes one attribute of the window.
    static func apply(_ frame: CGRect, set: (String, AXValue) -> AXError) -> Bool {
        var size = frame.size, origin = frame.origin
        guard let sizeValue = AXValueCreate(.cgSize, &size), let originValue = AXValueCreate(.cgPoint, &origin) else { return false }
        _ = set(kAXSizeAttribute, sizeValue)
        let moved = set(kAXPositionAttribute, originValue)
        _ = set(kAXSizeAttribute, sizeValue)
        return moved == .success
    }

    private static let enhancedUserInterfaceAttribute = "AXEnhancedUserInterface"

    private static func enhancedUserInterface(_ application: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, enhancedUserInterfaceAttribute as CFString, &value) == .success else { return false }
        return (value as? Bool) == true
    }

    /// Same window (AX elements are compared by identity, not by pointer).
    public func isSame(as other: FocusedWindow) -> Bool { CFEqual(element, other.element) }

    private static func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, attribute as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private static func value(_ parent: AXUIElement, _ attribute: String) -> AXValue? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, attribute as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXValue.self)
    }
}
