import XCTest
@testable import MacPocketApp

/// An imported limit the picker has no preset for still shows as the chosen entry instead of a blank menu.
@MainActor
final class AwakeAutomationLimitPickerTests: XCTestCase {
    private let english = Locale(identifier: "en_US")

    func testPresetLimitsNeedNoExtraEntry() {
        for minutes in AwakeAutomationView.presetLimitMinutes {
            XCTAssertNil(AwakeAutomationView.customLimitLabel(minutes: minutes, locale: english), "\(minutes)")
        }
    }

    func testAnImportedLimitGetsALabelOfItsOwn() {
        XCTAssertEqual(AwakeAutomationView.customLimitLabel(minutes: 180, locale: english), "3 hours")
        XCTAssertEqual(AwakeAutomationView.customLimitLabel(minutes: 90, locale: english), "1 hour, 30 minutes")
        XCTAssertEqual(AwakeAutomationView.customLimitLabel(minutes: 1, locale: english), "1 minute")
        XCTAssertEqual(AwakeAutomationView.customLimitLabel(minutes: 1_501, locale: english), "1 day, 1 hour, 1 minute")
        XCTAssertEqual(AwakeAutomationView.customLimitLabel(minutes: 10_079, locale: english), "6 days, 23 hours, 59 minutes")
    }
}
