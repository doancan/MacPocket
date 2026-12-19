import ApplicationServices
import XCTest
@testable import MacPocketCore

/// A catalog scan reads a window's attributes in one Accessibility round trip instead of one per attribute.
final class WindowAXAttributesTests: XCTestCase {
    private func axValue(_ point: CGPoint) -> AXValue {
        var copy = point
        return AXValueCreate(.cgPoint, &copy)!
    }
    private func axValue(_ size: CGSize) -> AXValue {
        var copy = size
        return AXValueCreate(.cgSize, &copy)!
    }
    private var failed: AXValue {
        var error = AXError.attributeUnsupported
        return AXValueCreate(.axError, &error)!
    }

    func testTheReadAsksForEveryAttributeOnce() {
        XCTAssertEqual(WindowAXAttributes.names, [kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute,
                                                  kAXCloseButtonAttribute, kAXTitleAttribute, kAXMinimizedAttribute, "AXFullScreen"])
    }

    func testValuesAreDecodedInTheRequestedOrder() throws {
        let closeButton = AXUIElementCreateApplication(1)
        let attributes = WindowAXAttributes(values: [
            kAXWindowRole as NSString, kAXStandardWindowSubrole as NSString,
            axValue(CGPoint(x: 10, y: 20)), axValue(CGSize(width: 300, height: 200)),
            closeButton, "Report" as NSString, NSNumber(value: true), NSNumber(value: false),
        ])
        XCTAssertEqual(attributes.role, kAXWindowRole)
        XCTAssertEqual(attributes.subrole, kAXStandardWindowSubrole)
        XCTAssertEqual(attributes.frame, CGRect(x: 10, y: 20, width: 300, height: 200))
        XCTAssertTrue(CFEqual(try XCTUnwrap(attributes.closeButton), closeButton))
        XCTAssertEqual(attributes.title, "Report")
        XCTAssertTrue(attributes.minimized)
        XCTAssertFalse(attributes.fullScreen)
    }

    /// An attribute the window does not have comes back as an error value in its slot; it reads as missing,
    /// as a failed single read did.
    func testAFailedAttributeReadsAsMissing() {
        let attributes = WindowAXAttributes(values: [
            kAXWindowRole as NSString, failed, axValue(CGPoint(x: 1, y: 2)), failed,
            failed, failed, failed, failed,
        ])
        XCTAssertEqual(attributes.role, kAXWindowRole)
        XCTAssertNil(attributes.subrole)
        XCTAssertNil(attributes.frame, "A frame needs both position and size")
        XCTAssertNil(attributes.closeButton)
        XCTAssertNil(attributes.title)
        XCTAssertFalse(attributes.minimized)
        XCTAssertFalse(attributes.fullScreen)
    }

    func testValuesOfTheWrongTypeOrAFailedCallReadAsMissing() {
        let wrongTypes = WindowAXAttributes(values: [
            NSNumber(value: 1), NSNumber(value: 1), axValue(CGSize(width: 1, height: 1)), axValue(CGPoint.zero),
            "not an element" as NSString, NSNumber(value: 1), "yes" as NSString, "yes" as NSString,
        ])
        XCTAssertNil(wrongTypes.role)
        XCTAssertNil(wrongTypes.subrole)
        XCTAssertNil(wrongTypes.frame)
        XCTAssertNil(wrongTypes.closeButton)
        XCTAssertNil(wrongTypes.title)
        XCTAssertFalse(wrongTypes.minimized)
        XCTAssertFalse(wrongTypes.fullScreen)
        for values in [nil, [kAXWindowRole as NSString]] as [[CFTypeRef]?] {
            let unreadable = WindowAXAttributes(values: values)
            XCTAssertNil(unreadable.role, "A failed or short answer leaves the window unread")
            XCTAssertNil(unreadable.frame)
        }
    }
}
