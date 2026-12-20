import MacPocketHomebrew

extension HomebrewModel {
    /// The app's Homebrew tab state.
    static let shared = HomebrewModel(measure: ToolchainModel.measureFolder, busy: { markHomebrewBusy($0) }, autoUpdater: .shared,
                                      passwords: HomebrewPasswordPrompter.shared, popularLoader: .live)
}

extension HomebrewAutoUpdater {
    /// The app's unattended updater. Notifications need a real app bundle, so `swift run` builds post none.
    static let shared = HomebrewAutoUpdater(notify: { record in
        guard PocketAlertNotifier.isAvailable else { return }
        HomebrewAutoUpdater.postNotification(record)
    }, busy: { markHomebrewBusy($0) })
}

/// Holds the quit guard and the update cue while a Homebrew change runs.
@MainActor
private func markHomebrewBusy(_ running: Bool) {
    if running { PocketOperationState.shared.begin(.homebrew) } else { PocketOperationState.shared.end(.homebrew) }
}
