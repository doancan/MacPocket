import XCTest
@testable import MacPocketCore

final class PowerWeekdaysTitleTests: XCTestCase {
    /// The calendar counts from Sunday and the schedule from Monday; a wrong offset would name every day one off.
    func testEveryDayHasItsWholeName() {
        XCTAssertEqual(PowerWeekdays.ordered.map { $0.title(locale: Locale(identifier: "en_US")) },
                       ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"])
        XCTAssertEqual(PowerWeekdays.ordered.map { $0.title(locale: Locale(identifier: "tr_TR")) },
                       ["Pazartesi", "Salı", "Çarşamba", "Perşembe", "Cuma", "Cumartesi", "Pazar"])
    }

    func testASetOfDaysHasNoSingleName() {
        XCTAssertEqual(PowerWeekdays.weekend.title(), "")
    }
}
