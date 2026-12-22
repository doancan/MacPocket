import CoreGraphics
import XCTest
import MacPocketCore
@testable import MacPocketScreenshot

final class RecordingTargetPickerTests: XCTestCase {
    func testSelectionsBecomeRecordingTargets() {
        let rect = CGRect(x: 10, y: 20, width: 300, height: 200)
        XCTAssertEqual(RecordingTarget(selection: .area(display: 3, rect: rect)), .area(display: 3, rect: rect))
        XCTAssertEqual(RecordingTarget(selection: .window(77)), .window(77))
        // Return in the picker records the whole display under it.
        XCTAssertEqual(RecordingTarget(selection: .fullscreen(3)), .display(3))
    }

    @MainActor
    func testFocusGoesToThePickedWindowsAppOrBackToThePreviousApp() {
        let owners: [CGWindowID: pid_t] = [77: 501]
        let owner = { (window: CGWindowID) in owners[window] }
        XCTAssertEqual(RecordingTargetPicker.appToActivate(after: .window(77), previous: 300, windowOwner: owner), 501)
        XCTAssertEqual(RecordingTargetPicker.appToActivate(after: .window(78), previous: 300, windowOwner: owner), 300)
        XCTAssertEqual(RecordingTargetPicker.appToActivate(after: .area(display: 1, rect: .zero), previous: 300, windowOwner: owner), 300)
        // Esc: the app the person was in gets the focus back.
        XCTAssertEqual(RecordingTargetPicker.appToActivate(after: nil, previous: 300, windowOwner: owner), 300)
        XCTAssertNil(RecordingTargetPicker.appToActivate(after: nil, previous: nil, windowOwner: owner))
    }

    func testScreenshotOnlyChoicesRecordNothing() {
        XCTAssertNil(RecordingTarget(selection: .scrolling(display: 3, rect: CGRect(x: 0, y: 0, width: 100, height: 100))))
        XCTAssertNil(RecordingTarget(selection: .previousArea))
    }
}
