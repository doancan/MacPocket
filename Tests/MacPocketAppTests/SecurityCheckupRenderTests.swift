import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of Güvenlik Durumu in its states (a typical Mac, everything needing attention, nothing readable,
/// still loading), light, dark and narrow, for review. Opt-in (`MACPOCKET_RENDER_DIR`). The readings are fixed;
/// nothing on the Mac is read or changed.
@MainActor
final class SecurityCheckupRenderTests: XCTestCase {
    private let variants = [PageRenderHarness.Variant(name: "light", width: 1_000, height: 1_400, dark: false),
                            PageRenderHarness.Variant(name: "dark", width: 1_000, height: 1_400, dark: true),
                            PageRenderHarness.Variant(name: "narrow", width: 720, height: 1_600, dark: false)]

    func testSecurityCheckupStatesRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let now = Date()
        let typical = SecuritySnapshot(fileVault: .on, systemIntegrity: .enabled, gatekeeperEnabled: true,
                                       firewall: FirewallState(enabled: false, stealth: false), updates: UpdateSettings(installsMacOS: true),
                                       xprotect: XProtectInfo(version: "5377", installed: now.addingTimeInterval(-86_400 * 27)),
                                       remote: [.remoteLogin: false, .screenSharing: false, .fileSharing: false, .remoteManagement: false],
                                       timeMachine: TimeMachineState(destinations: []), helper: .enabled, checkedAt: now)
        let worried = SecuritySnapshot(fileVault: .off, systemIntegrity: .custom, gatekeeperEnabled: false,
                                       firewall: FirewallState(enabled: true, stealth: true),
                                       updates: UpdateSettings(installsSecurityResponses: false, installsSecurityData: false),
                                       xprotect: XProtectInfo(version: "5100", installed: now.addingTimeInterval(-86_400 * 90)),
                                       remote: [.remoteLogin: true, .screenSharing: true, .fileSharing: false, .remoteManagement: false],
                                       timeMachine: TimeMachineState(destinations: [TimeMachineDestination(name: "Yedek Diski", isNetwork: false)],
                                                                     automaticBackups: true, lastBackup: now.addingTimeInterval(-86_400 * 12),
                                                                     backupHistoryKnown: true, preferencesRead: true),
                                       helper: .needsApproval, checkedAt: now)
        let unread = SecuritySnapshot(timeMachine: TimeMachineState(destinations: [TimeMachineDestination(name: "NAS", isNetwork: true)]),
                                      checkedAt: now)
        let states: [(String, SecuritySnapshot?)] = [("typical", typical), ("attention", worried), ("unknown", unread), ("loading", nil)]
        for (name, snapshot) in states {
            // The loading state keeps its loader waiting, so the first read never finishes while the image is drawn.
            let model = SecurityCheckupModel(snapshot: snapshot, loader: {
                if let snapshot { return snapshot }
                try? await Task.sleep(for: .seconds(3_600))
                return SecuritySnapshot(checkedAt: now)
            })
            try PageRenderHarness.render(SecurityCheckupView(model: model), name: "security-checkup-\(name)", into: directory, variants: variants)
        }
    }
}
