import MacPocketProcesses

extension ProcessFinishWatcher {
    /// The app's watcher, shared by Task Manager and the long-command notices.
    static let shared = ProcessFinishWatcher(allowed: { await ProcessFinishWatcher.notificationsAllowed(host: .app) })
}
