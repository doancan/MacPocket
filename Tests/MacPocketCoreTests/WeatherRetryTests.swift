import XCTest
@testable import MacPocketCore

final class WeatherRetryTests: XCTestCase {
    private func delay(_ error: WeatherSourceError, _ failures: Int, _ source: WeatherSource) -> TimeInterval {
        WeatherRetry.delay(after: error, failures: failures, source: source)
    }

    func testTransientFailuresRetryQuicklyWithGrowingWaits() {
        XCTAssertEqual((1...5).map { delay(.unavailable, $0, .openMeteo) }, [60, 120, 300, 900, 900])
        XCTAssertEqual(delay(.invalidResponse, 1, .metNorway), 60)
    }

    func testRetryNeverWaitsLongerThanTheRefreshInterval() {
        for source in WeatherSource.catalog {
            for failures in 1...10 {
                XCTAssertLessThanOrEqual(delay(.unavailable, failures, source), source.refreshInterval)
            }
        }
    }

    func testKeyedProvidersStartAtFiveMinutes() {
        XCTAssertEqual((1...4).map { delay(.unavailable, $0, .weatherAPI) }, [300, 300, 300, 900])
    }

    func testRefusalsWaitTheWholeRefreshInterval() {
        XCTAssertEqual(delay(.rateLimited, 1, .openMeteo), 3_600)
        XCTAssertEqual(delay(.authentication, 1, .tomorrow), 3_600)
        XCTAssertEqual(delay(.rateLimited, 1, .metNorway), 10_800)
    }

    func testAFailureCountBelowOneIsTreatedAsTheFirstFailure() {
        XCTAssertEqual(delay(.unavailable, 0, .openMeteo), 60)
    }
}
