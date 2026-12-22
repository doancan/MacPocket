import Synchronization
import XCTest
import MacPocketCore
import MacPocketUI
@testable import MacPocketApp
import MacPocketTestSupport

private actor FanTemperatureFixture: FanTemperatureReading {
    var value: Double? = 60
    private(set) var reads = 0
    private var blocked = false
    private var continuation: CheckedContinuation<Void, Never>?
    func block() { blocked = true }
    func unblock() { blocked = false; continuation?.resume(); continuation = nil }
    func setValue(_ value: Double?) { self.value = value }
    func celsius() async -> Double? {
        reads += 1
        if blocked { await withCheckedContinuation { continuation = $0 } }
        return value
    }
}

private final class FanHelperFixture: NSObject, MacPocketHelperXPC, @unchecked Sendable {
    private let lock = NSLock()
    private var counts = (status: 0, targets: [Double](), heartbeats: 0, releases: 0)
    var snapshot: (status: Int, targets: [Double], heartbeats: Int, releases: Int) { lock.withLock { counts } }
    var holdTarget = false
    /// What the helper answers to `setTarget` instead of success.
    var rejection: String?
    var reportedRPM = 3000.0
    private var targetReply: (@Sendable (String?) -> Void)?
    func finishTarget() { let reply = lock.withLock { let reply = targetReply; targetReply = nil; return reply }; reply?(nil) }
    func status(reply: @escaping @Sendable ([[NSNumber]], String?) -> Void) {
        lock.withLock { counts.status += 1 }
        reply([[NSNumber(value: reportedRPM), 1000, 5000]], nil)
    }
    func setTarget(fan: Int, rpm: Double, reply: @escaping @Sendable (String?) -> Void) {
        let held = lock.withLock { counts.targets.append(rpm); if holdTarget { targetReply = reply }; return holdTarget }
        if !held { reply(rejection) }
    }
    func heartbeat(reply: @escaping @Sendable () -> Void) { lock.withLock { counts.heartbeats += 1 }; reply() }
    func releaseAll(reply: @escaping @Sendable () -> Void) { lock.withLock { counts.releases += 1 }; reply() }
    func scanMACAddresses(cidr: String, interface: String, reply: @escaping @Sendable ([String: String], String?) -> Void) { reply([:], nil) }
}

/// Behaves like an unreachable helper: NSXPC reports the failure on its own queue and never calls the reply.
private final class UnreachableHelperFixture: NSObject, MacPocketHelperXPC, Sendable {
    private let onError: @Sendable (any Error) -> Void
    private let statusCalls = Mutex(0)
    var statusCount: Int { statusCalls.withLock { $0 } }
    init(onError: @escaping @Sendable (any Error) -> Void) { self.onError = onError }
    private func fail() {
        let onError = onError
        DispatchQueue.global().async {
            onError(NSError(domain: NSCocoaErrorDomain, code: NSXPCConnectionInvalid))
        }
    }
    func status(reply: @escaping @Sendable ([[NSNumber]], String?) -> Void) { statusCalls.withLock { $0 += 1 }; fail() }
    func setTarget(fan: Int, rpm: Double, reply: @escaping @Sendable (String?) -> Void) { fail() }
    func heartbeat(reply: @escaping @Sendable () -> Void) { fail() }
    func releaseAll(reply: @escaping @Sendable () -> Void) { fail() }
    func scanMACAddresses(cidr: String, interface: String, reply: @escaping @Sendable ([String: String], String?) -> Void) { fail() }
}

/// A helper launchd can't start: messages are queued forever, with neither a reply nor an error.
private final class SilentHelperFixture: NSObject, MacPocketHelperXPC, Sendable {
    func status(reply: @escaping @Sendable ([[NSNumber]], String?) -> Void) {}
    func setTarget(fan: Int, rpm: Double, reply: @escaping @Sendable (String?) -> Void) {}
    func heartbeat(reply: @escaping @Sendable () -> Void) {}
    func releaseAll(reply: @escaping @Sendable () -> Void) {}
    func scanMACAddresses(cidr: String, interface: String, reply: @escaping @Sendable ([String: String], String?) -> Void) {}
}

@MainActor final class FanControlSamplingTests: XCTestCase {
    private func fixture() -> (FanControlService, FanTemperatureFixture, FanHelperFixture) {
        let defaults = temporaryDefaults()
        let temperatures = FanTemperatureFixture(), helper = FanHelperFixture()
        return (FanControlService(defaults: defaults, temperatures: temperatures, helper: helper), temperatures, helper)
    }
    private func wait(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<600 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }
    private func stop(_ service: FanControlService, helper: FanHelperFixture) async {
        service.profile = .system
        service.viewDisappeared()
        let stopped = await wait { !service.isPolling }
        XCTAssertTrue(stopped)
    }

    func testImportedProfileIsAppliedAndAResetReleasesTheFans() async {
        let store = temporaryDefaultsStore()
        let helper = FanHelperFixture()
        let service = FanControlService(defaults: store.defaults, temperatures: FanTemperatureFixture(), helper: helper)
        XCTAssertEqual(service.profile, .system)

        store.defaults.set(try? JSONEncoder().encode(FanProfile.fixed(percent: 50)), forKey: "MacPocket.fan.profile")
        XCTAssertEqual(service.profile, .fixed(percent: 50), "the card shows the imported profile")
        let applied = await wait { !helper.snapshot.targets.isEmpty }
        XCTAssertTrue(applied, "the imported profile is sent to the fans like one chosen on the card")

        SettingsTransfer.reset(store.defaults, domain: store.suiteName, policy: .app)
        XCTAssertEqual(service.profile, .system)
        let released = await wait { helper.snapshot.releases > 0 }
        XCTAssertTrue(released, "a reset hands the fans back to macOS")
        await stop(service, helper: helper)
    }

    func testLaunchResumesASavedManualProfileWithoutOpeningGucMerkezi() async {
        // After a quit or restart the helper has handed the fans back to macOS; launch applies the choice again.
        let defaults = temporaryDefaults()
        defaults.set(try? JSONEncoder().encode(FanProfile.fixed(percent: 50)), forKey: "MacPocket.fan.profile")
        let relaunched = FanHelperFixture()
        var resumed: FanControlService?
        FanControlService.resumeSavedProfile(defaults: defaults) {
            let service = FanControlService(defaults: defaults, temperatures: FanTemperatureFixture(), helper: relaunched)
            resumed = service
            return service
        }
        let applied = await wait { relaunched.snapshot.targets == [3000] }
        XCTAssertTrue(applied)
        if let resumed { await stop(resumed, helper: relaunched) }
    }

    func testLaunchLeavesTheHelperAloneUnderTheSystemProfile() {
        let defaults = temporaryDefaults()
        var created = false
        FanControlService.resumeSavedProfile(defaults: defaults) { created = true; return FanControlService(defaults: defaults, helper: FanHelperFixture()) }
        defaults.set(try? JSONEncoder().encode(FanProfile.system), forKey: "MacPocket.fan.profile")
        FanControlService.resumeSavedProfile(defaults: defaults) { created = true; return FanControlService(defaults: defaults, helper: FanHelperFixture()) }
        XCTAssertFalse(created)
    }

    func testManualSummaryNamesTheProfileOnlyWhenFansAreManual() {
        XCTAssertNil(FanControlService.manualSummary(.system))
        XCTAssertEqual(FanControlService.manualSummary(.fixed(percent: 60)),
                       String(localized: "Sabit \(pocketPercent(60))"))
        XCTAssertEqual(FanControlService.manualSummary(FanControlService.temperatureCurve), String(localized: "Sıcaklığa göre · Dengeli"))
        XCTAssertEqual(FanControlService.manualSummary(.curve([CurvePoint(celsius: 40, percent: 0), CurvePoint(celsius: 80, percent: 100)])),
                       String(localized: "Sıcaklığa göre"))
    }

    func testFixedProfileResendsItsTargetWhenAFanDriftedAwayFromIt() async {
        let helper = FanHelperFixture()
        helper.reportedRPM = 1500 // 3000 requested: macOS took the fan back
        let service = FanControlService(defaults: temporaryDefaults(), temperatures: FanTemperatureFixture(), helper: helper,
                                        tickInterval: .milliseconds(10))
        service.profile = .fixed(percent: 50)
        let resent = await wait { helper.snapshot.targets.count >= 2 }
        XCTAssertTrue(resent)
        await stop(service, helper: helper)
    }

    func testFixedProfileDoesNotResendForAFanThatSettledNearItsTarget() async {
        let helper = FanHelperFixture()
        helper.reportedRPM = 2920 // 80 RPM short of 3000: within tolerance
        let service = FanControlService(defaults: temporaryDefaults(), temperatures: FanTemperatureFixture(), helper: helper,
                                        tickInterval: .milliseconds(10))
        service.profile = .fixed(percent: 50)
        let beating = await wait { helper.snapshot.heartbeats >= 5 }
        XCTAssertTrue(beating)
        XCTAssertEqual(helper.snapshot.targets, [3000])
        await stop(service, helper: helper)
    }

    func testRejectedTargetShowsReadableReasonNotSwiftErrorText() async {
        let helper = FanHelperFixture()
        helper.rejection = "noSuchFan"
        let service = FanControlService(defaults: temporaryDefaults(), temperatures: FanTemperatureFixture(), helper: helper)
        service.profile = .fixed(percent: 50)
        let shown = await wait { service.message != nil }
        XCTAssertTrue(shown)
        let text = service.message ?? ""
        XCTAssertFalse(text.contains("noSuchFan"), text)
        XCTAssertEqual(service.profile, .system)
        XCTAssertEqual(FanControlService.failureReason("writeRefused(\"thermal\")"), String(localized: "Mac çok ısındı."))
        XCTAssertEqual(FanControlService.failureReason("keyMissing(\"temperature\")"),
                       String(localized: "Sıcaklık okunamıyor."))
        XCTAssertEqual(FanControlService.failureReason("noSuchFan"), String(localized: "Fan bulunamadı."))
        await stop(service, helper: helper)
    }

    func testOverheatRefusalKeepsTheProfileAndAppliesItAgainOnceTheMacCools() async {
        let defaults = temporaryDefaults()
        let temperatures = FanTemperatureFixture(), helper = FanHelperFixture()
        await temperatures.setValue(92)
        helper.rejection = "writeRefused(\"thermal\")"
        let service = FanControlService(defaults: defaults, temperatures: temperatures, helper: helper,
                                        tickInterval: .milliseconds(10))
        service.profile = .fixed(percent: 50)
        let held = await wait { service.message != nil && helper.snapshot.releases >= 1 }
        XCTAssertTrue(held)
        XCTAssertEqual(service.profile, .fixed(percent: 50))
        XCTAssertEqual(FanControlService(defaults: defaults, helper: FanHelperFixture()).profile, .fixed(percent: 50))
        // No new target while the Mac is still above the helper's resume point.
        helper.rejection = nil
        await temperatures.setValue(85)
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(helper.snapshot.targets, [3000])
        XCTAssertNotNil(service.message)
        await temperatures.setValue(70)
        let reapplied = await wait { helper.snapshot.targets == [3000, 3000] && service.message == nil }
        XCTAssertTrue(reapplied)
        await stop(service, helper: helper)
    }

    func testRepeatedOverheatRefusalKeepsHoldingWithoutChangingTheProfile() async {
        let temperatures = FanTemperatureFixture(), helper = FanHelperFixture()
        await temperatures.setValue(92)
        helper.rejection = "writeRefused(\"thermal\")"
        let service = FanControlService(defaults: temporaryDefaults(), temperatures: temperatures, helper: helper,
                                        tickInterval: .milliseconds(10))
        service.profile = .fixed(percent: 50)
        _ = await wait { helper.snapshot.targets.count == 1 }
        // The app's reading says cool, but the helper still refuses: it stays on hold, the profile stays.
        await temperatures.setValue(70)
        let refusedAgain = await wait { helper.snapshot.targets.count >= 2 }
        XCTAssertTrue(refusedAgain)
        XCTAssertEqual(service.profile, .fixed(percent: 50))
        XCTAssertNotNil(service.message)
        await stop(service, helper: helper)
    }

    func testUnreadableTemperatureDuringOverheatHoldSendsNoTarget() async {
        let temperatures = FanTemperatureFixture(), helper = FanHelperFixture()
        await temperatures.setValue(92)
        helper.rejection = "writeRefused(\"thermal\")"
        let service = FanControlService(defaults: temporaryDefaults(), temperatures: temperatures, helper: helper,
                                        tickInterval: .milliseconds(10))
        service.profile = .fixed(percent: 50)
        _ = await wait { helper.snapshot.targets.count == 1 && service.message != nil }
        helper.rejection = nil
        await temperatures.setValue(nil)
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(helper.snapshot.targets, [3000])
        XCTAssertEqual(service.profile, .fixed(percent: 50))
        await stop(service, helper: helper)
    }

    func testManualProfileHoldsAnActivityUntilTheFansGoBackToTheSystem() async {
        let helper = FanHelperFixture()
        var begun = 0, ended = 0
        let service = FanControlService(defaults: temporaryDefaults(), temperatures: FanTemperatureFixture(), helper: helper,
                                        activity: .init(begin: { begun += 1; return NSObject() }, end: { _ in ended += 1 }))
        XCTAssertEqual(begun, 0)
        service.profile = .fixed(percent: 50)
        service.profile = .fixed(percent: 60)
        XCTAssertEqual(begun, 1)
        XCTAssertEqual(ended, 0)
        await stop(service, helper: helper)
        XCTAssertEqual(ended, 1)
    }

    func testSavedManualProfileHoldsTheActivityFromLaunch() async {
        let defaults = temporaryDefaults()
        defaults.set(try? JSONEncoder().encode(FanProfile.fixed(percent: 50)), forKey: "MacPocket.fan.profile")
        let helper = FanHelperFixture()
        var begun = 0
        let service = FanControlService(defaults: defaults, temperatures: FanTemperatureFixture(), helper: helper,
                                        activity: .init(begin: { begun += 1; return NSObject() }, end: { _ in }))
        XCTAssertEqual(begun, 1)
        await stop(service, helper: helper)
    }

    func testHiddenWindowStopsReadingFanStatusUnderTheSystemProfile() async {
        let (service, _, helper) = fixture()
        service.isWindowVisible = { false }
        service.viewAppeared()
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(helper.snapshot.status, 0)
        service.viewDisappeared()
    }

    func testSystemProfileAsksTheHelperOnceWhileTheWindowStaysOpen() async {
        // Under the system profile the card shows the sensor readings; the helper only reports fans and ranges.
        let helper = FanHelperFixture()
        let service = FanControlService(defaults: temporaryDefaults(), temperatures: FanTemperatureFixture(), helper: helper,
                                        tickInterval: .milliseconds(10))
        service.viewAppeared()
        let loaded = await wait { service.reading == .loaded }
        XCTAssertTrue(loaded)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(helper.snapshot.status, 1)
        service.profile = .fixed(percent: 50)
        let polled = await wait { helper.snapshot.status >= 3 }
        XCTAssertTrue(polled)
        await stop(service, helper: helper)
        let afterRelease = helper.snapshot.status
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(helper.snapshot.status, afterRelease)
    }

    func testSystemProfileReadsFanStatusWithoutReadingTemperature() async {
        let (service, temperatures, helper) = fixture()
        XCTAssertFalse(service.isPolling)
        XCTAssertEqual(service.reading, .loading)
        service.viewAppeared()
        let appeared = await wait { helper.snapshot.status == 1 }
        XCTAssertTrue(appeared)
        let loaded = await wait { service.reading == .loaded }
        XCTAssertTrue(loaded)
        service.viewDisappeared()
        XCTAssertFalse(service.isPolling)
        let reads = await temperatures.reads
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(helper.snapshot.targets.isEmpty)
    }

    func testFixedProfileKeepsHiddenHeartbeatWithoutTemperatureAndStopsAfterRelease() async {
        let (service, temperatures, helper) = fixture()
        service.profile = .fixed(percent: 50)
        let alive = await wait { helper.snapshot.heartbeats == 1 }
        XCTAssertTrue(alive)
        XCTAssertEqual(helper.snapshot.targets, [3000])
        let reads = await temperatures.reads
        XCTAssertEqual(reads, 0)
        await stop(service, helper: helper)
        XCTAssertEqual(helper.snapshot.releases, 1)
        let status = helper.snapshot.status
        try? await Task.sleep(for: .milliseconds(2100))
        XCTAssertEqual(helper.snapshot.status, status)
    }

    func testLostConnectionResendsTheManualTargetToTheNewHelper() async {
        // A restarted helper (e.g. after an app update) starts with the fans under system control.
        let (service, _, helper) = fixture()
        service.profile = .fixed(percent: 50)
        let sent = await wait { helper.snapshot.targets.count == 1 }
        XCTAssertTrue(sent)
        service.connectionLost()
        let resent = await wait { helper.snapshot.targets.count == 2 }
        XCTAssertTrue(resent)
        XCTAssertEqual(helper.snapshot.targets, [3000, 3000])
        await stop(service, helper: helper)
    }

    func testCurveReadsFreshTemperatureAndPreservesTargetCalculation() async {
        let (service, temperatures, helper) = fixture()
        service.profile = .curve([CurvePoint(celsius: 40, percent: 0), CurvePoint(celsius: 80, percent: 100)])
        let initial = await wait { helper.snapshot.targets.count == 1 }
        XCTAssertTrue(initial)
        XCTAssertEqual(helper.snapshot.targets, [3000])
        await temperatures.setValue(80)
        let updated = await wait { helper.snapshot.targets.count == 2 }
        XCTAssertTrue(updated)
        XCTAssertEqual(helper.snapshot.targets, [3000, 5000])
        let reads = await temperatures.reads
        XCTAssertEqual(reads, 2)
        await stop(service, helper: helper)
    }

    func testMissingCurveTemperatureReleasesFansWithoutSendingTarget() async {
        let (service, temperatures, helper) = fixture()
        await temperatures.setValue(nil)
        service.profile = FanControlService.temperatureCurve
        let released = await wait { helper.snapshot.releases == 1 }
        XCTAssertTrue(released)
        XCTAssertTrue(helper.snapshot.targets.isEmpty)
        XCTAssertNotNil(service.message)
        await stop(service, helper: helper)
    }

    func testProfileChangeDuringTemperatureReadDoesNotApplyStaleCurve() async {
        let (service, temperatures, helper) = fixture()
        await temperatures.block()
        service.profile = FanControlService.temperatureCurve
        let reading = await wait { await temperatures.reads == 1 }
        XCTAssertTrue(reading)
        service.profile = .system
        service.viewDisappeared()
        await temperatures.unblock()
        let stopped = await wait { !service.isPolling }
        XCTAssertTrue(stopped)
        XCTAssertTrue(helper.snapshot.targets.isEmpty)
        XCTAssertEqual(helper.snapshot.releases, 1)
    }

    func testProfileChangeDuringTargetReplyStillReleasesBeforeStopping() async {
        let (service, _, helper) = fixture()
        helper.holdTarget = true
        service.profile = .fixed(percent: 50)
        let sent = await wait { helper.snapshot.targets.count == 1 }
        XCTAssertTrue(sent)
        service.profile = .system
        service.viewDisappeared()
        helper.finishTarget()
        let stopped = await wait { !service.isPolling }
        XCTAssertTrue(stopped)
        XCTAssertEqual(helper.snapshot.releases, 1)
    }

    func testUnreachableHelperErrorOffMainThreadDoesNotStallPolling() async {
        let defaults = temporaryDefaults()
        var helpers: [UnreachableHelperFixture] = []
        let service = FanControlService(defaults: defaults, temperatures: FanTemperatureFixture(), connector: { onError in
            if helpers.isEmpty { helpers.append(UnreachableHelperFixture(onError: onError)) }
            return helpers.first
        })
        XCTAssertEqual(service.reading, .loading)
        service.viewAppeared()
        let reported = await wait { service.message != nil }
        XCTAssertTrue(reported)
        XCTAssertEqual(service.reading, .failed, "an unreachable helper is not the same as a Mac without fans")
        // The next tick must run again instead of waiting forever for a reply that never comes.
        let retried = await wait { (helpers.first?.statusCount ?? 0) >= 2 }
        XCTAssertTrue(retried)
        XCTAssertTrue(service.fans.isEmpty)
        service.viewDisappeared()
    }

    func testHelperThatNeverAnswersTimesOutInsteadOfLoadingForever() async {
        let service = FanControlService(defaults: temporaryDefaults(), temperatures: FanTemperatureFixture(),
                                        helper: SilentHelperFixture(), requestTimeout: .milliseconds(200))
        service.viewAppeared()
        let failed = await wait { service.reading == .failed }
        XCTAssertTrue(failed)
        XCTAssertNotNil(service.message)
        service.viewDisappeared()
    }

    func testTemperatureWorkerDoesNotRunBlockingReadOnMainThread() async {
        let worker = FanTemperatureReader(read: { Thread.isMainThread ? nil : 61 })
        let value = await worker.celsius()
        XCTAssertEqual(value, 61)
    }
}

@MainActor
final class FanTargetTextTests: XCTestCase {
    func testAFixedShareIsShownAsTheSpeedItSets() {
        let same = [FanControlService.Fan(id: 0, rpm: 2_000, range: 1_100...5_800),
                    FanControlService.Fan(id: 1, rpm: 2_000, range: 1_100...5_800)]
        XCTAssertEqual(FanControlService.targetText(percent: 50, fans: same), String(localized: "Hedef ≈ \(3_450) rpm"))
        XCTAssertEqual(FanControlService.targetText(percent: 0, fans: same), String(localized: "Hedef ≈ \(1_100) rpm"), "0 % is the minimum, not off")
        let different = [same[0], FanControlService.Fan(id: 1, rpm: 2_000, range: 1_200...6_000)]
        XCTAssertEqual(FanControlService.targetText(percent: 50, fans: different),
                       String(localized: "Hedef: \("\(String(localized: "Fan \(1) ≈ \(3_450) rpm")) · \(String(localized: "Fan \(2) ≈ \(3_600) rpm"))")"))
        XCTAssertNil(FanControlService.targetText(percent: 50, fans: []))
    }
}
