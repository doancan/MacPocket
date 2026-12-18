import Combine
import XCTest
@testable import MacPocketCore
@testable import MacPocketApp

@MainActor
final class DiskHealthPollTests: XCTestCase {
    /// Only the temperature moves, and often not even that: an unchanged reading must not redraw the drive cards.
    func testAnUnchangedReadingIsNotPublishedAgain() async {
        let model = DiskHealthModel(read: { [] })
        var published = 0
        let subscription = model.$readings.dropFirst().sink { _ in published += 1 }
        defer { subscription.cancel() }
        for _ in 0..<3 { await model.refresh() }
        XCTAssertEqual(published, 0)
        XCTAssertTrue(model.loaded)
    }
}
