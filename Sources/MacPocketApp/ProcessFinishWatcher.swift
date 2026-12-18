import Dispatch
import Foundation
import MacPocketCore
import UserNotifications

/// "Notify When Finished" in Task Manager: watches one process for its exit (a kernel process-exit event, so it
/// costs nothing while it waits) and posts a notification. The exit status of a process MacPocket didn't start
/// can't be read, so the notice says it finished, never that it succeeded or failed.
@MainActor
final class ProcessFinishWatcher {
    static let shared = ProcessFinishWatcher()

    /// Why a watch could not start; nil from `watch` means it is armed (or the process already ended and was announced).
    enum Refusal: Equatable {
        case notificationsOff
        case processGone
    }

    private var sources: [ProcessIdentity: DispatchSourceProcess] = [:]
    private let isRunning: (ProcessIdentity) -> Bool
    private let now: () -> Date
    private let allowed: () async -> Bool
    private let post: (_ title: String, _ body: String, _ identifier: String) -> Void

    init(isRunning: @escaping (ProcessIdentity) -> Bool = ProcessMonitor.isRunning,
         now: @escaping () -> Date = Date.init,
         allowed: @escaping () async -> Bool = ProcessFinishWatcher.notificationsAllowed,
         post: @escaping (_ title: String, _ body: String, _ identifier: String) -> Void = ProcessFinishWatcher.postNotification) {
        self.isRunning = isRunning
        self.now = now
        self.allowed = allowed
        self.post = post
    }

    func isWatching(_ entry: ProcessEntry) -> Bool { sources[entry.identity] != nil }

    func stopWatching(_ entry: ProcessEntry) {
        sources.removeValue(forKey: entry.identity)?.cancel()
    }

    /// - Parameter name: what the notice calls the process; the automatic mode says "swift build", not "swift".
    func watch(_ entry: ProcessEntry, name: String? = nil) async -> Refusal? {
        guard await allowed() else { return .notificationsOff }
        let name = name ?? entry.name
        let identity = entry.identity
        guard sources[identity] == nil else { return nil }
        let source = DispatchSource.makeProcessSource(identifier: identity.pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.finished(identity, name: name) }
        }
        sources[identity] = source
        source.resume()
        // Checked after arming, so an exit in between is not missed, and a PID that changed hands is not watched.
        guard isRunning(identity) else {
            sources.removeValue(forKey: identity)?.cancel()
            return .processGone
        }
        return nil
    }

    private func finished(_ identity: ProcessIdentity, name: String) {
        guard let source = sources.removeValue(forKey: identity) else { return }
        source.cancel()
        let started = Date(timeIntervalSince1970: Double(identity.startSeconds) + Double(identity.startMicroseconds) / 1_000_000)
        let notice = ProcessFinishNotice(name: name, runningFor: now().timeIntervalSince(started))
        post(notice.title, notice.body, "MacPocket.processFinished.\(identity.pid).\(identity.startSeconds)")
    }

    static func notificationsAllowed() async -> Bool {
        guard PocketAlertNotifier.isAvailable else { return false }
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: return true
        case .notDetermined: return await PocketAlertNotifier.requestAuthorization()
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
