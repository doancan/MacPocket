import CoreLocation
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

/// Counts the requests; never asks macOS for a location.
private final class LocationManagerFixture: CLLocationManager {
    var requests = 0
    override var authorizationStatus: CLAuthorizationStatus { .authorizedAlways }
    override func requestLocation() { requests += 1 }
}

@MainActor final class NightLocationProviderTests: XCTestCase {
    private func requests(after error: CLError.Code, stillNeeded: Bool, expecting count: Int) async throws -> Int {
        let manager = LocationManagerFixture()
        let provider = NightLocationProvider(defaults: temporaryDefaults(), manager: manager, retryDelay: .milliseconds(10))
        provider.isStillNeeded = { stillNeeded }
        provider.request()
        XCTAssertEqual(manager.requests, 1)
        provider.locationManager(manager, didFailWithError: CLError(error))
        for _ in 0..<(count > 1 ? 200 : 20) where manager.requests < 2 { try await Task.sleep(for: .milliseconds(5)) }
        provider.cancel()
        return manager.requests
    }

    func testAFailedRequestIsRepeatedWhileTheLocationIsNeeded() async throws {
        let count = try await requests(after: .locationUnknown, stillNeeded: true, expecting: 2)
        XCTAssertEqual(count, 2)
    }

    func testAFailedRequestIsNotRepeatedWithoutNeedOrPermission() async throws {
        let unneeded = try await requests(after: .locationUnknown, stillNeeded: false, expecting: 1)
        XCTAssertEqual(unneeded, 1)
        let denied = try await requests(after: .denied, stillNeeded: true, expecting: 1)
        XCTAssertEqual(denied, 1)
    }
}
