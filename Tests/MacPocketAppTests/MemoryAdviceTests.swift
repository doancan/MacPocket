@testable import MacPocketApp
import XCTest

final class MemoryAdviceTests: XCTestCase {
    func testAdviceFollowsThePressure() {
        XCTAssertEqual(MemoryAdvice(pressureLevel: nil), .unknown)
        XCTAssertEqual(MemoryAdvice(pressureLevel: 1), .notNeeded)
        XCTAssertEqual(MemoryAdvice(pressureLevel: 0), .notNeeded)
        XCTAssertEqual(MemoryAdvice(pressureLevel: 2), .closeApplications)
        XCTAssertEqual(MemoryAdvice(pressureLevel: 4), .closeApplications)
    }
}
