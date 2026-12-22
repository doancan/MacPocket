import AppKit
import XCTest
@testable import MacPocketCore
@testable import MacPocketScreenshot

/// The save panel "Ask each time" opens after a capture.
@MainActor
final class ScreenshotSavePanelTests: XCTestCase {
    func testThePanelOpensOnTheSpaceInUseWithTheUsualName() {
        let folder = URL(fileURLWithPath: "/tmp/Captures", isDirectory: true)
        let panel = ScreenshotService.makeSavePanel(directory: folder, name: "Ekran Resmi 2026-12-22 10.00.00.jpg", format: .jpg)

        XCTAssertTrue(panel.collectionBehavior.contains(.moveToActiveSpace), "no switch to the Space of an earlier window")
        XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary), "shows over a full-screen app")
        XCTAssertEqual(panel.directoryURL?.standardizedFileURL, folder.standardizedFileURL)
        XCTAssertEqual(panel.nameFieldStringValue, "Ekran Resmi 2026-12-22 10.00.00.jpg")
        XCTAssertEqual(panel.allowedContentTypes.map(\.preferredFilenameExtension), ["jpeg"])
    }
}
