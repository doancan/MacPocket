import XCTest
@testable import MacPocketCore

/// Parsers against output captured on a Mac (macOS 27.3, files in Fixtures/Security) and, for the states that Mac
/// was not in, constructed text in the same format (marked "constructed").
final class SecurityCheckupTests: XCTestCase {
    private func fixture(_ name: String) -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Security/" + name)
        return (try? Data(contentsOf: url)) ?? Data()
    }

    private func text(_ name: String) -> String { String(decoding: fixture(name), as: UTF8.self) }

    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    // MARK: Captured output

    func testCapturedProtections() {
        XCTAssertEqual(SecurityCheckup.fileVault(text("fdesetup-status.txt")), .on)
        XCTAssertEqual(SecurityCheckup.systemIntegrity(text("csrutil-status.txt")), .enabled)
        XCTAssertEqual(SecurityCheckup.gatekeeper(text("spctl-status.txt")), true)
        XCTAssertEqual(SecurityCheckup.firewall(text("socketfilterfw.txt")), FirewallState(enabled: false, stealth: false))
    }

    func testCapturedSoftwareUpdatePreferencesUseDefaultsForMissingKeys() {
        // The captured file has no AutomaticCheckEnabled key: macOS checks by default.
        XCTAssertEqual(SecurityCheckup.updateSettings(fixture("softwareupdate.plist")),
                       UpdateSettings(checks: true, downloads: true, installsMacOS: true, installsSecurityResponses: true, installsSecurityData: true))
    }

    func testCapturedXProtectVersion() throws {
        let info = try XCTUnwrap(SecurityCheckup.xprotect(text("xprotect-version.txt")))
        XCTAssertEqual(info.version, "5377")
        XCTAssertEqual(info.installed, ISO8601DateFormatter().date(from: "2026-11-20T21:49:52Z"))
    }

    func testCapturedSystemDomainReadsOnlyTheServicesBlock() throws {
        let services = try XCTUnwrap(SecurityCheckup.loadedSystemServices(text("launchctl-print-system.txt")))
        XCTAssertTrue(services.contains("com.apple.runningboardd"))
        XCTAssertTrue(services.contains("com.apple.IDSBlastDoorService"))
        // Listed under endpoints only.
        XCTAssertFalse(services.contains("com.apple.fpsd.arcadeservice"))
        XCTAssertFalse(services.contains("pid/3312"))
        let remote = SecurityCheckup.remoteServices(systemServices: services, remoteManagement: false)
        XCTAssertEqual(remote, [.remoteLogin: false, .screenSharing: false, .fileSharing: false, .remoteManagement: false])
    }

    func testCapturedRemoteManagementAgentNotRunning() {
        XCTAssertEqual(SecurityCheckup.remoteManagementOn(marker: nil, agent: text("launchctl-print-ard-agent.txt")), false)
    }

    func testCapturedTimeMachineWithoutDestination() {
        XCTAssertEqual(SecurityCheckup.timeMachineDestinations(fixture("tmutil-destinationinfo-none.plist")), [])
        XCTAssertEqual(SecurityCheckup.timeMachineRunning(fixture("tmutil-status.plist")), false)
    }

    // MARK: Constructed states

    func testFileVaultStates() {
        XCTAssertEqual(SecurityCheckup.fileVault("FileVault is Off.\n"), .off)
        XCTAssertEqual(SecurityCheckup.fileVault("FileVault is On.\nEncryption in progress: Percent completed = 12.3\n"), .encrypting)
        XCTAssertEqual(SecurityCheckup.fileVault("FileVault is On.\nDecryption in progress: Percent completed = 40\n"), .decrypting)
        XCTAssertNil(SecurityCheckup.fileVault(""))
        XCTAssertNil(SecurityCheckup.fileVault("Error: unexpected"))
    }

    func testSystemIntegrityStates() {
        XCTAssertEqual(SecurityCheckup.systemIntegrity("System Integrity Protection status: disabled.\n"), .disabled)
        XCTAssertEqual(SecurityCheckup.systemIntegrity("""
            System Integrity Protection status: unknown (Custom Configuration).

            Configuration:
            \tFilesystem Protections: disabled
            """), .custom)
        XCTAssertNil(SecurityCheckup.systemIntegrity("csrutil: command not found"))
    }

    func testGatekeeperStates() {
        XCTAssertEqual(SecurityCheckup.gatekeeper("assessments disabled\n"), false)
        XCTAssertNil(SecurityCheckup.gatekeeper(""))
    }

    func testFirewallStates() {
        XCTAssertEqual(SecurityCheckup.firewall("Firewall is enabled. (State = 1)\nFirewall stealth mode is on\n"),
                       FirewallState(enabled: true, stealth: true))
        XCTAssertEqual(SecurityCheckup.firewall("Firewall is blocking all non-essential incoming connections. (State = 2)\n"),
                       FirewallState(enabled: true, blocksAll: true, stealth: nil))
        XCTAssertNil(SecurityCheckup.firewall("socketfilterfw: unrecognized option"))
    }

    func testUpdateSettingsTurnedOff() throws {
        let data = try PropertyListSerialization.data(fromPropertyList: ["AutomaticCheckEnabled": false, "CriticalUpdateInstall": false],
                                                      format: .xml, options: 0)
        let settings = try XCTUnwrap(SecurityCheckup.updateSettings(data))
        XCTAssertFalse(settings.checks)
        XCTAssertFalse(settings.installsSecurityResponses)
        XCTAssertTrue(settings.installsSecurityData)
        XCTAssertNil(SecurityCheckup.updateSettings(Data("not a plist".utf8)))
    }

    func testRemoteServicesOnWhenLoaded() {
        let remote = SecurityCheckup.remoteServices(systemServices: ["com.openssh.sshd", "com.apple.smbd"], remoteManagement: nil)
        XCTAssertEqual(remote[.remoteLogin], true)
        XCTAssertEqual(remote[.fileSharing], true)
        XCTAssertEqual(remote[.screenSharing], false)
        XCTAssertNil(remote[.remoteManagement])
        XCTAssertEqual(SecurityCheckup.remoteServices(systemServices: nil, remoteManagement: nil), [:])
        XCTAssertNil(SecurityCheckup.loadedSystemServices("Bad request.\nCould not find domain"))
    }

    func testRemoteManagementSignals() {
        XCTAssertEqual(SecurityCheckup.remoteManagementOn(marker: "enabled", agent: nil), true)
        XCTAssertEqual(SecurityCheckup.remoteManagementOn(marker: nil, agent: "gui/501/x = {\n\tstate = running\n}"), true)
        XCTAssertNil(SecurityCheckup.remoteManagementOn(marker: nil, agent: nil))
        XCTAssertNil(SecurityCheckup.remoteManagementOn(marker: nil, agent: "Bad request."))
    }

    func testTimeMachineDestinationAndHistory() throws {
        let info = try PropertyListSerialization.data(fromPropertyList: [
            "Destinations": [["Kind": "Local", "Name": "Yedek Diski", "ID": "A1B2", "MountPoint": "/Volumes/Yedek Diski"],
                             ["Kind": "Network", "Name": "NAS", "ID": "C3D4"]],
        ], format: .xml, options: 0)
        XCTAssertEqual(SecurityCheckup.timeMachineDestinations(info),
                       [TimeMachineDestination(name: "Yedek Diski", isNetwork: false), TimeMachineDestination(name: "NAS", isNetwork: true)])
        let older = now.addingTimeInterval(-86_400 * 3), newer = now.addingTimeInterval(-3_600)
        let preferences = try PropertyListSerialization.data(fromPropertyList: [
            "AutoBackup": true,
            "Destinations": [["DestinationID": "A1B2", "SnapshotDates": [older, newer]], ["DestinationID": "C3D4"]],
        ], format: .xml, options: 0)
        let parsed = try XCTUnwrap(SecurityCheckup.timeMachinePreferences(preferences))
        XCTAssertEqual(parsed.automaticBackups, true)
        XCTAssertEqual(parsed.lastBackup, newer)
        XCTAssertTrue(parsed.historyKnown)
    }

    // MARK: Decisions

    func testStatusesOfTheCapturedMac() {
        let snapshot = SecuritySnapshot(fileVault: .on, systemIntegrity: .enabled, gatekeeperEnabled: true,
                                        firewall: FirewallState(enabled: false, stealth: false), updates: UpdateSettings(),
                                        xprotect: XProtectInfo(version: "5377", installed: now.addingTimeInterval(-86_400 * 20)),
                                        remote: [.remoteLogin: false, .screenSharing: false, .fileSharing: false, .remoteManagement: false],
                                        timeMachine: TimeMachineState(destinations: []), helper: .enabled, checkedAt: now)
        XCTAssertEqual(snapshot.status(.firewall), .attention)
        XCTAssertEqual(snapshot.status(.timeMachine), .attention)
        XCTAssertEqual(snapshot.attentionCount, 2)
        for check in SecurityCheckID.allCases where check != .firewall && check != .timeMachine {
            XCTAssertEqual(snapshot.status(check), .good, check.rawValue)
        }
    }

    func testNothingReadIsUnknownNeverGood() {
        let snapshot = SecuritySnapshot(checkedAt: now)
        for check in SecurityCheckID.allCases { XCTAssertEqual(snapshot.status(check), .unknown, check.rawValue) }
        XCTAssertEqual(snapshot.attentionCount, 0)
    }

    func testFileVaultEncryptingIsGoodAndDecryptingNeedsAttention() {
        XCTAssertEqual(SecuritySnapshot(fileVault: .encrypting, checkedAt: now).status(.fileVault), .good)
        XCTAssertEqual(SecuritySnapshot(fileVault: .decrypting, checkedAt: now).status(.fileVault), .attention)
        XCTAssertEqual(SecuritySnapshot(systemIntegrity: .custom, checkedAt: now).status(.systemIntegrity), .attention)
    }

    func testUpdatesNeedSecurityResponsesAndData() {
        XCTAssertEqual(SecuritySnapshot(updates: UpdateSettings(installsMacOS: false), checkedAt: now).status(.automaticUpdates), .good)
        XCTAssertEqual(SecuritySnapshot(updates: UpdateSettings(installsSecurityResponses: false), checkedAt: now).status(.automaticUpdates), .attention)
        XCTAssertEqual(SecuritySnapshot(updates: UpdateSettings(checks: false), checkedAt: now).status(.automaticUpdates), .attention)
    }

    func testXProtectAttentionWhenDataUpdatesOffOrOld() {
        let fresh = XProtectInfo(version: "5377", installed: now.addingTimeInterval(-86_400))
        let old = XProtectInfo(version: "5100", installed: now.addingTimeInterval(-86_400 * 61))
        XCTAssertEqual(SecuritySnapshot(xprotect: fresh, checkedAt: now).status(.xprotect), .good)
        XCTAssertEqual(SecuritySnapshot(xprotect: old, checkedAt: now).status(.xprotect), .attention)
        XCTAssertEqual(SecuritySnapshot(updates: UpdateSettings(installsSecurityData: false), xprotect: fresh, checkedAt: now).status(.xprotect), .attention)
    }

    func testRemoteServiceOnNeedsAttention() {
        let snapshot = SecuritySnapshot(remote: [.remoteLogin: true, .screenSharing: false], checkedAt: now)
        XCTAssertEqual(snapshot.status(.remoteLogin), .attention)
        XCTAssertEqual(snapshot.status(.screenSharing), .good)
        XCTAssertEqual(snapshot.status(.fileSharing), .unknown)
    }

    func testTimeMachineDecisions() {
        let disk = [TimeMachineDestination(name: "Yedek", isNetwork: false)]
        func status(_ state: TimeMachineState) -> SecurityStatus { SecuritySnapshot(timeMachine: state, checkedAt: now).status(.timeMachine) }
        XCTAssertEqual(status(TimeMachineState(destinations: disk, automaticBackups: true, lastBackup: now.addingTimeInterval(-3_600),
                                               backupHistoryKnown: true)), .good)
        XCTAssertEqual(status(TimeMachineState(destinations: disk, automaticBackups: true, lastBackup: now.addingTimeInterval(-86_400 * 8),
                                               backupHistoryKnown: true)), .attention)
        XCTAssertEqual(status(TimeMachineState(destinations: disk, automaticBackups: false, lastBackup: now, backupHistoryKnown: true)), .attention)
        // A destination that never finished a backup, and one whose history could not be read.
        XCTAssertEqual(status(TimeMachineState(destinations: disk, automaticBackups: true, backupHistoryKnown: true)), .attention)
        XCTAssertEqual(status(TimeMachineState(destinations: disk)), .unknown)
        // Full Disk Access is asked for only when the preferences themselves could not be read.
        XCTAssertTrue(SecuritySnapshot(timeMachine: TimeMachineState(destinations: disk), checkedAt: now).backupHistoryNeedsFullDiskAccess)
        XCTAssertFalse(SecuritySnapshot(timeMachine: TimeMachineState(destinations: []), checkedAt: now).backupHistoryNeedsFullDiskAccess)
        XCTAssertFalse(SecuritySnapshot(timeMachine: TimeMachineState(destinations: disk, preferencesRead: true), checkedAt: now)
            .backupHistoryNeedsFullDiskAccess)
        XCTAssertFalse(SecuritySnapshot(timeMachine: TimeMachineState(destinations: disk, lastBackup: now), checkedAt: now)
            .backupHistoryNeedsFullDiskAccess)
    }

    func testHelperDecisions() {
        XCTAssertEqual(SecuritySnapshot(helper: .notInstalled, checkedAt: now).status(.helper), .good)
        XCTAssertEqual(SecuritySnapshot(helper: .needsApproval, checkedAt: now).status(.helper), .attention)
    }

    func testEverySettingsLinkIsAValidAddress() {
        for check in SecurityCheckID.allCases where check != .systemIntegrity && check != .helper {
            XCTAssertEqual(check.settingsURL?.scheme, "x-apple.systempreferences", check.rawValue)
        }
        XCTAssertNil(SecurityCheckID.systemIntegrity.settingsURL)
    }

    // MARK: Loading

    func testLoadSkipsTheRestOfTimeMachineWithoutADestinationAndSurvivesFailures() async {
        let captured = text("tmutil-destinationinfo-none.plist")
        let calls = CallLog()
        let now = self.now
        let snapshot = await SecurityCheckup.load(execute: { path, arguments, _ in
            calls.append(([path] + arguments).joined(separator: " "))
            switch path {
            case "/usr/bin/fdesetup": return .init(status: 0, output: "FileVault is On.\n", errorOutput: "")
            case "/usr/bin/tmutil": return .init(status: 0, output: captured, errorOutput: "")
            default: throw BoundedProcess.Failure.timedOut
            }
        }, readFile: { _ in nil }, uid: 501, helper: .notInstalled, now: { now })
        XCTAssertEqual(snapshot.fileVault, .on)
        XCTAssertNil(snapshot.firewall)
        XCTAssertNil(snapshot.updates)
        XCTAssertEqual(snapshot.remote, [:])
        XCTAssertEqual(snapshot.timeMachine, TimeMachineState(destinations: []))
        XCTAssertEqual(snapshot.status(.firewall), .unknown)
        XCTAssertEqual(snapshot.checkedAt, now)
        XCTAssertFalse(calls.values.contains("/usr/bin/tmutil status -X"))
        XCTAssertTrue(calls.values.contains("/usr/bin/tmutil destinationinfo -X"))
    }
}

private final class CallLog: @unchecked Sendable {
    // Guarded by `lock`; the loader calls `execute` from concurrent tasks.
    private let lock = NSLock()
    private var stored: [String] = []
    func append(_ value: String) { lock.withLock { stored.append(value) } }
    var values: [String] { lock.withLock { stored } }
}

/// Reads this Mac with the real commands, read-only. Opt-in: `MACPOCKET_LIVE_SECURITY=1`.
final class SecurityCheckupLiveTests: XCTestCase {
    func testEveryReadingWorksWithoutRoot() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACPOCKET_LIVE_SECURITY"] == "1", "Set MACPOCKET_LIVE_SECURITY=1 to read this Mac.")
        let started = Date()
        let snapshot = await SecurityCheckup.load(helper: nil)
        XCTAssertNotNil(snapshot.fileVault)
        XCTAssertNotNil(snapshot.systemIntegrity)
        XCTAssertNotNil(snapshot.gatekeeperEnabled)
        XCTAssertNotNil(snapshot.firewall)
        XCTAssertNotNil(snapshot.updates)
        XCTAssertNotNil(snapshot.xprotect)
        XCTAssertNotNil(snapshot.timeMachine)
        XCTAssertEqual(Set(snapshot.remote.keys), Set(RemoteService.allCases))
        XCTAssertLessThan(Date().timeIntervalSince(started), 15)
    }
}
