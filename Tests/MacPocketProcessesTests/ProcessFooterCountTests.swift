import XCTest
@testable import MacPocketProcesses

final class ProcessFooterCountTests: XCTestCase {
    /// The footer says how many rows are shown out of how many processes; the breakdown is in the help text.
    func testTheFooterCountsRowsAndProcessesAndExplainsTheRestInItsHelp() {
        let count = ProcessFooterCount(shownRows: 60, ownProcesses: 480, otherUserProcesses: 211, unreadable: 3)
        XCTAssertEqual(count.text, String(localized: "\(60) satır · \(691) süreç"))
        XCTAssertEqual(count.help, String(localized: "\(480) sürecin kullanımı okunuyor; diğer hesapların \(211) sürecinin yalnız CPU kullanımı okunabiliyor. \(3) süreç ölçüm sırasında kapandı ya da okunamadı."))
    }

    func testNothingUnreadableLeavesThatSentenceOut() {
        let count = ProcessFooterCount(shownRows: 5, ownProcesses: 5, otherUserProcesses: 0, unreadable: 0)
        XCTAssertEqual(count.text, String(localized: "\(5) satır · \(5) süreç"))
        XCTAssertEqual(count.help, String(localized: "\(5) sürecin kullanımı okunuyor; diğer hesapların \(0) sürecinin yalnız CPU kullanımı okunabiliyor."))
    }
}
