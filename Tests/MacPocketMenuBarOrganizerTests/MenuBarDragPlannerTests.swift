import CoreGraphics
import XCTest
import MacPocketCore
@testable import MacPocketMenuBarOrganizer

/// Global top-left coordinates, the space AX frames and CGEvent locations share. The main display's menu bar
/// spans y 0...24; a display above it has negative y.
final class MenuBarDragPlannerTests: XCTestCase {
    private let pointer = CGPoint(x: 700, y: 500)
    private let bar = CGRect(x: 0, y: 0, width: 1_512, height: 982)
    private func item(_ x: CGFloat, width: CGFloat = 30, y: CGFloat = 0) -> CGRect { CGRect(x: x, y: y, width: width, height: 24) }

    func testMovingLeftDropsJustLeftOfTheAnchor() throws {
        let source = item(1_000), anchor = item(900)
        let plan = try MenuBarDragPlanner.plan(source: source, anchor: anchor, placement: .before, displayBounds: bar, pointer: pointer)
        XCTAssertEqual(plan.direction, .left)
        XCTAssertEqual(plan.target, CGPoint(x: 900 - MenuBarDragPlanner.edgeInset, y: 12))
        XCTAssertEqual(plan.events.first, MenuBarDragEvent(kind: .mouseDown, location: CGPoint(x: 1_015, y: 12), command: true))
        XCTAssertEqual(plan.events.last, MenuBarDragEvent(kind: .mouseUp, location: plan.target, command: true))
        XCTAssertEqual(plan.restorePointer, pointer)
    }

    func testMovingRightDropsJustRightOfTheAnchor() throws {
        let source = item(900), anchor = item(1_000)
        let plan = try MenuBarDragPlanner.plan(source: source, anchor: anchor, placement: .after, displayBounds: bar, pointer: pointer)
        XCTAssertEqual(plan.direction, .right)
        XCTAssertEqual(plan.target.x, 1_030 + MenuBarDragPlanner.edgeInset)
    }

    func testBeforeAnItemOnTheRightTargetsItsLeftEdge() throws {
        let plan = try MenuBarDragPlanner.plan(source: item(800), anchor: item(1_000), placement: .before, displayBounds: bar, pointer: pointer)
        XCTAssertEqual(plan.direction, .right)
        XCTAssertEqual(plan.target.x, 1_000 - MenuBarDragPlanner.edgeInset)
    }

    func testEveryEventHoldsCommandAndTheDragIsMonotonic() throws {
        let plan = try MenuBarDragPlanner.plan(source: item(1_200), anchor: item(400), placement: .before, displayBounds: bar, pointer: pointer)
        XCTAssertTrue(plan.events.allSatisfy(\.command))
        XCTAssertEqual(plan.events.filter { $0.kind == .mouseDown }.count, 1)
        XCTAssertEqual(plan.events.filter { $0.kind == .mouseUp }.count, 1)
        let drags = plan.events.filter { $0.kind == .mouseDragged }
        XCTAssertGreaterThanOrEqual(drags.count, MenuBarDragPlanner.minimumSteps)
        XCTAssertLessThanOrEqual(drags.count, MenuBarDragPlanner.maximumSteps)
        XCTAssertEqual(drags.map(\.location.x), drags.map(\.location.x).sorted(by: >), "moves steadily left")
        XCTAssertTrue(plan.events.allSatisfy { $0.location.y == 12 }, "stays on the menu bar")
        XCTAssertEqual(drags.last?.location, plan.target)
    }

    func testSecondaryDisplayAboveUsesThatMenuBar() throws {
        let display = CGRect(x: -400, y: -1_080, width: 1_920, height: 1_080)
        let plan = try MenuBarDragPlanner.plan(source: item(900, y: -1_080), anchor: item(600, y: -1_080), placement: .before,
                                               displayBounds: display, pointer: pointer)
        XCTAssertEqual(plan.target.y, -1_068)
        XCTAssertTrue(plan.events.allSatisfy { $0.location.y == -1_068 })
    }

    func testTargetIsClampedInsideTheDisplay() throws {
        let display = CGRect(x: -1_920, y: 0, width: 1_920, height: 1_080)
        let plan = try MenuBarDragPlanner.plan(source: item(-200), anchor: item(-1_920, width: 30), placement: .before,
                                               displayBounds: display, pointer: pointer)
        XCTAssertEqual(plan.target.x, -1_919)
    }

    func testInvalidFramesPostNothing() {
        let nan = CGRect(x: CGFloat.nan, y: 0, width: 30, height: 24)
        for (source, anchor) in [(nan, item(100)), (item(100), CGRect(x: 0, y: 0, width: 0, height: 24)), (item(100), CGRect.null),
                                 (CGRect(x: CGFloat.infinity, y: 0, width: 30, height: 24), item(10))] {
            XCTAssertThrowsError(try MenuBarDragPlanner.plan(source: source, anchor: anchor, placement: .before, displayBounds: bar, pointer: pointer)) {
                XCTAssertEqual($0 as? MenuBarDragPlanError, .invalidFrame)
            }
        }
        XCTAssertThrowsError(try MenuBarDragPlanner.plan(source: item(100), anchor: item(200), placement: .before, displayBounds: bar,
                                                         pointer: CGPoint(x: CGFloat.nan, y: 0))) {
            XCTAssertEqual($0 as? MenuBarDragPlanError, .invalidFrame)
        }
    }

    func testItemsOnDifferentMenuBarsCannotBeMovedTogether() {
        XCTAssertThrowsError(try MenuBarDragPlanner.plan(source: item(100), anchor: item(100, y: -1_080), placement: .before,
                                                         displayBounds: bar, pointer: pointer)) {
            XCTAssertEqual($0 as? MenuBarDragPlanError, .differentMenuBars)
        }
    }

    func testAlreadyInPlaceIsNotAMove() {
        XCTAssertThrowsError(try MenuBarDragPlanner.plan(source: item(100), anchor: item(134), placement: .before, displayBounds: bar, pointer: pointer)) {
            XCTAssertEqual($0 as? MenuBarDragPlanError, .alreadyInPlace)
        }
        XCTAssertThrowsError(try MenuBarDragPlanner.plan(source: item(134), anchor: item(100), placement: .after, displayBounds: bar, pointer: pointer)) {
            XCTAssertEqual($0 as? MenuBarDragPlanError, .alreadyInPlace)
        }
        XCTAssertThrowsError(try MenuBarDragPlanner.plan(source: item(100), anchor: item(100), placement: .after, displayBounds: bar, pointer: pointer)) {
            XCTAssertEqual($0 as? MenuBarDragPlanError, .alreadyInPlace)
        }
    }

    func testReleaseAfterAnInterruptionCarriesTheItemBackAndDropsItWhereItWas() throws {
        let plan = try MenuBarDragPlanner.plan(source: item(1_000), anchor: item(500), placement: .before, displayBounds: bar, pointer: pointer)
        XCTAssertEqual(plan.release(afterPosting: 0), [], "nothing pressed, nothing to release")
        let midway = plan.release(afterPosting: 3)
        let source = plan.events[0].location
        XCTAssertEqual(midway.map(\.kind), [.mouseDragged, .mouseUp, .flagsCleared])
        XCTAssertEqual(midway.map(\.location), [source, source, source], "a drop midway would leave the item between source and target")
        XCTAssertEqual(midway.map(\.command), [true, false, false], "the drag back stays a ⌘-drag; the button and ⌘ are then lifted")
        XCTAssertEqual(plan.release(afterPosting: plan.events.count).map(\.kind), [.flagsCleared], "the button is already up")
        XCTAssertEqual(plan.release(afterPosting: plan.events.count + 5).map(\.kind), [.flagsCleared])
    }

    func testVerificationComparesTheNewFrames() {
        XCTAssertTrue(MenuBarDragPlanner.isPlaced(source: item(870), anchor: item(900), placement: .before))
        XCTAssertFalse(MenuBarDragPlanner.isPlaced(source: item(1_000), anchor: item(900), placement: .before))
        XCTAssertTrue(MenuBarDragPlanner.isPlaced(source: item(1_040), anchor: item(1_000), placement: .after))
        XCTAssertFalse(MenuBarDragPlanner.isPlaced(source: item(100), anchor: item(100, y: -1_080), placement: .after), "other display")
    }
}
