import MacPocketUI
import XCTest
@testable import MacPocketApp

final class PocketDensityCacheTests: XCTestCase {
    private var original = PocketDensity.comfortable

    override func setUp() {
        super.setUp()
        original = PocketDensity.current
    }

    override func tearDown() {
        PocketDensity.update(original)
        super.tearDown()
    }

    func testUpdateIsVisibleToSpacingImmediately() {
        PocketDensity.update(.compact)
        XCTAssertEqual(PocketSpacing.l, 12, accuracy: 0.001)
        XCTAssertEqual(PocketSpacing.page, 18, accuracy: 0.001)
        PocketDensity.update(.comfortable)
        XCTAssertEqual(PocketSpacing.l, 16, accuracy: 0.001)
        XCTAssertEqual(PocketSpacing.page, 24, accuracy: 0.001)
    }

    func testFixedStepsIgnoreDensity() {
        PocketDensity.update(.compact)
        XCTAssertEqual(PocketSpacing.s, 8)
    }
}
