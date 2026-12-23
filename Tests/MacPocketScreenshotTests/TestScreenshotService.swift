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

    /// Asks where to save, and leaves the clipboard, the speakers and the screen alone.
    func quietScreenshotSettings() -> ScreenshotSettings {
        var settings = ScreenshotSettings()
        settings.saveDestination = .ask
        settings.copyToClipboard = false
        settings.quickCopy = false
        settings.showOverlay = false
        settings.playSound = false
        return settings
    }

    /// A white picture.
    func testPicture(width: Int = 100, height: Int = 80) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }
}

private final class SilentHotKey: ScreenshotHotKeyRegistering {
    func register(_ combo: KeyCombo) -> Bool { true }
    func unregister() {}
}
