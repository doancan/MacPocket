import XCTest
@testable import MacPocketApp

final class ShelfImageAdmissionTests: XCTestCase {
    func testASmallImageOnAFullShelfIsReportedAsFull() {
        XCTAssertEqual(ShelfImageAdmission.check(byteCount: 1_024, remainingCapacity: 0, preparing: 0), .full)
    }

    func testImagesStillBeingPreparedUseUpTheRoom() {
        XCTAssertEqual(ShelfImageAdmission.check(byteCount: 1_024, remainingCapacity: 2, preparing: 2), .full)
    }

    func testAnOversizedImageIsTooLargeWhenThereIsRoom() {
        XCTAssertEqual(ShelfImageAdmission.check(byteCount: ShelfImageAdmission.maximumBytes + 1, remainingCapacity: 5, preparing: 0), .tooLarge)
    }

    func testAnImageAtTheLimitWithRoomIsAccepted() {
        XCTAssertEqual(ShelfImageAdmission.check(byteCount: ShelfImageAdmission.maximumBytes, remainingCapacity: 1, preparing: 0), .ok)
    }

    func testAnOversizedImageOnAFullShelfIsReportedAsFull() {
        XCTAssertEqual(ShelfImageAdmission.check(byteCount: ShelfImageAdmission.maximumBytes + 1, remainingCapacity: 0, preparing: 0), .full)
    }
}
