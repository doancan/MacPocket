import Combine
import MacPocketCore
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

@MainActor
final class MouseButtonServiceTests: XCTestCase {
    /// The permission check runs every second while the tool is on; when nothing changed it must not publish,
    /// or the Fare Tuşları page redraws its whole body every second.
    func testAnUnchangedPermissionCheckPublishesNothing() {
        let service = MouseButtonService(defaults: temporaryDefaults(), usesHardware: false)
        service.settings.enabled = true
        service.start()
        defer { service.stopForModule() }
        var changes = 0
        let subscription = service.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }
        for _ in 0..<3 { service.refreshPermission() }
        XCTAssertEqual(changes, 0)
    }
}
