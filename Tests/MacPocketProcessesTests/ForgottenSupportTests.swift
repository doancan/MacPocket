import XCTest
@testable import MacPocketCore
@testable import MacPocketProcesses
import MacPocketTestSupport

final class ForgottenGuardSettingsTests: XCTestCase {
    func testDefaultsNotifyForEveryCategoryAndStopNothing() {
        let settings = ForgottenGuardSettings()
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.cpuPercent, 25)
        XCTAssertEqual(settings.sustainedMinutes, 30)
        XCTAssertEqual(settings.autoGraceSeconds, 60)
        XCTAssertTrue(ForgottenCategory.allCases.allSatisfy { settings.policy(for: $0) == .notify })
        XCTAssertNil(settings.pausedUntil)
    }

    func testRoundTripsThroughDefaults() {
        let defaults = temporaryDefaults()
        var settings = ForgottenGuardSettings()
        settings.policies[.simulator] = .auto
        settings.policies[.other] = .off
        settings.pausedUntil = Date(timeIntervalSince1970: 1_800_000_000)
        settings.exemptions = [ForgottenExemption(target: .bundleID("com.example.Ä"), label: "Ölçüm Aracı", addedAt: Date(timeIntervalSince1970: 1)),
                               ForgottenExemption(target: .simulatorUDID("442416DC-A5AE-4A27-BE44-CB76E4A72A48"), label: "iPhone",
                                                  addedAt: Date(timeIntervalSince1970: 2))]
        settings.save(to: defaults)
        XCTAssertEqual(ForgottenGuardSettings.load(from: defaults), settings)
    }

    func testAnOlderOrNewerStoreKeepsWhatItCanRead() throws {
        // Missing keys, a category and a policy from a later version, an exemption without a target, values out of range.
        let json = """
        {"enabled": false, "cpuPercent": 9000, "sustainedMinutes": 1,
         "policies": {"simulator": "auto", "quantumComputer": "auto", "devServer": "explode"},
         "exemptions": [{"executablePath": "/usr/bin/yes", "label": "yes", "addedAt": 10},
                        {"label": "no target"}, 42,
                        {"simulatorUDID": "442416DC-A5AE-4A27-BE44-CB76E4A72A48"}]}
        """
        let settings = try XCTUnwrap(ForgottenGuardSettings.decodeKeepingStoredValues(from: Data(json.utf8)))
        XCTAssertFalse(settings.enabled, "kept")
        XCTAssertEqual(settings.cpuPercent, ForgottenGuardSettings.cpuPercentRange.upperBound, "clamped")
        XCTAssertEqual(settings.sustainedMinutes, ForgottenGuardSettings.sustainedMinutesRange.lowerBound)
        XCTAssertEqual(settings.autoGraceSeconds, 60, "missing key takes its default")
        XCTAssertTrue(settings.stricterOnBattery)
        XCTAssertEqual(settings.policy(for: .simulator), .auto)
        XCTAssertEqual(settings.policy(for: .devServer), .notify, "an unknown policy never becomes automatic")
        XCTAssertEqual(settings.policy(for: .buildTool), .notify)
        XCTAssertEqual(settings.exemptions.map(\.target), [.executablePath("/usr/bin/yes"),
                                                           .simulatorUDID("442416DC-A5AE-4A27-BE44-CB76E4A72A48")])
        XCTAssertEqual(settings.exemptions.last?.label, "442416DC-A5AE-4A27-BE44-CB76E4A72A48", "a missing label falls back")
    }

    func testABrokenPolicyMapFallsBackAloneAndGarbageGivesDefaults() throws {
        let json = #"{"enabled": true, "cpuPercent": 40, "sustainedMinutes": 20, "policies": [1, 2], "autoGraceSeconds": 30, "stricterOnBattery": false, "exemptions": []}"#
        let settings = try XCTUnwrap(ForgottenGuardSettings.decodeKeepingStoredValues(from: Data(json.utf8)))
        XCTAssertEqual(settings.cpuPercent, 40)
        XCTAssertEqual(settings.sustainedMinutes, 20)
        XCTAssertEqual(settings.policies, ForgottenGuardSettings.defaultPolicies)

        let defaults = temporaryDefaults()
        defaults.set(Data("not json".utf8), forKey: ForgottenGuardSettings.storageKey)
        XCTAssertEqual(ForgottenGuardSettings.load(from: defaults), ForgottenGuardSettings())
    }

    func testPauseAndBatteryWindow() {
        var settings = ForgottenGuardSettings()
        let now = Date(timeIntervalSince1970: 1_000)
        settings.pausedUntil = now + 60
        XCTAssertTrue(settings.isPaused(at: now))
        XCTAssertFalse(settings.isPaused(at: now + 60))
        XCTAssertEqual(settings.sustainedDuration(onBattery: true), 15 * 60)
        settings.stricterOnBattery = false
        XCTAssertEqual(settings.sustainedDuration(onBattery: true), 30 * 60)
    }

    func testSimulatorPlatformNames() {
        func name(_ runtime: String) -> String? {
            BootedSimulator(udid: "", name: "", runtimeIdentifier: runtime, launchdPID: 2, deviceSet: .standard, deviceSetPath: "").platformName
        }
        XCTAssertEqual(name("com.apple.CoreSimulator.SimRuntime.iOS-27-2"), "iOS 27.2")
        XCTAssertEqual(name("com.apple.CoreSimulator.SimRuntime.watchOS-12-0"), "watchOS 12.0")
        XCTAssertEqual(name("com.apple.CoreSimulator.SimRuntime.xrOS-3-1"), "visionOS 3.1")
        XCTAssertEqual(name("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4"), "iOS 27.2")
        XCTAssertNil(name("garbage"))
        XCTAssertNil(name(""))
    }
}

final class SimulatorDiscoveryTests: XCTestCase {
    private let udid = "442416DC-A5AE-4A27-BE44-CB76E4A72A48"

    func testLaunchctlListGivesRunningDevicesOnly() {
        let output = """
        PID\tStatus\tLabel
        76283\t0\tcom.apple.CoreSimulator.SimDevice.442416DC-A5AE-4A27-BE44-CB76E4A72A48
        -\t0\tcom.apple.CoreSimulator.SimDevice.5FAD4099-26B2-4E80-86E4-16D40E21E9E1
        44723\t0\tcom.apple.CoreSimulator.SimDevice.not-a-uuid
        1\t0\tcom.apple.CoreSimulator.SimDevice.11111111-2222-3333-4444-555555555555
        512\t0\tcom.apple.Safari.History
        garbage line without tabs
        \u{0}\u{1}
        """
        let devices = SimulatorDiscovery.launchedDevices(output)
        XCTAssertEqual(devices.map(\.udid), [udid])
        XCTAssertEqual(devices.map(\.pid), [76283])
        XCTAssertTrue(SimulatorDiscovery.launchedDevices("").isEmpty)
    }

    func testDevicePlistGivesNameAndRuntime() throws {
        let plist = try PropertyListSerialization.data(fromPropertyList: [
            "UDID": udid, "name": "iPhone 18 Pro — Türkçe", "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-27-2", "state": 3,
        ], format: .binary, options: 0)
        let device = try XCTUnwrap(SimulatorDiscovery.simulator(plist: plist, udid: udid, launchdPID: 700, deviceSet: .previews,
                                                                deviceSetPath: "/set"))
        XCTAssertEqual(device.name, "iPhone 18 Pro — Türkçe")
        XCTAssertEqual(device.platformName, "iOS 27.2")
        XCTAssertEqual(device.deviceSet, .previews)
        XCTAssertEqual(device.deviceSetPath, "/set")
    }

    func testGarbageOrAnotherDevicesPlistIsIgnored() throws {
        XCTAssertNil(SimulatorDiscovery.simulator(plist: Data("garbage".utf8), udid: udid, launchdPID: 700, deviceSet: .standard, deviceSetPath: ""))
        let other = try PropertyListSerialization.data(fromPropertyList: ["UDID": "5FAD4099-26B2-4E80-86E4-16D40E21E9E1"], format: .xml, options: 0)
        XCTAssertNil(SimulatorDiscovery.simulator(plist: other, udid: udid, launchdPID: 700, deviceSet: .standard, deviceSetPath: ""))
        let unnamed = try PropertyListSerialization.data(fromPropertyList: ["UDID": udid], format: .xml, options: 0)
        XCTAssertEqual(SimulatorDiscovery.simulator(plist: unnamed, udid: udid, launchdPID: 700, deviceSet: .standard, deviceSetPath: "")?.name, udid)
    }

    func testDiscoveryFindsDevicesInEverySetAndSurvivesAMissingOrHangingLaunchctl() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "ForgottenSimulators-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let set = home.appending(path: "Library/Developer/Xcode/UserData/Previews/Simulator Devices/\(udid)")
        try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["UDID": udid, "name": "iPhone 18 Pro", "runtime": "x"], format: .xml, options: 0)
            .write(to: set.appending(path: "device.plist"))
        let fakeLaunchctl = home.appending(path: "launchctl")
        try "#!/bin/sh\nprintf '700\\t0\\tcom.apple.CoreSimulator.SimDevice.\(udid)\\n701\\t0\\tcom.apple.CoreSimulator.SimDevice.5FAD4099-26B2-4E80-86E4-16D40E21E9E1\\n'\n"
            .write(to: fakeLaunchctl, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeLaunchctl.path)

        let found = await DarwinSimulatorDiscovery(launchctl: fakeLaunchctl.path, home: home, timeout: 5).bootedSimulators()
        XCTAssertEqual(found.map(\.udid), [udid], "the device with no plist in any set is left out")
        XCTAssertEqual(found.first?.deviceSet, .previews)
        XCTAssertEqual(found.first?.launchdPID, 700)

        let missing = await DarwinSimulatorDiscovery(launchctl: "/nonexistent/launchctl", home: home, timeout: 5).bootedSimulators()
        XCTAssertTrue(missing.isEmpty)

        let hanging = home.appending(path: "hanging")
        try "#!/bin/sh\n/bin/sleep 20\n".write(to: hanging, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hanging.path)
        let clock = ContinuousClock()
        let started = clock.now
        let timedOut = await DarwinSimulatorDiscovery(launchctl: hanging.path, home: home, timeout: 0.3).bootedSimulators()
        XCTAssertTrue(timedOut.isEmpty)
        XCTAssertLessThan(clock.now - started, .seconds(5))
    }
}

final class ForgottenGraceScheduleTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func finding(_ pid: Int32) -> ForgottenFinding {
        let identity = ProcessIdentity(pid: pid, startSeconds: 1, startMicroseconds: 0, effectiveUserID: 501, realUserID: 501,
                                       executablePath: "/usr/bin/yes")
        return ForgottenFinding(key: ForgottenGroupKey(root: identity), category: .other, title: "yes", executablePath: "/usr/bin/yes",
                                memberCount: 1, cpuPercent: 90, runningFor: 0, highSince: now, supervisor: nil, restartsItself: false,
                                allowedActions: [.stop], members: [identity], simulator: nil, exemptionTarget: .executablePath("/usr/bin/yes"))
    }

    func testAStopIsDueOnlyAfterTheGraceAndOnlyOnce() {
        var schedule = ForgottenGraceSchedule()
        let first = schedule.update(eligible: [finding(10)], grace: 60, now: now)
        XCTAssertEqual(first.started.map(\.key.root.pid), [10])
        XCTAssertTrue(first.due.isEmpty)
        XCTAssertEqual(schedule.nextDeadline, now + 60)
        XCTAssertTrue(schedule.update(eligible: [finding(10)], grace: 60, now: now + 59).due.isEmpty)
        XCTAssertEqual(schedule.update(eligible: [finding(10)], grace: 60, now: now + 60).due.map(\.key.root.pid), [10])
        XCTAssertNil(schedule.nextDeadline)
    }

    func testKeepRunningOrAFindingThatGoesAwayCancelsTheStop() {
        var schedule = ForgottenGraceSchedule()
        _ = schedule.update(eligible: [finding(10), finding(11)], grace: 60, now: now)
        schedule.cancel(finding(10).key)
        let later = schedule.update(eligible: [finding(10)], grace: 60, now: now + 61)
        XCTAssertEqual(later.started.map(\.key.root.pid), [10], "after Keep running a new grace starts only if it is eligible again")
        XCTAssertTrue(later.due.isEmpty)
        XCTAssertNil(schedule.deadlines[finding(11).key], "11 ended on its own")
    }
}

final class ForgottenTerminalsTests: XCTestCase {
    func testTheDevicesOfThisMacAreReadOncePerDevice() {
        var reads: [UInt32] = []
        let now = Date()
        let inputs = ForgottenTerminals.lastInputs(of: [7, 7, 7, 9, 11]) { device in
            reads.append(device)
            return device == 11 ? nil : ForgottenTerminalTimes(device: device, lastInput: now - 60, lastOutput: now)
        }
        XCTAssertEqual(reads.sorted(), [7, 9, 11], "one stat per device")
        XCTAssertEqual(inputs, [7: now - 60, 9: now - 60])
    }

    /// The live table: the whole read (one proc_pidinfo per process, one stat per device) stays small next to the minute
    /// between passes. 821 processes on three terminals took under 3 ms in a debug build.
    func testReadingTheLiveTableIsCheap() async throws {
        let snapshot = try await ProcessMonitor().snapshot()
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            let terminals = ForgottenTerminals.controllingTerminals(among: snapshot.processes, userID: getuid())
            _ = ForgottenTerminals.lastInputs(of: terminals.values)
        }
        XCTAssertLessThan(elapsed, .milliseconds(100))
    }
}
