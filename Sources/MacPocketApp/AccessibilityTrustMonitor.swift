import AppKit
import ApplicationServices
import Combine

/// Follows the Accessibility permission for the tools that install event taps (Quit Guard, trackpad gestures, mouse
/// scrolling, mouse buttons). Granting or revoking it in System Settings happens while MacPocket is in the
/// background, so the permission is checked once a second while any tool watches, and at once when System Settings
/// announces a change or MacPocket becomes active. One timer and one `AXIsProcessTrusted` read per check serve
/// every tool, instead of a timer and a read for each.
///
/// Each check calls every watcher, not only on a change: the tools also re-evaluate state the permission does not
/// cover on the same beat (Secure Event Input, a tap macOS refused earlier).
@MainActor
final class AccessibilityTrustMonitor {
    static let shared = AccessibilityTrustMonitor()
    static let interval: TimeInterval = 1
    /// Posted by the system when the Accessibility list in System Settings changes.
    static let changedNotification = Notification.Name("com.apple.accessibility.api")

    private let readTrust: () -> Bool
    private let center: NotificationCenter
    private let distributedCenter: NotificationCenter
    private let schedulesTimer: Bool
    private var watchers: [Int: @MainActor () -> Void] = [:]
    private var nextID = 0
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    /// The value the running check read, handed to the watchers it calls.
    private var checkedTrust: Bool?

    /// `schedulesTimer: false` leaves the once-a-second check to `check()` calls, for tests.
    init(readTrust: @escaping () -> Bool = { AXIsProcessTrusted() }, center: NotificationCenter = .default,
         distributedCenter: NotificationCenter = DistributedNotificationCenter.default(), schedulesTimer: Bool = true) {
        self.readTrust = readTrust
        self.center = center
        self.distributedCenter = distributedCenter
        self.schedulesTimer = schedulesTimer
    }

    /// Whether MacPocket may observe and post input events. Inside a check, the value that check read.
    func isTrusted() -> Bool { checkedTrust ?? readTrust() }

    /// Whether the permission is being followed, for diagnostics and tests.
    var isWatching: Bool { !watchers.isEmpty }

    /// Calls `check` after each permission check until the returned value is cancelled or released. The checks run
    /// while at least one watcher remains.
    func watch(_ check: @escaping @MainActor () -> Void) -> AnyCancellable {
        nextID += 1
        let id = nextID
        watchers[id] = check
        if watchers.count == 1 { startChecking() }
        return AnyCancellable { [weak self] in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.stopWatching(id) }
            } else {
                Task { @MainActor in self?.stopWatching(id) }
            }
        }
    }

    /// Reads the permission once and calls every watcher.
    func check() {
        guard !watchers.isEmpty, checkedTrust == nil else { return }
        checkedTrust = readTrust()
        defer { checkedTrust = nil }
        for id in watchers.keys.sorted() { watchers[id]?() }
    }

    private func stopWatching(_ id: Int) {
        guard watchers.removeValue(forKey: id) != nil, watchers.isEmpty else { return }
        timer?.invalidate()
        timer = nil
        for observer in observers {
            center.removeObserver(observer)
            distributedCenter.removeObserver(observer)
        }
        observers = []
    }

    private func startChecking() {
        observers.append(distributedCenter.addObserver(forName: Self.changedNotification, object: nil, queue: .main) { [weak self] _ in
            // The notification can arrive before the new value reads back; check a moment later.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { MainActor.assumeIsolated { self?.check() } }
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        })
        guard schedulesTimer else { return }
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
