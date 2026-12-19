import XCTest
@testable import MacPocketCore
@testable import MacPocketWindowSwitcher

final class SwitcherSessionScopeTests: XCTestCase {
    private let launched = Date(timeIntervalSince1970: 1_000)

    private func window(_ id: String, pid: Int32, launchedAt: Date? = nil, display: UInt32 = 1, otherSpace: Bool = false) -> SwitchableWindow {
        var window = SwitchableWindow(id: id, processID: pid, application: "App \(pid)", title: id, applicationURL: nil,
            minimized: false, hidden: false, fullScreen: false, frontmost: false, windowAccessible: true, canClose: true,
            canMinimize: true, canFullScreen: true, launchedAt: launchedAt ?? launched, lastFocusedAt: nil, windowID: nil)
        window.displayID = display
        window.otherSpace = otherSpace
        return window
    }

    func testTheApplicationToggleKeepsTheSelectedWindowsAppAndGoesBack() {
        let windows = [window("a1", pid: 1), window("b1", pid: 2), window("a2", pid: 1)]
        var scope = SwitcherSessionScope()
        XCTAssertFalse(scope.isNarrowed)
        scope.toggleApplication(of: windows[2])
        XCTAssertEqual(scope.apply(windows).map(\.id), ["a1", "a2"])
        XCTAssertEqual(scope.localizedDescription, "App 1")
        scope.toggleApplication(of: windows[1])
        XCTAssertNil(scope.application, "a second press goes back to every application, whatever is selected")
        XCTAssertEqual(scope.apply(windows).map(\.id), ["a1", "b1", "a2"])
        scope.toggleApplication(of: nil)
        XCTAssertNil(scope.application, "nothing selected: nothing to narrow to")
    }

    func testAReusedProcessIDFromAnotherLaunchIsNotTheSameApplication() {
        var scope = SwitcherSessionScope()
        scope.toggleApplication(of: window("old", pid: 7))
        let reused = window("new", pid: 7, launchedAt: Date(timeIntervalSince1970: 2_000))
        XCTAssertEqual(scope.apply([window("old", pid: 7), reused]).map(\.id), ["old"])
    }

    func testLocationCyclesThroughThisDisplayOnlyWithMoreThanOneDisplay() {
        var scope = SwitcherSessionScope()
        var seen: [SwitcherSessionScope.Location] = []
        for _ in 0..<3 { scope.cycleLocation(displayCount: 2, base: WindowListFilter()); seen.append(scope.location) }
        XCTAssertEqual(seen, [.visibleSpaces, .currentDisplay, .all])
        seen = []
        for _ in 0..<2 { scope.cycleLocation(displayCount: 1, base: WindowListFilter()); seen.append(scope.location) }
        XCTAssertEqual(seen, [.visibleSpaces, .all])
    }

    func testALocationListsWhatItNamesOnTopOfTheShortcutsFilter() {
        var filter = WindowListFilter()
        filter.grouping = .onePerApplication
        filter.spaceScope = .notVisible
        var scope = SwitcherSessionScope()
        XCTAssertEqual(scope.narrowing(filter), filter)
        scope.cycleLocation(displayCount: 2, base: filter)
        XCTAssertEqual(scope.narrowing(filter).spaceScope, .visible, "the label says visible, so the list is")
        scope.cycleLocation(displayCount: 2, base: filter)
        XCTAssertTrue(scope.narrowing(filter).currentScreenOnly)
        XCTAssertEqual(scope.narrowing(filter).grouping, .onePerApplication)
        scope.toggleApplication(of: window("a", pid: 1))
        XCTAssertEqual(scope.narrowing(filter).grouping, .allWindows, "one application lists all of its windows")
    }

    func testStepsTheShortcutAlreadyAppliesAreSkipped() {
        var visibleOnly = WindowListFilter()
        visibleOnly.spaceScope = .visible
        var scope = SwitcherSessionScope()
        scope.cycleLocation(displayCount: 2, base: visibleOnly)
        XCTAssertEqual(scope.location, .currentDisplay, "visible Spaces would list the same windows")
        var thisDisplay = visibleOnly
        thisDisplay.currentScreenOnly = true
        scope = SwitcherSessionScope()
        scope.cycleLocation(displayCount: 2, base: thisDisplay)
        XCTAssertEqual(scope.location, .all, "nothing left to narrow")
        var screenOnly = WindowListFilter()
        screenOnly.currentScreenOnly = true
        scope = SwitcherSessionScope()
        scope.cycleLocation(displayCount: 2, base: screenOnly)
        XCTAssertEqual(scope.location, .visibleSpaces)
        scope.cycleLocation(displayCount: 2, base: screenOnly)
        XCTAssertEqual(scope.location, .all, "this display adds nothing to a shortcut that already lists only it")
    }

    func testTheNarrowedListThroughTheSharedFilterKeepsEveryWindowOfTheApplication() {
        let windows = [window("a1", pid: 1), window("b1", pid: 2), window("a2", pid: 1, display: 2), window("a3", pid: 1, otherSpace: true)]
        var base = WindowListFilter()
        base.grouping = .onePerApplication
        var scope = SwitcherSessionScope()
        scope.toggleApplication(of: windows[0])
        let context = WindowFilterContext(displayID: 1)
        func list() -> [String] {
            scope.apply(WindowFiltering.apply(windows, filter: scope.narrowing(base), context: context, order: .recent)).map(\.id).sorted()
        }
        XCTAssertEqual(list(), ["a1", "a2", "a3"])
        scope.cycleLocation(displayCount: 2, base: base)
        XCTAssertEqual(list(), ["a1", "a2"])
        scope.cycleLocation(displayCount: 2, base: base)
        XCTAssertEqual(list(), ["a1"])
        XCTAssertEqual(scope.localizedDescription, "App 1 · \(SwitcherSessionScope.Location.currentDisplay.localizedTitle)")
    }
}
