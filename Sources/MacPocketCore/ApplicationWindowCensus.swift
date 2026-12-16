@preconcurrency import ApplicationServices
import Foundation

/// Counts one app's windows for `LastWindowQuitRules`: Accessibility for the windows on this Space (minimized and
/// hidden ones included), WindowServer and Space membership for the ones elsewhere. Needs Accessibility; reads
/// only, sends nothing to the app.
public enum ApplicationWindowCensus {
    private static let messagingTimeout: Float = 0.3
    private static let windowLimit = 200

    /// nil when the windows cannot be counted (no permission, the app does not answer, Space information missing).
    public static func count(processID: Int32) async -> ApplicationWindowCount? {
        guard processID > 0, AXIsProcessTrusted(), let listed = accessibilityWindows(processID: processID) else { return nil }
        let server = (WindowCatalog.serverWindows()[processID] ?? []).map { (id: $0.id, onScreen: $0.onScreen) }
        guard let offscreen = LastWindowQuitRules.unlistedOffscreen(server, listed: listed.windowIDs) else { return nil }
        let spaces = offscreen.isEmpty ? WindowSpaceSnapshot() : await WindowSpaceProvider.shared.snapshot(windowIDs: offscreen)
        guard let elsewhere = LastWindowQuitRules.windowsElsewhere(offscreen: offscreen, spaces: spaces) else { return nil }
        return ApplicationWindowCount(listed: listed.counted, standard: listed.standard, elsewhere: elsewhere)
    }

    private static func accessibilityWindows(processID: Int32) -> (counted: Int, standard: Int, windowIDs: Set<UInt32>)? {
        let application = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(application, messagingTimeout)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value)
        if status == .noValue { return (0, 0, []) }
        guard status == .success, let windows = value as? [AXUIElement], windows.count <= windowLimit else { return nil }
        var counted = 0
        var standard = 0
        var ids = Set<UInt32>()
        for window in windows {
            AXUIElementSetMessagingTimeout(window, messagingTimeout)
            var role: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &role) == .success, let role = role as? String else { return nil }
            var subrole: CFTypeRef?
            _ = AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &subrole)
            if LastWindowQuitRules.counts(role: role, subrole: subrole as? String) { counted += 1 }
            if LastWindowQuitRules.isStandard(role: role, subrole: subrole as? String) { standard += 1 }
            if let id = WindowCatalog.windowID(of: window) { ids.insert(id) }
        }
        return (counted, standard, ids)
    }
}

public extension ApplicationWindowCensus {
    /// The process's launch time, also for apps AppKit reports none for.
    static func launchDate(processID: Int32, applicationDate: Date?) -> Date? {
        CatalogWindowIdentity.processLaunchDate(pid: processID, applicationDate: applicationDate)
    }
}
