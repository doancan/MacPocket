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
        var alternate = false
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
            return element.valid ? .init(title: element.title, enabled: element.enabled, isAlternate: element.alternate, children: element.children) : nil
        }
        func press(_ element: FakeItem) -> AppMenuPressResult {
            element.presses += 1
            return element.valid ? element.pressResult : .stale
        }
    }

    private let pid: pid_t = 4242
    private var target: AppCommandTarget { .init(processID: pid, bundleID: "com.example.editor") }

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
        XCTAssertEqual(resolver.perform(.previousTab, on: .init(processID: pid, bundleID: nil, readsMenus: false)), .keys(.init(keyCode: 48, modifiers: [.control, .shift])))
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

    func testAMissIsRememberedForItsLifetimeThenWalkedAgain() {
        let menus = FakeMenus()
        let disabledTab = FakeItem("Show Next Tab", enabled: false)
        menus.bars[pid] = menuBar(nextTab: disabledTab).0
        var clock: TimeInterval = 100
        var resolver = AppMenuCommandResolver(access: menus, now: { clock })
        let fallback = AppMenuCommandResolver<FakeMenus>.Outcome.keys(.init(keyCode: 48, modifiers: .control))
        XCTAssertEqual(resolver.perform(.nextTab, on: target), fallback)
        XCTAssertEqual(menus.barReads, 1)
        XCTAssertEqual(resolver.missCount, 1, "a disabled-only match is a miss")
        clock += AppMenuCommandResolver<FakeMenus>.missLifetime - 0.1
        XCTAssertEqual(resolver.perform(.nextTab, on: target), fallback)
        XCTAssertEqual(menus.barReads, 1, "inside the lifetime no menu is walked")
        XCTAssertEqual(disabledTab.reads, 1)

        clock += 0.2
        disabledTab.enabled = true
        XCTAssertEqual(resolver.perform(.nextTab, on: target), .pressed, "after the lifetime the menus are walked again")
        XCTAssertEqual(menus.barReads, 2)
        XCTAssertEqual(resolver.missCount, 0)
    }

    func testMissesAreKeptPerCommandAndForgottenWithTheProcess() {
        let menus = FakeMenus()
        menus.bars[pid] = menuBar(nextTab: FakeItem("Show Next Tab", enabled: false)).0
        var resolver = AppMenuCommandResolver(access: menus, now: { 0 })
        _ = resolver.perform(.nextTab, on: target)
        XCTAssertEqual(resolver.perform(.leftSidebar, on: target), .pressed, "another command still walks")
        XCTAssertEqual(menus.barReads, 2)
        resolver.forget(processID: pid)
        XCTAssertEqual(resolver.missCount, 0)
        XCTAssertEqual(resolver.cachedCount, 0)
        _ = resolver.perform(.nextTab, on: target)
        XCTAssertEqual(menus.barReads, 3, "a quit app's misses do not outlive it")
    }

    func testAlternateItemsNeverMatch() {
        let menus = FakeMenus()
        // Finder's File menu: "Get Info" with "Show Inspector" as its ⌥ alternate.
        let inspector = FakeItem("Show Inspector")
        inspector.alternate = true
        menus.bars[pid] = FakeItem("", [FakeItem("Apple"), FakeItem("File", [FakeItem("", [FakeItem("Get Info"), inspector])])])
        var resolver = AppMenuCommandResolver(access: menus)
        XCTAssertEqual(resolver.perform(.rightSidebar, on: target), .nothing)
        XCTAssertEqual(inspector.presses, 0)
        inspector.alternate = false
        var fresh = AppMenuCommandResolver(access: menus)
        XCTAssertEqual(fresh.perform(.rightSidebar, on: target), .pressed, "the same item as a primary one matches")
        inspector.alternate = true
        XCTAssertEqual(fresh.perform(.rightSidebar, on: target), .nothing, "a cached item that became an alternate is not pressed")
        XCTAssertEqual(inspector.presses, 1)
    }

    func testFinderPresetPressesThePreviewItem() {
        let menus = FakeMenus()
        let preview = FakeItem("Show Preview")
        let inspector = FakeItem("Show Inspector")
        menus.bars[pid] = FakeItem("", [FakeItem("Apple"), FakeItem("View", [FakeItem("", [inspector, preview])])])
        var resolver = AppMenuCommandResolver(access: menus)
        XCTAssertEqual(resolver.perform(.rightSidebar, on: .init(processID: pid, bundleID: "com.apple.finder")), .pressed)
        XCTAssertEqual(preview.presses, 1)
        XCTAssertEqual(inspector.presses, 0)
    }

    func testAWalkCutShortByFailedReadsIsNotRememberedAsAMiss() {
        let menus = FakeMenus()
        let (bar, _) = menuBar(sidebarEnabled: false)
        let file = bar.children[1]
        file.valid = false
        menus.bars[pid] = bar
        var resolver = AppMenuCommandResolver(access: menus, now: { 0 })
        // One unreadable menu: the walk finishes, but cannot say the item is absent.
        XCTAssertEqual(resolver.perform(.rightSidebar, on: target), .nothing)
        XCTAssertEqual(resolver.missCount, 0)
        _ = resolver.perform(.rightSidebar, on: target)
        XCTAssertEqual(menus.barReads, 2, "the next press looks again")
        // No menu bar answer at all.
        menus.bars[pid] = nil
        _ = resolver.perform(.rightSidebar, on: target)
        XCTAssertEqual(resolver.missCount, 0)
        // A complete walk that finds nothing is remembered.
        file.valid = true
        menus.bars[pid] = bar
        _ = resolver.perform(.rightSidebar, on: target)
        XCTAssertEqual(resolver.missCount, 1)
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
        XCTAssertEqual(resolver.missCount, 0, "an abandoned walk is not a miss")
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

    /// Executes on the performer's queue; the first request holds the queue until the test releases it.
    final class GatedExecutor: AppCommandExecuting, @unchecked Sendable {
        let gate = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var executed: [AppCommandRequest] = []
        var onExecute: (Int) -> Void = { _ in }
        func execute(_ request: AppCommandRequest) {
            let count = lock.withLock { executed.append(request); return executed.count }
            if count == 1 { gate.wait() }
            onExecute(count)
        }
        func forget(processID: pid_t) {}
    }

    func testRotationStepsQueuedBehindASlowAppAllRun() {
        let executor = GatedExecutor()
        let performer = AppCommandPerformer(executor: executor)
        let target = AppCommandTarget(processID: pid, bundleID: nil)
        let done = expectation(description: "every step ran")
        executor.onExecute = { if $0 == 12 { done.fulfill() } }
        performer.submit(.keys(KeyPost(combo: .init(keyCode: 36, modifiers: []))))
        for _ in 0..<10 { performer.submit(.command(.nextTab, target)) }
        performer.submit(.command(.leftSidebar, target))
        executor.gate.signal()
        wait(for: [done], timeout: 5)
        let executed = executor.lock.withLock { executor.executed }
        XCTAssertEqual(executed.filter { $0 == .command(.nextTab, target) }.count, 10)
        XCTAssertEqual(executed.last, .command(.leftSidebar, target), "order is kept")
    }

    func testKeysKeepTheOrderTheyWereSubmittedIn() {
        let executor = GatedExecutor()
        let performer = AppCommandPerformer(executor: executor)
        let a = AppCommandRequest.keys(KeyPost(combo: .init(keyCode: 0, modifiers: .command), character: "a"))
        let b = AppCommandRequest.keys(KeyPost(combo: .init(keyCode: 11, modifiers: .command)))
        let done = expectation(description: "all keys ran")
        executor.onExecute = { if $0 == 5 { done.fulfill() } }
        for request in [a, b, a, a, b] { performer.submit(request) }
        executor.gate.signal()
        wait(for: [done], timeout: 5)
        XCTAssertEqual(executor.lock.withLock { executor.executed }, [a, b, a, a, b])
    }

    // MARK: - Executor

    private final class Recorder {
        var posted: [KeyPost] = []
        var clicked: [Int] = []
        var frontmost: pid_t? = 4242
        var focused: TypingGuard.FocusedElement?
        var secure = false
        var focusReads = 0
    }

    private func executor(_ recorder: Recorder, menus: FakeMenus = FakeMenus()) -> AppCommandExecutor<FakeMenus> {
        AppCommandExecutor(access: menus, environment: .init(
            frontmostProcessID: { recorder.frontmost },
            focusedElement: { recorder.focusReads += 1; return recorder.focused },
            secureInputEnabled: { recorder.secure },
            post: { recorder.posted.append($0) },
            postMouseButton: { recorder.clicked.append($0) }))
    }

    func testFallbackKeyIsSkippedWhenAnotherAppCameForward() {
        let recorder = Recorder()
        let executor = executor(recorder)
        executor.execute(.command(.nextTab, target))
        XCTAssertEqual(recorder.posted, [KeyPost(combo: .init(keyCode: 48, modifiers: .control))])
        recorder.frontmost = 99
        executor.execute(.command(.nextTab, target))
        executor.execute(.command(.leftSidebar, .init(processID: pid, bundleID: "com.microsoft.VSCode")))
        XCTAssertEqual(recorder.posted.count, 1, "neither the fallback nor a preset key reaches the wrong app")
    }

    /// An app without a Back/Forward menu item gets the mouse's own back or forward button, never ⌘[; another app
    /// that came forward meanwhile gets nothing.
    func testBackWithoutAMenuItemClicksTheMouseBackButton() {
        let recorder = Recorder()
        let executor = executor(recorder)
        executor.execute(.command(.back, target))
        executor.execute(.command(.forward, target))
        XCTAssertEqual(recorder.clicked, [3, 4])
        XCTAssertTrue(recorder.posted.isEmpty)
        recorder.frontmost = 99
        executor.execute(.command(.back, target))
        XCTAssertEqual(recorder.clicked, [3, 4])
    }

    /// A trackpad has no back button to stand in for. Its gestures keep the ⌘[ and ⌘] they always sent where the
    /// menus have no title MacPocket knows, such as Safari in German (Verlauf > Zurück), which ignores mouse button 4.
    func testATrackpadBackWithoutAKnownMenuItemSendsCommandBracket() {
        let recorder = Recorder()
        let menus = FakeMenus()
        let menu = { (title: String, items: [FakeItem]) in FakeItem(title, [FakeItem("", items)]) }
        let zurueck = FakeItem("Zurück")
        menus.bars[pid] = FakeItem("", [menu("Apple", []), menu("Verlauf", [zurueck])])
        let trackpad = AppCommandTarget(processID: pid, bundleID: "com.apple.Safari", navigationFallback: .keys)
        let executor = executor(recorder, menus: menus)
        executor.execute(.command(.back, trackpad))
        executor.execute(.command(.forward, trackpad))
        let back = KeyPost(combo: .init(keyCode: 33, modifiers: .command), character: "[")
        let forward = KeyPost(combo: .init(keyCode: 30, modifiers: .command), character: "]")
        XCTAssertEqual(recorder.posted, [back, forward])
        XCTAssertTrue(recorder.clicked.isEmpty)
        recorder.frontmost = 99
        executor.execute(.command(.back, trackpad))
        XCTAssertEqual(recorder.posted.count, 2, "another app came forward")
    }

    /// The menu item still comes first for a trackpad gesture, and a disabled one still means there is nowhere to go.
    func testATrackpadBackPrefersTheMenuItem() {
        let recorder = Recorder()
        let menus = FakeMenus()
        let menu = { (title: String, items: [FakeItem]) in FakeItem(title, [FakeItem("", items)]) }
        let back = FakeItem("Back"), forward = FakeItem("Forward", enabled: false)
        menus.bars[pid] = FakeItem("", [menu("Apple", []), menu("History", [back, forward])])
        let trackpad = AppCommandTarget(processID: pid, bundleID: "com.apple.Safari", navigationFallback: .keys)
        let executor = executor(recorder, menus: menus)
        executor.execute(.command(.back, trackpad))
        executor.execute(.command(.forward, trackpad))
        XCTAssertEqual(back.presses, 1)
        XCTAssertTrue(recorder.posted.isEmpty)
        XCTAssertTrue(recorder.clicked.isEmpty)
    }

    @MainActor func testTrackpadGesturesUseTheKeyFallbackAndMouseButtonsTheButton() {
        XCTAssertEqual(SystemInputActions.trackpad.navigationFallback, .keys)
        XCTAssertEqual(SystemInputActions.shared.navigationFallback, .mouseButton)
    }

    /// Mail's Message > Forward writes a forwarded email: Back and Forward only count in navigation menus (History,
    /// Go, Navigate, View), so the forward button never starts a draft.
    func testBackAndForwardIgnoreSameTitledItemsOutsideNavigationMenus() {
        let recorder = Recorder()
        let menus = FakeMenus()
        let menu = { (title: String, items: [FakeItem]) in FakeItem(title, [FakeItem("", items)]) }
        let forwardEmail = FakeItem("Forward")
        let historyBack = FakeItem("Geri")
        menus.bars[pid] = FakeItem("", [menu("Apple", []), menu("Message", [forwardEmail]), menu("Geçmiş", [historyBack])])
        let executor = executor(recorder, menus: menus)
        executor.execute(.command(.forward, target))
        XCTAssertEqual(forwardEmail.presses, 0)
        XCTAssertEqual(recorder.clicked, [4])
        executor.execute(.command(.back, target))
        XCTAssertEqual(historyBack.presses, 1, "the Turkish History menu counts")
        XCTAssertEqual(recorder.clicked, [4])
    }

    /// A disabled Back item means the app has Back but cannot go back now: nothing happens (no stray mouse button),
    /// and the item is pressed as soon as it is enabled, without waiting out a remembered miss.
    func testADisabledBackItemDoesNothingAndIsPressedOnceEnabled() {
        let recorder = Recorder()
        let menus = FakeMenus()
        let menu = { (title: String, items: [FakeItem]) in FakeItem(title, [FakeItem("", items)]) }
        let back = FakeItem("Back", enabled: false)
        menus.bars[pid] = FakeItem("", [menu("Apple", []), menu("History", [back])])
        let executor = executor(recorder, menus: menus)
        executor.execute(.command(.back, target))
        XCTAssertTrue(recorder.clicked.isEmpty)
        XCTAssertEqual(back.presses, 0)
        back.enabled = true
        executor.execute(.command(.back, target))
        XCTAssertEqual(back.presses, 1)
        XCTAssertTrue(recorder.clicked.isEmpty)
    }

    @MainActor func testMouseButtonEventsAreAMarkedPairOfTheRequestedButton() {
        let events = SystemInputActions.mouseButtonEvents(number: 3)
        XCTAssertEqual(events.map(\.type), [.otherMouseDown, .otherMouseUp])
        XCTAssertEqual(events.map { $0.getIntegerValueField(.mouseEventButtonNumber) }, [3, 3])
        XCTAssertEqual(events.map { $0.getIntegerValueField(.eventSourceUserData) }, [SystemInputActions.marker, SystemInputActions.marker])
        XCTAssertTrue(SystemInputActions.mouseButtonEvents(number: 0).isEmpty, "never a primary click")
    }

    func testMenuItemIsPressedEvenIfFocusMovedOn() {
        let recorder = Recorder()
        recorder.frontmost = 99
        let menus = FakeMenus()
        let (bar, sidebar) = menuBar()
        menus.bars[pid] = bar
        executor(recorder, menus: menus).execute(.command(.leftSidebar, target))
        XCTAssertEqual(sidebar.presses, 1, "the press is aimed at the app the action was meant for")
        XCTAssertTrue(recorder.posted.isEmpty)
    }

    func testExecutorAppliesTheTypingGuardOnlyToCharacterKeys() {
        let recorder = Recorder()
        let executor = executor(recorder)
        let letter = KeyPost(combo: .init(keyCode: 0, modifiers: []))
        let enter = KeyPost(combo: .init(keyCode: 36, modifiers: []))
        recorder.focused = .init(role: "AXTextField", subrole: nil, isEditable: false)
        executor.execute(.keys(letter))
        executor.execute(.keys(enter))
        XCTAssertEqual(recorder.posted, [enter])
        XCTAssertEqual(recorder.focusReads, 1, "↩ needs no focus read")
        recorder.focused = .init(role: "AXButton", subrole: nil, isEditable: false)
        executor.execute(.keys(letter))
        recorder.secure = true
        executor.execute(.keys(letter))
        XCTAssertEqual(recorder.posted, [enter, letter], "secure input blocks the letter")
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
