import Observation
@testable import MacPocketShared
import MacPocketTestSupport
import XCTest

final class LiquidGlassPreferenceTests: XCTestCase {
    func testOnUntilThePersonTurnsItOff() {
        let defaults = temporaryDefaults()
        XCTAssertTrue(LiquidGlass.isEnabled(in: defaults))
        defaults.set(false, forKey: LiquidGlass.preferenceKey)
        XCTAssertFalse(LiquidGlass.isEnabled(in: defaults))
        defaults.set(true, forKey: LiquidGlass.preferenceKey)
        XCTAssertTrue(LiquidGlass.isEnabled(in: defaults))
    }

    /// One shared value for every glass view: it follows the setting, and other defaults writes don't
    /// invalidate the views that read it.
    @MainActor
    func testSharedPreferenceFollowsTheSettingAndIgnoresOtherKeys() async {
        let defaults = temporaryDefaults()
        let preference = LiquidGlass.Preference(defaults: defaults)
        XCTAssertTrue(preference.isEnabled)

        let invalidations = Counter()
        withObservationTracking { _ = preference.isEnabled } onChange: { invalidations.increment() }

        defaults.set("dark", forKey: "MacPocket.appearance")
        preference.refresh()
        XCTAssertEqual(invalidations.value, 0)

        defaults.set(false, forKey: LiquidGlass.preferenceKey)
        let flipped = expectation(description: "the notification updates the shared value")
        Task { @MainActor in
            while preference.isEnabled { await Task.yield() }
            flipped.fulfill()
        }
        await fulfillment(of: [flipped], timeout: 2)
        XCTAssertFalse(preference.isEnabled)
        XCTAssertEqual(invalidations.value, 1)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
