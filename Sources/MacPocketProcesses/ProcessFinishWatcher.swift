import Foundation
import MacPocketCore
import UserNotifications

/// "Notify When Finished" in Task Manager: watches one process for its exit (a kernel process-exit event, so it
/// costs nothing while it waits) and posts a notification. The exit status of a process MacPocket didn't start
/// can't be read, so the notice says it finished, never that it succeeded or failed.
@MainActor
package final class ProcessFinishWatcher {
    /// Why a watch could not start; nil from `watch` means it is armed (or the process already ended and was announced).
    enum Refusal: Equatable {
        case notificationsOff
        case processGone
    }

    private let observer: any ProcessExitObserving
    private let now: () -> Date
    private let allowed: () async -> Bool
    private let post: (_ title: String, _ body: String, _ identifier: String) -> Void

    package init(observer: any ProcessExitObserving = ProcessExitObserver(),
                 now: @escaping () -> Date = Date.init,
                 allowed: @escaping () async -> Bool,
                 post: @escaping (_ title: String, _ body: String, _ identifier: String) -> Void = ProcessFinishWatcher.postNotification) {
        self.observer = observer
        self.now = now
        self.allowed = allowed
        self.post = post
    }

    func isWatching(_ entry: ProcessEntry) -> Bool { observer.isObserving(entry.identity) }

    func stopWatching(_ entry: ProcessEntry) {
        observer.cancel(entry.identity)
    }

    /// - Parameter name: what the notice calls the process; the automatic mode says "swift build", not "swift".
    func watch(_ entry: ProcessEntry, name: String? = nil) async -> Refusal? {
        guard await allowed() else { return .notificationsOff }
        let name = name ?? entry.name
        let identity = entry.identity
        guard !observer.isObserving(identity) else { return nil }
        let armed = observer.observe(identity) { [weak self] in self?.finished(identity, name: name) }
        return armed ? nil : .processGone
    }

    private func finished(_ identity: ProcessIdentity, name: String) {
        let started = Date(timeIntervalSince1970: Double(identity.startSeconds) + Double(identity.startMicroseconds) / 1_000_000)
        let notice = ProcessFinishNotice(name: name, runningFor: now().timeIntervalSince(started))
        post(notice.title, notice.body, "MacPocket.processFinished.\(identity.pid).\(identity.startSeconds)")
    }

    package static func notificationsAllowed(host: ProcessesHost) async -> Bool {
        guard host.notificationsAvailable() else { return false }
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: return true
        case .notDetermined: return await host.requestNotificationAuthorization()
        default: return false
        }
    }

    nonisolated static func postNotification(title: String, body: String, identifier: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }
}

/// The notification's wording: "xcodebuild finished" and how long it ran.
struct ProcessFinishNotice: Equatable {
    let title: String
    let body: String

    init(name: String, runningFor seconds: TimeInterval) {
        title = String(localized: "\(name) bitti")
        let duration = Duration.seconds(max(0, seconds.rounded()))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
        body = String(localized: "\(duration) çalıştı.")
    }
}
