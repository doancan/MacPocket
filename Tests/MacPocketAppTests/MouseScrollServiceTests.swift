import MacPocketCore
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

/// Fare Kaydırma once checked Accessibility only on start, on a settings change and when MacPocket came to the front,
/// and dropped a refused event tap without a word. These tests never touch real input: the tap is a fake.
@MainActor
final class MouseScrollServiceTests: XCTestCase {
    @MainActor private final class Fixture {
        var trusted = false
        var installs = 0
        var installSucceeds = true
    }

    private func service(_ fixture: Fixture) -> MouseScrollService {
        let defaults = temporaryDefaults()
        var settings = MouseScrollSettings.load(from: defaults)
        settings.enabled = true
        settings.save(to: defaults)
        return MouseScrollService(defaults: defaults, isTrusted: { fixture.trusted },
                                  tapInstaller: { _ in fixture.installs += 1; return fixture.installSucceeds })
    }

    func testAccessibilityGrantedInTheBackgroundTakesEffectWithoutActivatingMacPocket() {
        let fixture = Fixture()
        let service = service(fixture)
        service.start()
        defer { service.stopForModule() }
        XCTAssertEqual(fixture.installs, 0, "no tap without permission")

        fixture.trusted = true
        let installed = expectation(description: "tap installed")
        let poll = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated { if fixture.installs > 0 { installed.fulfill() } }
        }
        defer { poll.invalidate() }
        wait(for: [installed], timeout: 3)
    }

    func testARefusedTapIsReportedAndRetried() {
        let fixture = Fixture()
        fixture.trusted = true
        fixture.installSucceeds = false
        let service = service(fixture)
        service.start()
        defer { service.stopForModule() }
        XCTAssertNotNil(service.failure)
        XCTAssertEqual(fixture.installs, 1)

        service.configureTap()
        XCTAssertEqual(fixture.installs, 1, "the periodic check does not hammer a refused tap")

        fixture.installSucceeds = true
        service.retry()
        XCTAssertNil(service.failure)
        XCTAssertEqual(fixture.installs, 2)
    }

    func testTurningTheToolOffClearsTheFailure() {
        let fixture = Fixture()
        fixture.trusted = true
        fixture.installSucceeds = false
        let service = service(fixture)
        service.start()
        XCTAssertNotNil(service.failure)
        service.stopForModule()
        XCTAssertNil(service.failure)
    }
}
