import Foundation

/// Keeps the window catalog warm between sessions so the switcher opens with current windows, and tracks
/// whether that warm list belongs to the current Space/display environment. A list scanned before an
/// environment change is not trusted for choosing on release.
///
/// Scans while the switcher is closed run at three moments only: when the module starts, shortly after another
/// application comes to the front, and once a few seconds after the environment settles (a Space, display,
/// window or wake change). There is no periodic scan. See ADR 0032.
@MainActor
final class SwitcherCatalogWarmer {
    /// The minimum time between two scans started by applications coming to the front.
    private static let activationInterval: TimeInterval = 5
    /// How long the environment must stay unchanged before the closed switcher rescans: a Space swipe or an app
    /// opening several windows settles into one scan instead of one per notification.
    static let settleDelay: Duration = .seconds(3)

    private let refresh: @MainActor () async -> Void
    private let sleep: @MainActor (Duration) async throws -> Void
    private var lastActivationWarm = Date.distantPast
    private var environment = UUID()
    private var preparedEnvironment: UUID?
    private var task: Task<Void, Never>?
    private var taskID: UUID?

    init(refresh: @escaping @MainActor () async -> Void,
         sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.refresh = refresh
        self.sleep = sleep
    }

    var isWarming: Bool { task != nil }
    /// Whether the latest finished scan belongs to the current environment.
    var isPreparedForCurrentEnvironment: Bool { preparedEnvironment == environment }

    /// Scans after `delay` unless the environment changes first; `isIdle` (module running, no open session) is
    /// checked before and after the scan. A newer call replaces a pending one.
    func schedule(delay: Duration = .zero, isIdle: @escaping @MainActor () -> Bool) {
        cancel()
        let id = UUID(), environment = environment
        taskID = id
        // Background work. A session opening meanwhile joins the model's in-flight scan, which raises its priority.
        task = Task(priority: .utility) { [weak self, sleep] in
            if delay > .zero { try? await sleep(delay) }
            guard let self else { return }
            defer { if taskID == id { task = nil; taskID = nil } }
            guard !Task.isCancelled, isIdle(), environment == self.environment else { return }
            await refresh()
            guard !Task.isCancelled, isIdle(), environment == self.environment else { return }
            preparedEnvironment = environment
        }
    }

    /// Schedules a scan when an application comes to the front, at most once per `activationInterval`.
    func scheduleAfterActivation(isIdle: @escaping @MainActor () -> Bool) {
        guard Date().timeIntervalSince(lastActivationWarm) > Self.activationInterval else { return }
        lastActivationWarm = Date()
        schedule(delay: .milliseconds(400), isIdle: isIdle)
    }

    /// Schedules one scan `settleDelay` after the latest environment change, so the next opening finds a list
    /// that is already current. Each further change restarts the wait.
    func scheduleAfterEnvironmentChange(isIdle: @escaping @MainActor () -> Bool) {
        schedule(delay: Self.settleDelay, isIdle: isIdle)
    }

    /// Waits for the scheduled scan, if any, to finish or give up.
    func waitForScheduledScan() async { await task?.value }

    func cancel() {
        task?.cancel()
        task = nil
        taskID = nil
    }

    /// Records that a session's scan finished in the current environment; a pending background scan would only
    /// repeat it.
    func markPrepared() {
        preparedEnvironment = environment
        cancel()
    }

    /// A Space, display or window-lifecycle change: the warm list is stale and the next activation may scan at once.
    func environmentChanged() {
        environment = UUID()
        lastActivationWarm = .distantPast
        cancel()
    }

    /// The module stopped: nothing is warm any more.
    func stop() {
        cancel()
        environment = UUID()
        preparedEnvironment = nil
    }
}
