import Foundation

/// Keeps the window catalog warm between sessions so the switcher opens with current windows, and tracks
/// whether that warm list belongs to the current Space/display environment. A list scanned before an
/// environment change is not trusted for choosing on release.
@MainActor
final class SwitcherCatalogWarmer {
    /// The minimum time between two scans started by applications coming to the front.
    private static let activationInterval: TimeInterval = 5

    private let refresh: @MainActor () async -> Void
    private var lastActivationWarm = Date.distantPast
    private var environment = UUID()
    private var preparedEnvironment: UUID?
    private var task: Task<Void, Never>?
    private var taskID: UUID?

    init(refresh: @escaping @MainActor () async -> Void) {
        self.refresh = refresh
    }

    var isWarming: Bool { task != nil }
    /// Whether the latest finished scan belongs to the current environment.
    var isPreparedForCurrentEnvironment: Bool { preparedEnvironment == environment }

    /// Scans after `delay` unless the environment changes first; `isIdle` (module running, no open session) is
    /// checked before and after the scan.
    func schedule(delay: Duration = .zero, isIdle: @escaping @MainActor () -> Bool) {
        cancel()
        let id = UUID(), environment = environment
        taskID = id
        task = Task { [weak self] in
            try? await Task.sleep(for: delay)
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

    func cancel() {
        task?.cancel()
        task = nil
        taskID = nil
    }

    /// Records that a session's scan finished in the current environment.
    func markPrepared() { preparedEnvironment = environment }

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
