import MacPocketProcesses

extension LongCommandNotifier {
    /// The app's notifier, following the setting from launch on.
    static let shared = LongCommandNotifier(watcher: .shared,
                                            authorized: { await LongCommandNotifier.notificationsAuthorized(host: .app) })
}
