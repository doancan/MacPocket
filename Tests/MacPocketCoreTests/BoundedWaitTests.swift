import XCTest
@testable import MacPocketCore

final class BoundedWaitTests: XCTestCase {
    func testReturnsTheResultOfWorkThatFinishesInTime() async {
        let value = await BoundedWait.run(limit: .seconds(5)) { 42 }
        XCTAssertEqual(value, 42)
    }

    func testGivesUpOnWorkThatNeverAnswers() async {
        let started = ContinuousClock.now
        let value = await BoundedWait.run(limit: .milliseconds(100)) { () -> Int in
            Thread.sleep(forTimeInterval: 2)
            return 1
        }
        XCTAssertNil(value)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(1.5))
    }
}
