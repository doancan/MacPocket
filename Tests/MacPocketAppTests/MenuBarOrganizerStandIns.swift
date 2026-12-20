import CoreGraphics
import MacPocketCore
@testable import MacPocketMenuBarOrganizer

// The organizer's system edges for page renders: the restriction applies at once, timers never fire, and the
// shortcut and the event poster do nothing. The recording fakes live in MacPocketMenuBarOrganizerTests.

@MainActor final class InertMenuBarVisibility: MenuBarVisibilityClient {
    private(set) var isActive = false
    var isAvailable: Bool { true }
    func apply(allowing bundleIDs: Set<String>, completion: @escaping (String?) -> Void) {
        isActive = true
        completion(nil)
    }
    func release() { isActive = false }
}

@MainActor final class InertMenuBarWork: MenuBarScheduledWork {
    func cancel() {}
}

@MainActor final class InertMenuBarHotKey: MenuBarHotKeyRegistering {
    func register(_ combo: KeyCombo) -> Bool { true }
    func unregister() {}
}

@MainActor final class InertMenuBarEventPoster: MenuBarEventPosting {
    var pointerLocation: CGPoint? { nil }
    func post(_ event: MenuBarDragEvent) -> Bool { false }
    func movePointer(to point: CGPoint) {}
    func displayBounds(containing point: CGPoint) -> CGRect? { nil }
}

/// What the next scan returns; a render can change it between scans.
final class MenuBarScanResults: @unchecked Sendable {
    // Written only by the test on the main actor before the scan that reads it.
    var items: [ManagedMenuBarItem] = []
    var unanswered: Set<pid_t> = []
}
