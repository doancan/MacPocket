import Foundation
import MacPocketAIUsage
import MacPocketCore
import MacPocketHomebrew
import MacPocketProcesses
import MacPocketScreenshot
import MacPocketShared
import MacPocketWindowSwitcher

extension SettingsTransferPolicy {
    /// The app's settings export, import and Reset: each feature names the records it keeps on this Mac and the
    /// values it validates. `SettingsLocalStateTests` holds the keys to the ones earlier builds used.
    @MainActor static let app = SettingsTransferPolicy(
        localStateKeys: Set([
            OnboardingRecord.completedKey, OnboardingRecord.resumeKey,
            WhatsNewModel.Key.card, WhatsNewModel.Key.lastSeenBuild, WhatsNewModel.Key.lastSeenVersion,
            WhatsNewModel.Key.relaunchedByUpdate,
            SpeedTestHistory.storageKey,
            SystemDataAutomationState.key, SystemDataSummary.key, AreaMapModel.lastSizesKey, MaintenanceModel.lastRunKey,
            AwakeResume.recordKey, ConnectionWatchService.logKey, LANScannerModel.knownKey,
            MicrophoneMuteService.restoreMarkerKey, MousePointerService.restoreMarkerKey, RemovedFeatureRecovery.focusPendingKey,
            WindowArrangementStore.storageKey, AppFreezerController.recordKey, AppFreezerController.legacyRecordKey,
            DesktopTidyService.lastRunKey, DesktopTidyService.keptBackKey, NightModeService.nightShiftSnapshotKey,
            ScreenshotService.askFolderKey,
            // Links and payloads the person sent to simulators; both can hold tokens.
            SimulatorPanelModel.recentURLsKey, SimulatorPanelModel.savedPayloadsKey,
        ]).union(HomebrewSettingsTransfer.localStateKeys).union(ProcessesSettingsTransfer.localStateKeys)
            .union(AIUsageSettingsTransfer.localStateKeys),
        validators: WindowSwitcherSettingsTransfer.validators)
}

/// What Settings › Reset and Import do. They cannot be undone, so the API keys of removed accounts go with them.
extension SettingsTransfer {
    @MainActor static func resetApp(_ defaults: UserDefaults = .standard, domain: String = PocketDefaults.domain,
                                    secrets: any AIUsageSecrets = AIUsageKeyStore()) {
        AIUsageSettingsTransfer.replacingSettings(in: defaults, secrets: secrets) {
            reset(defaults, domain: domain, policy: .app)
        }
    }

    @MainActor static func importApp(_ data: Data, to defaults: UserDefaults = .standard, domain: String = PocketDefaults.domain,
                                     secrets: any AIUsageSecrets = AIUsageKeyStore()) throws {
        try AIUsageSettingsTransfer.replacingSettings(in: defaults, secrets: secrets) {
            try importAndApply(data, to: defaults, domain: domain, policy: .app)
        }
    }
}
