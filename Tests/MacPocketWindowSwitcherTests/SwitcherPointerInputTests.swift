import CoreGraphics
import XCTest
@testable import MacPocketCore
@testable import MacPocketWindowSwitcher

final class SwitcherPointerInputTests: XCTestCase {
    func testEachWheelNotchIsOneStepWhateverItsAcceleratedSize() {
        var stepper = SwitcherScrollStepper()
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: -1, precise: false)), 1, "scrolling down moves forward")
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: -6, precise: false)), 1)
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: 2, precise: false)), -1)
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: 0, precise: false)), 0)
    }

    func testTrackpadTravelIsCollectedIntoStepsAndKeepsTheRemainder() {
        var stepper = SwitcherScrollStepper()
        let step = SwitcherScrollStepper.preciseStep
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: -step * 0.6, precise: true, began: true)), 0)
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: -step * 0.6, precise: true)), 1)
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: -step * 0.8, precise: true)), 1, "0.2 left over plus 0.8")
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: -step * 2.5, precise: true)), 2)
    }

    func testReversingDropsTheTravelCollectedTheOtherWay() {
        var stepper = SwitcherScrollStepper()
        let step = SwitcherScrollStepper.preciseStep
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: -step * 0.9, precise: true)), 0)
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: step * 0.5, precise: true)), 0)
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: step * 0.5, precise: true)), -1)
    }

    func testMomentumIsIgnoredAndANewOrEndedGestureStartsFromZero() {
        var stepper = SwitcherScrollStepper()
        let step = SwitcherScrollStepper.preciseStep
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: -step * 0.9, precise: true)), 0)
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: -step * 5, precise: true, momentum: true)), 0)
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: -step * 0.2, precise: true, began: true)), 0, "began drops the 0.9")
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: -step * 0.7, precise: true, ended: true)), 0)
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 0, deltaY: -step * 0.5, precise: true)), 0, "ended dropped the 0.9")
    }

    func testTheDominantAxisDecidesSoHorizontalScrollingAlsoSteps() {
        var stepper = SwitcherScrollStepper()
        XCTAssertEqual(stepper.steps(for: .init(deltaX: -3, deltaY: 1, precise: false)), 1, "right is forward")
        XCTAssertEqual(stepper.steps(for: .init(deltaX: 3, deltaY: -1, precise: false)), -1)
        XCTAssertEqual(stepper.steps(for: .init(deltaX: .nan, deltaY: .nan, precise: true)), 0)
    }

    func testTheCardUnderAPointIsFoundFromTheFramesAndGapsHitNothing() {
        let frames = ["a": CGRect(x: 0, y: 0, width: 100, height: 80), "b": CGRect(x: 112, y: 0, width: 100, height: 80)]
        let viewport = CGRect(x: 0, y: 0, width: 300, height: 60)
        XCTAssertEqual(SwitcherCardHit.card(at: CGPoint(x: 150, y: 40), frames: frames, viewport: viewport), "b")
        XCTAssertEqual(SwitcherCardHit.card(at: CGPoint(x: 10, y: 10), frames: frames, viewport: viewport), "a")
        XCTAssertNil(SwitcherCardHit.card(at: CGPoint(x: 106, y: 40), frames: frames, viewport: viewport))
        XCTAssertNil(SwitcherCardHit.card(at: CGPoint(x: 10, y: 10), frames: [:], viewport: viewport))
        XCTAssertNil(SwitcherCardHit.card(at: CGPoint(x: 10, y: 70), frames: frames, viewport: viewport), "clipped by the scroll view")
        XCTAssertNil(SwitcherCardHit.card(at: CGPoint(x: 10, y: 10), frames: frames, viewport: nil), "no grid on screen")
    }
}
