import Foundation
import MacPocketCore

/// The app services the Task Manager and the forgotten-process guard talk to. This module cannot import the app
/// target, so the app passes them in (`ProcessesHost.app` in MacPocketApp).
@MainActor
package struct ProcessesHost {
    /// Whether system notifications work in this build: only a packaged app has them.
    package var notificationsAvailable: @MainActor () -> Bool
    /// Asks for notification permission; whether notifications are allowed.
    package var requestNotificationAuthorization: @MainActor () async -> Bool

    package init(notificationsAvailable: @escaping @MainActor () -> Bool,
                 requestNotificationAuthorization: @escaping @MainActor () async -> Bool) {
        self.notificationsAvailable = notificationsAvailable
        self.requestNotificationAuthorization = requestNotificationAuthorization
    }
}

/// The live process list the Task Manager shows and acts on. The app's model samples it; the page reads it through
/// this protocol because the module cannot name the app's model.
@MainActor
package protocol ProcessListSource: AnyObject {
    var system: SystemSnapshot? { get }
    var processes: [ProcessEntry] { get }
    var otherUserProcesses: [ProcessEntry] { get }
    var appPIDs: Set<Int32> { get }
    var paused: Bool { get }
    var error: String? { get }
    var lastUpdate: Date? { get }
    var unreadableCount: Int { get }
    var terminatingPID: Int32? { get }
    func refresh(includeProcesses: Bool?) async
    func terminate(_ entry: ProcessEntry, force: Bool) async -> String?
}
