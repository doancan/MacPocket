import MacPocketTestSupport
import XCTest
@testable import MacPocketCore
@testable import MacPocketApp

/// Records what the model asks of the controller; the native assertions are covered by `SleepControllerTests`.
actor RecordingSleepController: SleepControlling {
    private var session: AwakeSession?
    private(set) var starts = 0
    var failDisplayChange = false
    func setFailDisplayChange(_ value: Bool) { failDisplayChange = value }
    func status() -> AwakeSession? { session }
    func start(durationSeconds: Double?, keepDisplayAwake: Bool) -> AwakeSession {
        starts += 1
        let created = AwakeSession(startedAt: .now, endsAt: durationSeconds.map { Date().addingTimeInterval($0) }, keepDisplayAwake: keepDisplayAwake)
        session = created
        return created
    }
    func startIfIdle(sessionID: UUID, durationSeconds: Double, keepDisplayAwake: Bool) -> AwakeSession? { nil }
    func stop() { session = nil }
    func stop(sessionID: UUID) -> Bool {
        guard session?.id == sessionID else { return false }
        session = nil
        return true
    }
    func setKeepDisplayAwake(_ keepDisplayAwake: Bool) throws -> AwakeSession? {
        if failDisplayChange { throw SleepControllerError.nativeCall(operation: "FixtureDisplay", code: -1) }
        guard let old = session else { return nil }
        session = AwakeSession(id: old.id, startedAt: old.startedAt, endsAt: old.endsAt, keepDisplayAwake: keepDisplayAwake)
        return session
    }
    func extend(by seconds: Double) -> AwakeSession? {
        guard let old = session, let end = old.endsAt else { return nil }
        session = AwakeSession(id: old.id, startedAt: old.startedAt, endsAt: end.addingTimeInterval(seconds), keepDisplayAwake: old.keepDisplayAwake)
        return session
    }
}

@MainActor final class KeepAwakeConsistencyTests: XCTestCase {
    /// A private store per test: `swift test --parallel` runs tests in separate processes, and values written to
    /// the shared `UserDefaults.standard` by one were read or removed by another.
    private var store: TemporaryDefaults!
    private var preferences: UserDefaults { store.defaults }

    override func setUp() async throws { store = try TemporaryDefaults() }
    override func tearDown() async throws { try store.remove() }

    /// "+15 dk" moves the end of the running session: same session (no stop and start), and a relaunch resumes it
    /// until the new end.
    func testExtendingMovesTheEndOfTheSameSession() async throws {
        preferences.set(true, forKey: AwakeResume.enabledKey)
        let controller = RecordingSleepController()
        let model = PocketModel(sleepController: controller, startMonitoring: false, awakePreferences: preferences)
        let created = await model.startAwake(duration: 1_800, display: false)
        let started = try XCTUnwrap(created)
        await model.extendAwake(by: 900)
        XCTAssertEqual(model.awakeSession?.id, started.id)
        let end = try XCTUnwrap(started.endsAt)
        XCTAssertEqual(try XCTUnwrap(model.awakeSession?.endsAt).timeIntervalSince(end), 900, accuracy: 0.001)
        let starts = await controller.starts
        XCTAssertEqual(starts, 1, "extending never starts a second session")
        guard case let .resume(duration, _) = AwakeResume.decision(from: preferences) else { return XCTFail("the record was dropped") }
        XCTAssertGreaterThan(try XCTUnwrap(duration), 1_800, "the record follows the new end")
    }

    func testAnUntimedSessionHasNothingToExtend() async throws {
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false, awakePreferences: preferences)
        let created = await model.startAwake(duration: nil, display: false)
        let started = try XCTUnwrap(created)
        await model.extendAwake(by: 900)
        XCTAssertEqual(model.awakeSession, started)
    }

    func testRelaunchResumesTheRunningManualSessionOnceWhenEnabled() async throws {
        preferences.set(true, forKey: AwakeResume.enabledKey)
        let first = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false, awakePreferences: preferences)
        await first.startAwake(duration: nil, display: false)

        let controller = RecordingSleepController()
        let relaunched = PocketModel(sleepController: controller, startMonitoring: false, awakePreferences: preferences)
        await relaunched.resumeAwakeIfNeeded()
        await relaunched.resumeAwakeIfNeeded()

        XCTAssertEqual(relaunched.awakeSession?.active, true)
        XCTAssertEqual(relaunched.awakeSession?.keepDisplayAwake, false)
        XCTAssertNil(relaunched.awakeSession?.endsAt)
        let starts = await controller.starts
        XCTAssertEqual(starts, 1, "a second call must not start another session")
    }

    func testRelaunchDoesNotResumeAfterManualStopOrWhenDisabled() async throws {
        preferences.set(true, forKey: AwakeResume.enabledKey)
        let first = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false, awakePreferences: preferences)
        await first.startAwake(duration: 600)
        await first.stopAwake()
        let afterStop = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false, awakePreferences: preferences)
        await afterStop.resumeAwakeIfNeeded()
        XCTAssertNil(afterStop.awakeSession)

        await first.startAwake(duration: 600)
        preferences.set(false, forKey: AwakeResume.enabledKey)
        let disabled = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false, awakePreferences: preferences)
        await disabled.resumeAwakeIfNeeded()
        XCTAssertNil(disabled.awakeSession)
    }

    func testDisplayChoiceChangesTheRunningSessionInPlace() async throws {
        let controller = RecordingSleepController()
        let model = PocketModel(sleepController: controller, startMonitoring: false, awakePreferences: preferences)
        let maybeStarted = await model.startAwake(duration: 600, display: false)
        let started = try XCTUnwrap(maybeStarted)

        await model.setAwakeDisplay(true)

        XCTAssertEqual(model.awakeSession?.id, started.id, "the session keeps running; it is not restarted")
        XCTAssertEqual(model.awakeSession?.endsAt, started.endsAt)
        XCTAssertEqual(model.awakeSession?.keepDisplayAwake, true)
        XCTAssertEqual(preferences.object(forKey: PocketModel.awakeDisplayKey) as? Bool, true)
        let starts = await controller.starts
        XCTAssertEqual(starts, 1)
        XCTAssertNil(model.awakeError)
    }

    func testDisplayChoiceWhileIdleIsSavedForTheNextSession() async throws {
        let controller = RecordingSleepController()
        let model = PocketModel(sleepController: controller, startMonitoring: false, awakePreferences: preferences)

        await model.setAwakeDisplay(false)
        XCTAssertNil(model.awakeSession)
        let maybeCreated = await model.startAwake(duration: nil)
        let created = try XCTUnwrap(maybeCreated)
        XCTAssertFalse(created.keepDisplayAwake)
    }

    func testFailedDisplayChangeReportsAndKeepsTheRealState() async throws {
        let controller = RecordingSleepController()
        let model = PocketModel(sleepController: controller, startMonitoring: false, awakePreferences: preferences)
        _ = await model.startAwake(duration: 600, display: false)
        await controller.setFailDisplayChange(true)

        await model.setAwakeDisplay(true)

        XCTAssertEqual(model.awakeSession?.keepDisplayAwake, false, "shows what the controller really holds")
        XCTAssertNotNil(model.awakeError)
    }

    func testEverySurfaceOffersTheSameDurations() {
        XCTAssertEqual(AwakeDurationChoice.all.map(\.seconds), [900, 1800, 3600, 7200, 14400, 28800, nil])
        XCTAssertEqual(Set(AwakeDurationChoice.all.map(\.id)).count, AwakeDurationChoice.all.count)
    }

    /// Regression: another process (a parallel test class, a second copy) writing the same defaults key made the
    /// quick toggle start that process's duration instead of the one chosen here.
    func testQuickToggleIgnoresADurationWrittenByAnotherProcess() async throws {
        let controller = RecordingSleepController()
        let model = PocketModel(sleepController: controller, startMonitoring: false, awakePreferences: preferences)
        _ = await model.startAwake(duration: 7200)
        await model.stopAwake()
        preferences.set(600.0, forKey: PocketModel.awakeLastDurationKey)

        await model.toggleAwake()
        let session = try XCTUnwrap(model.awakeSession)
        XCTAssertEqual(try XCTUnwrap(session.endsAt).timeIntervalSince(session.startedAt), 7200, accuracy: 1)
        await model.stopAwake()
    }

    func testQuickToggleReusesTheLastDurationAndStops() async throws {
        let controller = RecordingSleepController()
        let model = PocketModel(sleepController: controller, startMonitoring: false, awakePreferences: preferences)
        _ = await model.startAwake(duration: 7200)
        await model.stopAwake()

        await model.toggleAwake()
        let session = try XCTUnwrap(model.awakeSession)
        XCTAssertEqual(try XCTUnwrap(session.endsAt).timeIntervalSince(session.startedAt), 7200, accuracy: 1)

        await model.toggleAwake()
        XCTAssertNil(model.awakeSession)

        _ = await model.startAwake(duration: nil)
        await model.stopAwake()
        await model.toggleAwake()
        XCTAssertNil(model.awakeSession?.endsAt, "until stopped is remembered too")
        XCTAssertNotNil(model.awakeSession)
    }

    func testBatteryProtectionEndsTheSessionAndSaysWhy() async throws {
        let defaults = temporaryDefaults()
        defaults.set(20, forKey: AwakeBatteryGuard.key)
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false, awakePreferences: preferences)
        _ = await model.startAwake(duration: nil)

        let charging = PowerSnapshot(source: "AC Power", batteryPresent: true, chargePercent: 15, isCharging: true, lowPowerMode: false)
        await model.stopAwakeIfBatteryLow(power: charging, defaults: defaults)
        XCTAssertNotNil(model.awakeSession, "charging is never a reason to stop")

        let draining = PowerSnapshot(source: "Battery Power", batteryPresent: true, chargePercent: 19, isCharging: false, lowPowerMode: false)
        await model.stopAwakeIfBatteryLow(power: draining, defaults: defaults)
        XCTAssertNil(model.awakeSession)
        XCTAssertNotNil(model.awakeError)
    }

    func testBatteryFloorStillEndsTheSessionWhileMonitoringIsPaused() async throws {
        let defaults = temporaryDefaults()
        defaults.set(20, forKey: AwakeBatteryGuard.key)
        let draining = PowerSnapshot(source: "Battery Power", batteryPresent: true, chargePercent: 15, isCharging: false, lowPowerMode: false)
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false, awakePreferences: preferences,
                                readPower: { draining })
        _ = await model.startAwake(duration: nil)
        model.paused = true

        await model.stopAwakeIfBatteryLow(defaults: defaults)
        XCTAssertNil(model.awakeSession, "a paused monitor's stale snapshot must not hide a drained battery")
    }
}
