import XCTest
@testable import MacPocketCore
@testable import MacPocketWindowSwitcher

final class SwitcherSessionStateTests: XCTestCase {
    private func window(_ id: String, pid: Int32) -> SwitchableWindow {
        .init(id: id, processID: pid, application: "App \(pid)", title: id, applicationURL: nil,
              minimized: false, hidden: false, fullScreen: false, frontmost: false, windowAccessible: true,
              canClose: true, canMinimize: true, canFullScreen: true, launchedAt: nil, lastFocusedAt: nil)
    }

    private lazy var windows = [window("a", pid: 1), window("b", pid: 2), window("c", pid: 3), window("d", pid: 4)]

    func testANewStateIsClosedAndIgnoresInput() {
        var state = SwitcherSessionState()
        XCTAssertNil(state.sessionID)
        XCTAssertFalse(state.isPreparing)
        XCTAssertFalse(state.queue(.linear(1)))
        XCTAssertNil(state.pendingSelection(in: windows, columns: 2))
        XCTAssertEqual(state.requestCommit(cachedListUsable: true), .ignored)
        XCTAssertFalse(state.finishPreparation())
        XCTAssertEqual(state.phase, .idle)
    }

    func testOpeningStartsAfterTheApplicationInFrontInEitherDirection() {
        var state = SwitcherSessionState()
        let session = UUID()
        state.begin(session, foregroundPID: 1, backwards: false)
        XCTAssertEqual(state.sessionID, session)
        XCTAssertTrue(state.isPreparing)
        XCTAssertEqual(state.pendingSelection(in: windows, columns: 2), "b")
        state.begin(session, foregroundPID: 1, backwards: true)
        XCTAssertEqual(state.pendingSelection(in: windows, columns: 2), "d")
        state.begin(session, foregroundPID: nil, backwards: false)
        XCTAssertEqual(state.pendingSelection(in: windows, columns: 2), "a")
        XCTAssertNil(state.pendingSelection(in: [], columns: 2))
    }

    func testNavigationWhileWaitingIsReplayedInOrderOnTheFreshList() {
        var state = SwitcherSessionState()
        state.begin(UUID(), foregroundPID: 1, backwards: false)
        XCTAssertTrue(state.queue(.linear(1)))
        XCTAssertTrue(state.queue(.row(backwards: false)))
        // b → c, then the row below c in two columns wraps to the first row: a.
        XCTAssertEqual(state.pendingSelection(in: windows, columns: 2), "a")
        // The same intent replayed on a list that changed during the scan.
        let fresh = [window("x", pid: 9), window("a", pid: 1), window("b", pid: 2)]
        XCTAssertEqual(state.pendingSelection(in: fresh, columns: 3), "x")
    }

    func testAChoiceWhileWaitingWaitsForTheScanUnlessTheCachedListIsUsable() {
        var state = SwitcherSessionState()
        state.begin(UUID(), foregroundPID: 1, backwards: false)
        XCTAssertEqual(state.requestCommit(cachedListUsable: true), .now)
        XCTAssertFalse(state.finishPreparation(), "a choice made on the cached list does not wait")

        state.begin(UUID(), foregroundPID: 1, backwards: false)
        XCTAssertEqual(state.requestCommit(cachedListUsable: false), .whenReady)
        XCTAssertTrue(state.isPreparing)
        XCTAssertTrue(state.finishPreparation())
        XCTAssertFalse(state.isPreparing)
    }

    func testFinishingTheScanMakesTheSessionReadyToMoveAndChooseDirectly() {
        var state = SwitcherSessionState()
        let session = UUID()
        state.begin(session, foregroundPID: 1, backwards: false)
        XCTAssertFalse(state.finishPreparation())
        XCTAssertEqual(state.phase, .ready(session: session))
        XCTAssertFalse(state.queue(.linear(1)))
        XCTAssertNil(state.pendingSelection(in: windows, columns: 2))
        XCTAssertEqual(state.requestCommit(cachedListUsable: false), .now)
    }

    func testARescanKeepsTheSelectedWindowAndStartsWithNoQueuedInput() {
        var state = SwitcherSessionState()
        let session = UUID()
        state.begin(session, foregroundPID: 1, backwards: false)
        _ = state.queue(.linear(2))
        _ = state.finishPreparation()
        state.rescan(retaining: "c")
        XCTAssertEqual(state.sessionID, session)
        XCTAssertTrue(state.isPreparing)
        XCTAssertEqual(state.pendingSelection(in: windows, columns: 2), "c")
        XCTAssertEqual(state.pendingSelection(in: [window("a", pid: 1), window("b", pid: 2)], columns: 2), "a",
                       "a selected window that is gone falls back to the first one")
        XCTAssertFalse(state.finishPreparation())
    }

    func testARescanWhileWaitingKeepsTheOriginQueuedInputAndPendingChoice() {
        var state = SwitcherSessionState()
        state.begin(UUID(), foregroundPID: 1, backwards: false)
        _ = state.queue(.linear(1))
        XCTAssertEqual(state.requestCommit(cachedListUsable: false), .whenReady)
        state.rescan(retaining: "a")
        XCTAssertEqual(state.pendingSelection(in: windows, columns: 2), "c")
        XCTAssertTrue(state.finishPreparation())
    }

    func testARescanWithoutASessionAndEndingCloseEverything() {
        var state = SwitcherSessionState()
        state.rescan(retaining: "a")
        XCTAssertEqual(state.phase, .idle)
        state.beginReady(UUID())
        XCTAssertNotNil(state.sessionID)
        XCTAssertFalse(state.isPreparing)
        state.end()
        XCTAssertEqual(state.phase, .idle)
        XCTAssertNil(state.sessionID)
    }
}
