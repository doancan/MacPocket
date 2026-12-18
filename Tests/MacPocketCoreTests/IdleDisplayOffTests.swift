import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class IdleDisplayOffTests: XCTestCase {
    private func settings(enabled: Bool = true, minutes: Int = 5) -> IdleDisplayOffSettings {
        var value = IdleDisplayOffSettings()
        value.enabled = enabled
        value.minutes = minutes
        return value
    }
    private func session(keepDisplay: Bool = false, active: Bool = true) -> AwakeSession {
        AwakeSession(startedAt: Date(), endsAt: nil, keepDisplayAwake: keepDisplay, active: active)
    }

    func testDefaultsAreOffAndSettingsPersist() {
        let defaults = temporaryDefaults()
        XCTAssertFalse(IdleDisplayOffSettings.load(from: defaults).enabled)
        let saved = settings(minutes: 10)
        saved.save(to: defaults)
        XCTAssertEqual(IdleDisplayOffSettings.load(from: defaults), saved)
    }

    func testTheStoredPairReadsAsWhatTheDisplayDoes() {
        // The display hold wins over idle display-off, so both on reads as "stays on".
        XCTAssertEqual(AwakeDisplayChoice(keepsDisplayOn: true, idleOff: settings()), .staysOn)
        XCTAssertEqual(AwakeDisplayChoice(keepsDisplayOn: true, idleOff: settings(enabled: false)), .staysOn)
        XCTAssertEqual(AwakeDisplayChoice(keepsDisplayOn: false, idleOff: settings(minutes: 10)), .turnsOffWhenIdle(minutes: 10))
        XCTAssertEqual(AwakeDisplayChoice(keepsDisplayOn: false, idleOff: settings(enabled: false)), .followsSystem)
        // Minutes outside the menu read as the default, the threshold the policy uses.
        XCTAssertEqual(AwakeDisplayChoice(keepsDisplayOn: false, idleOff: settings(minutes: 7)), .turnsOffWhenIdle(minutes: 5))
    }

    func testEveryChoiceStoresAPairThatReadsBackAsIt() {
        for choice in AwakeDisplayChoice.all {
            for current in [settings(), settings(enabled: false, minutes: 30)] {
                let stored = choice.idleOff(updating: current)
                XCTAssertEqual(AwakeDisplayChoice(keepsDisplayOn: choice.keepsDisplayOn, idleOff: stored), choice)
            }
        }
        // Leaving idle display-off keeps the last minutes for the next time it is chosen.
        XCTAssertEqual(AwakeDisplayChoice.staysOn.idleOff(updating: settings(minutes: 15)), settings(enabled: false, minutes: 15))
    }

    func testInvalidMinutesFallBackToDefault() {
        XCTAssertEqual(settings(minutes: 0).thresholdSeconds, 300)
        XCTAssertEqual(settings(minutes: 99_999).thresholdSeconds, 300)
        XCTAssertEqual(settings(minutes: 1).thresholdSeconds, 60)
    }

    func testFiresOnlyAfterThresholdWhileSystemIsHeld() {
        var policy = IdleDisplayOffPolicy()
        XCTAssertFalse(policy.shouldSleepDisplay(settings(), idleSeconds: 299, session: session()))
        XCTAssertTrue(policy.shouldSleepDisplay(settings(), idleSeconds: 300, session: session()))
    }

    func testFiresOncePerIdlePeriodAndRearmsAfterInput() {
        var policy = IdleDisplayOffPolicy()
        XCTAssertTrue(policy.shouldSleepDisplay(settings(), idleSeconds: 301, session: session()))
        XCTAssertFalse(policy.shouldSleepDisplay(settings(), idleSeconds: 330, session: session()))
        XCTAssertFalse(policy.shouldSleepDisplay(settings(), idleSeconds: 2, session: session()))
        XCTAssertTrue(policy.shouldSleepDisplay(settings(), idleSeconds: 305, session: session()))
    }

    func testNeverFiresWithoutAnActiveSessionOrWhenDisplayIsHeldOrDisabled() {
        var policy = IdleDisplayOffPolicy()
        XCTAssertFalse(policy.shouldSleepDisplay(settings(), idleSeconds: 9_999, session: nil))
        XCTAssertFalse(policy.shouldSleepDisplay(settings(), idleSeconds: 9_999, session: session(active: false)))
        XCTAssertFalse(policy.shouldSleepDisplay(settings(), idleSeconds: 9_999, session: session(keepDisplay: true)))
        XCTAssertFalse(policy.shouldSleepDisplay(settings(enabled: false), idleSeconds: 9_999, session: session()))
    }

    func testUnreadableOrInvalidIdleTimeNeverFires() {
        var policy = IdleDisplayOffPolicy()
        XCTAssertFalse(policy.shouldSleepDisplay(settings(), idleSeconds: nil, session: session()))
        XCTAssertFalse(policy.shouldSleepDisplay(settings(), idleSeconds: .infinity, session: session()))
        XCTAssertFalse(policy.shouldSleepDisplay(settings(), idleSeconds: -1, session: session()))
    }

    func testEndingTheSessionRearmsForTheNextOne() {
        var policy = IdleDisplayOffPolicy()
        XCTAssertTrue(policy.shouldSleepDisplay(settings(), idleSeconds: 400, session: session()))
        XCTAssertFalse(policy.shouldSleepDisplay(settings(), idleSeconds: 410, session: nil))
        XCTAssertTrue(policy.shouldSleepDisplay(settings(), idleSeconds: 420, session: session()))
    }
}
