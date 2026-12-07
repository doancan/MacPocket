import MacPocketCore
import XCTest
@testable import MacPocketApp

/// The menu walk and its cache against a fake menu tree; no Accessibility call reaches a real app.
final class AppCommandPerformerTests: XCTestCase {
    final class FakeItem {
        var title: String
        var enabled: Bool
        var children: [FakeItem]
        var valid = true
        var pressResult: AppMenuPressResult = .pressed
        var presses = 0
        var reads = 0
        init(_ title: String, enabled: Bool = true, _ children: [FakeItem] = []) {
            self.title = title; self.enabled = enabled; self.children = children
        }
    }

    final class FakeMenus: AppMenuAccess {
        var bars: [pid_t: FakeItem] = [:]
        var barReads = 0
        func menuBar(processID: pid_t) -> FakeItem? { barReads += 1; return bars[processID] }
        func node(_ element: FakeItem) -> AppMenuNode<FakeItem>? {
            element.reads += 1
            return element.valid ? .init(title: element.title, enabled: element.enabled, children: element.children) : nil
        }
        func press(_ element: FakeItem) -> AppMenuPressResult {
            element.presses += 1
            return element.valid ? element.pressResult : .stale
        }
    }

    private let pid: pid_t = 4242
    private var target: AppMenuCommandResolver<FakeMenus>.Target { .init(processID: pid, bundleID: "com.example.editor") }

    /// Bar > [Apple, File, View > (Navigators > Show Navigator, Show Sidebar), Window > Show Next Tab].
    private func menuBar(sidebarEnabled: Bool = true, nextTab: FakeItem = FakeItem("Show Next Tab")) -> (FakeItem, sidebar: FakeItem) {
        let sidebar = FakeItem("Show Sidebar", enabled: sidebarEnabled)
        let menu = { (title: String, items: [FakeItem]) in FakeItem(title, [FakeItem("", items)]) }
        let bar = FakeItem("", [
            menu("Apple", [FakeItem("Show Sidebar")]),
            menu("File", [FakeItem("New Window"), FakeItem("Show Sidebar Items")]),
            menu("View", [menu("Navigators", [FakeItem("Hide Navigator")]), sidebar]),
            menu("Window", [nextTab]),
        ])
        return (bar, sidebar)
    }

    func testPressesTheEnabledItemAndSkipsTheAppleMenu() {
        let menus = FakeMenus()
        let (bar, sidebar) = menuBar()
        menus.bars[pid] = bar
        var resolver = AppMenuCommandResolver(access: menus)
        XCTAssertEqual(resolver.perform(.leftSidebar, on: target), .pressed)
        XCTAssertEqual(sidebar.presses, 1)
        XCTAssertEqual(bar.children[0].children[0].children[0].presses, 0, "the Apple menu is never searched")
        XCTAssertEqual(bar.children[0].reads, 0)
    }

    func testReachesItemsInsideASubmenu() {
        let menus = FakeMenus()
        let (bar, sidebar) = menuBar(sidebarEnabled: false)
        menus.bars[pid] = bar
        var resolver = AppMenuCommandResolver(access: menus)
        // With "Show Sidebar" disabled, "Hide Navigator" (View > Navigators) is the enabled match.
        XCTAssertEqual(resolver.perform(.leftSidebar, on: target), .pressed)
        XCTAssertEqual(sidebar.presses, 0)
        XCTAssertEqual(bar.children[2].children[0].children[0].children[0].children[0].presses, 1)
    }

    func testDisabledOrMissingItemFallsBackToTheKeyOrNothing() {
        let menus = FakeMenus()
        let disabledTab = FakeItem("Show Next Tab", enabled: false)
        menus.bars[pid] = menuBar(nextTab: disabledTab).0
        var resolver = AppMenuCommandResolver(access: menus)
        XCTAssertEqual(resolver.perform(.nextTab, on: target), .keys(.init(keyCode: 48, modifiers: .control)))
        XCTAssertEqual(disabledTab.presses, 0)
        XCTAssertEqual(resolver.perform(.rightSidebar, on: target), .nothing, "no inspector item and no sidebar key")
        XCTAssertEqual(resolver.cachedCount, 0)
    }

    func testNoMenuBarOrOwnProcessUsesTheFallback() {
        let menus = FakeMenus()
        var resolver = AppMenuCommandResolver(access: menus)
        XCTAssertEqual(resolver.perform(.previousTab, on: target), .keys(.init(keyCode: 48, modifiers: [.control, .shift])))
        XCTAssertEqual(resolver.perform(.previousTab, on: .init(processID: nil, bundleID: nil)), .keys(.init(keyCode: 48, modifiers: [.control, .shift])))
        XCTAssertEqual(menus.barReads, 1, "MacPocket's own menus are never read")
    }

    func testKeyPresetSkipsTheMenus() {
        let menus = FakeMenus()
        menus.bars[pid] = menuBar().0
        var resolver = AppMenuCommandResolver(access: menus)
        XCTAssertEqual(resolver.perform(.leftSidebar, on: .init(processID: pid, bundleID: "com.microsoft.VSCode")),
                       .keys(.init(keyCode: 11, modifiers: .command)))
        XCTAssertEqual(menus.barReads, 0)
    }

    func testCachedItemIsReusedAfterItsTitleToggles() {
        let menus = FakeMenus()
        let (bar, sidebar) = menuBar()
        menus.bars[pid] = bar
        var resolver = AppMenuCommandResolver(access: menus)
        XCTAssertEqual(resolver.perform(.leftSidebar, on: target), .pressed)
        sidebar.title = "Hide Sidebar"
        XCTAssertEqual(resolver.perform(.leftSidebar, on: target), .pressed)
        XCTAssertEqual(sidebar.presses, 2)
        XCTAssertEqual(menus.barReads, 1, "the second press walks no menus")
    }

    func testCachedItemThatChangedMeaningIsNotPressed() {
        let menus = FakeMenus()
        let (bar, sidebar) = menuBar()
        menus.bars[pid] = bar
        var resolver = AppMenuCommandResolver(access: menus)
        XCTAssertEqual(resolver.perform(.leftSidebar, on: target), .pressed)
        sidebar.title = "Enter Full Screen"
        XCTAssertEqual(resolver.perform(.leftSidebar, on: target), .pressed, "the walk finds Hide Navigator instead")
        XCTAssertEqual(sidebar.presses, 1)
        XCTAssertEqual(menus.barReads, 2)
    }

    func testStaleCachedPressReResolvesOnce() {
        let menus = FakeMenus()
        let (bar, sidebar) = menuBar()
        menus.bars[pid] = bar
        var resolver = AppMenuCommandResolver(access: menus)
        XCTAssertEqual(resolver.perform(.leftSidebar, on: target), .pressed)
        // The app rebuilt its menu: the cached element still reads, but pressing it reports a stale element.
        sidebar.pressResult = .stale
        let rebuilt = FakeItem("Show Sidebar")
        bar.children[2].children[0].children[1] = rebuilt
        XCTAssertEqual(resolver.perform(.leftSidebar, on: target), .pressed)
        XCTAssertEqual(rebuilt.presses, 1)
        // Every candidate stale: one retry, then nothing; never a loop.
        rebuilt.pressResult = .stale
        let navigator = bar.children[2].children[0].children[0].children[0].children[0]
        navigator.pressResult = .stale
        let pressesBefore = rebuilt.presses + navigator.presses
        XCTAssertEqual(resolver.perform(.leftSidebar, on: target), .nothing)
        XCTAssertLessThanOrEqual(rebuilt.presses + navigator.presses - pressesBefore, 2)
    }

    func testUnconfirmedPressIsNeitherRetriedNorFollowedByAKey() {
        let menus = FakeMenus()
        let nextTab = FakeItem("Show Next Tab")
        nextTab.pressResult = .unconfirmed
        menus.bars[pid] = menuBar(nextTab: nextTab).0
        var resolver = AppMenuCommandResolver(access: menus)
        XCTAssertEqual(resolver.perform(.nextTab, on: target), .unconfirmed)
        XCTAssertEqual(nextTab.presses, 1)
        XCTAssertEqual(resolver.cachedCount, 0)
    }

    func testForgettingAProcessDropsOnlyItsItems() {
        let menus = FakeMenus()
        menus.bars[pid] = menuBar().0
        menus.bars[7] = menuBar().0
        var resolver = AppMenuCommandResolver(access: menus)
        _ = resolver.perform(.leftSidebar, on: target)
        _ = resolver.perform(.nextTab, on: target)
        _ = resolver.perform(.leftSidebar, on: .init(processID: 7, bundleID: nil))
        XCTAssertEqual(resolver.cachedCount, 3)
        resolver.forget(processID: pid)
        XCTAssertEqual(resolver.cachedCount, 1)
    }

    func testHungAppStopsTheWalkAfterAFewFailedReads() {
        let menus = FakeMenus()
        let hung = (0..<50).map { _ in FakeItem("Menu", [FakeItem("", [FakeItem("Show Sidebar")])]) }
        hung.forEach { $0.valid = false }
        let bar = FakeItem("", [FakeItem("Apple")] + hung)
        menus.bars[pid] = bar
        var resolver = AppMenuCommandResolver(access: menus)
        XCTAssertEqual(resolver.perform(.leftSidebar, on: target), .nothing)
        XCTAssertEqual(hung.map(\.reads).reduce(0, +), AppMenuCommandResolver<FakeMenus>.maximumFailedReads)
    }

    func testWalkIsBoundedInDepthAndCount() {
        let menus = FakeMenus()
        var deep = FakeItem("Show Sidebar")
        for _ in 0..<10 { deep = FakeItem("Sub", [deep]) }
        let wide = FakeItem("Wide", [FakeItem("", (0..<5_000).map { FakeItem("Item \($0)") } + [FakeItem("Show Sidebar")])])
        menus.bars[pid] = FakeItem("", [FakeItem("Apple"), deep, wide])
        var resolver = AppMenuCommandResolver(access: menus)
        XCTAssertEqual(resolver.perform(.leftSidebar, on: target), .nothing)
    }

    @MainActor func testOptionClickIsAMarkedLeftClickPairWithOption() {
        let events = SystemInputActions.optionClickEvents()
        XCTAssertEqual(events.map(\.type), [.leftMouseDown, .leftMouseUp])
        for event in events {
            XCTAssertTrue(event.flags.contains(.maskAlternate))
            XCTAssertEqual(event.getIntegerValueField(.mouseEventClickState), 1)
            XCTAssertEqual(event.getIntegerValueField(.eventSourceUserData), SystemInputActions.marker)
        }
    }
}
