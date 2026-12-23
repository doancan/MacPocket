import Foundation
import XCTest
@testable import MacPocketCore
@testable import MacPocketScreenshot
import MacPocketTestSupport

@MainActor
extension XCTestCase {
    /// A screenshot service with its own preferences and history that registers no shortcuts. It lives until the test
    /// ends: the models hold it unowned.
    func testScreenshotService(notify: @escaping @MainActor (_ message: String, _ symbol: String) -> Void = { _, _ in }) -> ScreenshotService {
        let history = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocketScreenshotTests-\(UUID().uuidString).json")
        let service = ScreenshotService(host: ScreenshotHost(notify: notify, makeHotKey: { _, _ in SilentHotKey() }, historyURL: history),
                                        defaults: temporaryDefaults())
        addTeardownBlock { @MainActor in _ = service }
        return service
    }
}

private final class SilentHotKey: ScreenshotHotKeyRegistering {
    func register(_ combo: KeyCombo) -> Bool { true }
    func unregister() {}
}
