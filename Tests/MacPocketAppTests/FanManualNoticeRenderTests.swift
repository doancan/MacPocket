import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of the manual-fans notice the menu bar panel shows, in both appearances. Opt-in
/// (`MACPOCKET_RENDER_DIR`).
@MainActor
final class FanManualNoticeRenderTests: XCTestCase {
    func testManualNoticeRendersInLightAndDark() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let service = FanControlService.shared
        let saved = UserDefaults.standard.object(forKey: "MacPocket.fan.profile")
        addTeardownBlock { @MainActor in
            service.profile = .system
            if let saved { UserDefaults.standard.set(saved, forKey: "MacPocket.fan.profile") }
            else { UserDefaults.standard.removeObject(forKey: "MacPocket.fan.profile") }
        }
        service.profile = .fixed(percent: 60)
        try PageRenderHarness.render(FanManualNotice().padding(), name: "fan-manual-notice", into: directory,
                                     variants: [.init(name: "light", width: 360, height: 80, dark: false),
                                                .init(name: "dark", width: 360, height: 80, dark: true)])
    }
}
