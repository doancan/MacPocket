import MacPocketCore
import XCTest
@testable import MacPocketApp
@testable import MacPocketHomebrew
@testable import MacPocketProcesses

/// The app's own records of this Mac stay out of Reset, export and import; their keys are listed in Core by name.
@MainActor
final class SettingsLocalStateTests: XCTestCase {
    func testTheAppsLocalStateKeysAreListed() {
        let keys = [
            WhatsNewModel.Key.card, WhatsNewModel.Key.lastSeenBuild, WhatsNewModel.Key.lastSeenVersion,
            WhatsNewModel.Key.relaunchedByUpdate, ForgottenHistoryEntry.storageKey, HomebrewModel.doctorKey,
            AreaMapModel.lastSizesKey, MaintenanceModel.lastRunKey, MicrophoneMuteService.restoreMarkerKey,
            MousePointerService.restoreMarkerKey, RemovedFeatureRecovery.focusPendingKey,
            ConnectionWatchService.logKey, LANScannerModel.knownKey,
        ]
        for key in keys {
            XCTAssertTrue(SettingsTransfer.localStateKeys.contains(key), key)
            XCTAssertFalse(SettingsTransfer.isTransferable(key), key)
        }
    }
}
