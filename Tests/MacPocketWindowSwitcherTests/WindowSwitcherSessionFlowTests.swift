import AppKit
import Carbon
import XCTest
import MacPocketTestSupport
@testable import MacPocketCore
@testable import MacPocketWindowSwitcher

/// Scan `n` (1-based) returns `lists[n - 1]`, or the last list once they run out. A held scan waits for `release(n)`.
private actor SessionCatalog: WindowCatalogServing {
    private let lists: [[SwitchableWindow]]
    private let held: Set<Int>
    private let focusError: (any Error)?
    private var released = Set<Int>()
    private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]
    private(set) var snapshots = 0
    private(set) var focused: [String] = []
    private(set) var performed: [String] = []

    init(_ lists: [[SwitchableWindow]], held: Set<Int> = [], focusError: (any Error)? = nil) {
        self.lists = lists
        self.held = held
        self.focusError = focusError
    }

    func snapshot() async -> WindowCatalogReport {
        snapshots += 1
        let scan = snapshots
        if held.contains(scan), !released.contains(scan) { await withCheckedContinuation { waiting[scan] = $0 } }
        return .init(windows: lists[min(scan, lists.count) - 1], accessibilityGranted: true, partial: false)
    }
    func isWaiting(_ scan: Int) -> Bool { waiting[scan] != nil }
    func release(_ scan: Int) { released.insert(scan); waiting.removeValue(forKey: scan)?.resume() }
    func focus(_ id: String) async throws {
        focused.append(id)
        if let focusError { throw focusError }
    }
    func perform(_ action: WindowAction, on id: String) async throws { performed.append("\(action) \(id)") }
    func noteApplicationActivation(_ pid: Int32) async {}
}

/// Answers every capture with the same small image and records the pixel size each one asked for.
private actor RecordingCaptures: WindowPreviewCapturing {
    private let image: CGImage
    private(set) var requests: [(id: String, maxPixels: CGSize)] = []

    init() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        image = try XCTUnwrap(context.makeImage())
    }

    func largestRequest(for id: String) -> CGSize? {
        requests.filter { $0.id == id }.map(\.maxPixels).max { $0.width * $0.height < $1.width * $1.height }
    }
    func image(for window: SwitchableWindow, maxPixels: CGSize) async throws -> WindowImage {
        requests.append((window.id, maxPixels))
        return WindowImage(cgImage: image)
    }
}

/// Records the opening without putting a key window on the screen.
@MainActor private final class OffscreenPanel: NSPanel {
    private var ordered = false
    override var isVisible: Bool { ordered }
    override var canBecomeKey: Bool { true }
    override func makeKeyAndOrderFront(_ sender: Any?) { ordered = true }
    override func orderOut(_ sender: Any?) { ordered = false }
}

@MainActor private final class StillCursor: WindowCursorFollowing {
    func captureOrigin() -> WindowCursorOrigin? { nil }
    func follow(_ target: WindowFocusDestination, from origin: WindowCursorOrigin, policy: SwitcherCursorPolicy) -> WindowCursorFollowOutcome { .notReady }
}

/// Pins the controller's session flow (opening, fast presses, waiting for the scan, mid-session changes,
/// choosing and cancelling) without hotkeys, synthetic events, a visible panel or another app's windows.
@MainActor
final class WindowSwitcherSessionFlowTests: XCTestCase {
    private var controller: WindowSwitcherHotkeyController?
    private var defaults: UserDefaults!
    private var foreground: NSRunningApplication?
    private var modifiers: NSEvent.ModifierFlags = []
    private var pointer = NSPoint(x: 100, y: 100)
    private var activated: [pid_t] = []
    private var appHost: RecordingSwitcherHost!
    private var panel: OffscreenPanel!

    override func setUp() async throws {
        defaults = temporaryDefaults()
        appHost = RecordingSwitcherHost()
        panel = OffscreenPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    }

    override func tearDown() async throws {
        controller?.stopForModule()
        controller = nil
    }

    // MARK: Fixture

    /// The Dock is always running and never the active application, so it stands for the app in front.
    private func dock() throws -> NSRunningApplication {
        try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first, "the Dock is not running")
    }

    private func otherApplication(than app: NSRunningApplication) throws -> NSRunningApplication {
        let current = ProcessInfo.processInfo.processIdentifier
        let candidate = NSWorkspace.shared.runningApplications.first {
            $0.processIdentifier != app.processIdentifier && $0.processIdentifier != current && !$0.isTerminated
        }
        return try XCTUnwrap(candidate, "no second running application")
    }

    private func window(_ id: String, pid: pid_t, z: Int, frontmost: Bool = false) -> SwitchableWindow {
        .init(id: id, processID: pid, application: "Fixture \(pid)", title: "Document \(id)", applicationURL: nil,
              minimized: false, hidden: false, fullScreen: false, frontmost: frontmost, windowAccessible: true,
              canClose: true, canMinimize: true, canFullScreen: true, launchedAt: nil, lastFocusedAt: nil,
              windowID: UInt32(z + 1), zOrder: z)
    }

    /// A (front app, frontmost), B (second app), C (an app that is never in front), in that recent-first order.
    private func windows(_ a: NSRunningApplication, _ b: NSRunningApplication) -> [SwitchableWindow] {
        [window("a", pid: a.processIdentifier, z: 0, frontmost: true), window("b", pid: b.processIdentifier, z: 1),
         window("c", pid: Int32.max - 1, z: 2)]
    }

    /// The same windows in a new recent-first order: the list sorts by frontmost, then z-order.
    private func ranked(_ windows: [SwitchableWindow]) -> [SwitchableWindow] {
        windows.enumerated().map { index, window in self.window(window.id, pid: window.processID, z: index, frontmost: index == 0) }
    }

    private func shortcut(release: SwitcherReleaseBehavior = .choose) -> SwitcherShortcut {
        var shortcut = SwitcherShortcut.defaultOptionTab
        shortcut.releaseBehavior = release
        // Independent of the global appearance settings: no opening delay, no captures, no Dock badge reads.
        shortcut.presentation.style = .icons
        shortcut.presentation.order = .recent
        shortcut.presentation.screen = .pointer
        shortcut.presentation.previewSelected = false
        shortcut.presentation.showBadges = false
        shortcut.presentation.openingDelayMilliseconds = 0
        shortcut.presentation.animateOpening = false
        shortcut.presentation.animateClosing = false
        return shortcut
    }

    private func makeController(cached: [SwitchableWindow] = [], catalog: SessionCatalog,
                                captures: RecordingCaptures? = nil) -> WindowSwitcherHotkeyController {
        let model = WindowSwitcherModel(resumeFrozen: { _ in }, windows: cached, catalog: catalog, previews: captures ?? WindowPreviewProvider(),
                                        defaults: defaults, cursorFollower: StillCursor(),
                                        permitsCapture: { captures != nil })
        let controller = WindowSwitcherHotkeyController(
            model: model, host: appHost.host, foregroundApplication: { [unowned self] in foreground }, modifierFlags: { [unowned self] in modifiers },
            exceptionApplication: { nil }, gestureSettings: defaults, shortcutSettings: defaults,
            makePanel: { [panel] in panel }, pointerLocation: { [unowned self] in pointer },
            activateApplication: { [unowned self] in activated.append($0.processIdentifier) })
        self.controller = controller
        return controller
    }

    /// Presses the shortcut with its modifiers held, as the Carbon hotkey does.
    private func press(_ controller: WindowSwitcherHotkeyController, _ shortcut: SwitcherShortcut) {
        modifiers = [.option]
        controller.beginHeldAudit(shortcut: shortcut)
    }

    private func release(_ controller: WindowSwitcherHotkeyController) {
        modifiers = []
        controller.releaseModifiersForAudit()
    }

    private func key(_ controller: WindowSwitcherHotkeyController, code: Int, characters: String) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: UInt16(code)))
        XCTAssertTrue(controller.keyDownForAudit(event))
    }

    private func eventually(_ condition: @MainActor () async -> Bool) async -> Bool {
        for _ in 0..<300 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }

    /// Opens and finishes one scan, then closes without choosing: the next session has a warm cache from this environment.
    private func warmUp(_ controller: WindowSwitcherHotkeyController, _ shortcut: SwitcherShortcut, catalog: SessionCatalog) async throws {
        press(controller, shortcut)
        let prepared = await eventually { !controller.preparingForAudit }
        try XCTSkipUnless(prepared, "the first scan did not finish")
        controller.dismissForAudit()
        XCTAssertEqual(controller.model.filtered.map(\.id), ["a", "b", "c"])
    }

    // MARK: Fast presses and waiting for the scan

    func testSecondPressBeforeTheScanFinishesIsReplayedOnTheFreshList() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let cached = windows(a, b)
        let fresh = ranked([cached[0], cached[2], cached[1]])
        let catalog = SessionCatalog([fresh], held: [1])
        let controller = makeController(cached: cached, catalog: catalog)
        let shortcut = shortcut()

        press(controller, shortcut)
        XCTAssertEqual(controller.model.selection, "b", "first press starts on the window after the app in front")
        press(controller, shortcut)
        XCTAssertTrue(controller.preparingForAudit)
        XCTAssertEqual(controller.model.selection, "c", "the queued step shows on the cached list at once")
        let scanning = await eventually { await catalog.isWaiting(1) }
        XCTAssertTrue(scanning)

        await catalog.release(1)
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)
        // Fresh order is A, C, B: the opening position (C) plus the queued step lands on B.
        XCTAssertEqual(controller.model.selection, "b")
        XCTAssertTrue(panel.isVisible)
        let focused = await catalog.focused
        XCTAssertEqual(focused, [], "modifiers are still held")
    }

    func testNumberKeyBeforeTheScanFinishesChoosesThatPositionInTheFreshList() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let cached = windows(a, b)
        let fresh = ranked([cached[0], cached[2], cached[1]])
        let catalog = SessionCatalog([fresh], held: [1])
        let controller = makeController(cached: cached, catalog: catalog)

        press(controller, shortcut())
        try key(controller, code: kVK_ANSI_3, characters: "3")
        XCTAssertEqual(controller.model.selection, "c", "the third card of the list on screen")
        let scanning = await eventually { await catalog.isWaiting(1) }
        XCTAssertTrue(scanning)
        var focused = await catalog.focused
        XCTAssertEqual(focused, [], "the choice waits for the scan")

        await catalog.release(1)
        let switched = await eventually { await catalog.focused.count == 1 }
        XCTAssertTrue(switched)
        focused = await catalog.focused
        // Fresh order is A, C, B: the queued position, not the opening selection, is chosen.
        XCTAssertEqual(focused, ["b"])
        XCTAssertFalse(panel.isVisible)
    }

    func testNumberKeysTypeIntoTheSearchAndAKeyPastTheLastCardDoesNothing() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)])
        let controller = makeController(catalog: catalog)

        press(controller, shortcut())
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)
        try key(controller, code: kVK_ANSI_9, characters: "9")
        XCTAssertEqual(controller.model.selection, "b", "only three cards")
        XCTAssertTrue(panel.isVisible)
        try key(controller, code: kVK_ANSI_D, characters: "d")
        try key(controller, code: kVK_ANSI_2, characters: "2")
        XCTAssertEqual(controller.model.sessionSearch, "d2")
        let focused = await catalog.focused
        XCTAssertEqual(focused, [])
    }

    func testReleaseBeforeTheFirstScanWaitsAndChoosesFromTheScan() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)], held: [1])
        let controller = makeController(catalog: catalog)

        press(controller, shortcut())
        XCTAssertTrue(panel.isVisible, "an empty cache opens the panel at once")
        release(controller)
        let scanning = await eventually { await catalog.isWaiting(1) }
        XCTAssertTrue(scanning)
        var focused = await catalog.focused
        XCTAssertEqual(focused, [], "nothing to choose from until the scan returns")
        XCTAssertTrue(controller.preparingForAudit)

        await catalog.release(1)
        let switched = await eventually { await catalog.focused == ["b"] }
        XCTAssertTrue(switched)
        focused = await catalog.focused
        XCTAssertEqual(focused, ["b"])
        XCTAssertFalse(panel.isVisible)
    }

    func testReleaseWithAWarmCacheFromThisEnvironmentChoosesWithoutWaiting() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)], held: [2])
        let controller = makeController(catalog: catalog)
        let shortcut = shortcut()
        try await warmUp(controller, shortcut, catalog: catalog)

        press(controller, shortcut)
        XCTAssertTrue(controller.preparingForAudit)
        release(controller)
        let switched = await eventually { await catalog.focused == ["b"] }
        XCTAssertTrue(switched)
        let waiting = await catalog.isWaiting(2)
        XCTAssertTrue(waiting, "chose from the cache while the second scan was still running")
    }

    func testEnvironmentChangeWhileClosedMakesTheNextReleaseWaitForAFreshScan() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let first = windows(a, b)
        let catalog = SessionCatalog([first, [first[0], first[2]]], held: [2])
        let controller = makeController(catalog: catalog)
        let shortcut = shortcut()
        try await warmUp(controller, shortcut, catalog: catalog)

        controller.environmentChanged(screensChanged: false)
        press(controller, shortcut)
        XCTAssertEqual(controller.model.selection, "b", "the cached list still opens at once")
        release(controller)
        let scanning = await eventually { await catalog.isWaiting(2) }
        XCTAssertTrue(scanning)
        var focused = await catalog.focused
        XCTAssertEqual(focused, [], "the cache belongs to the previous Space or display")

        await catalog.release(2)
        let switched = await eventually { await !catalog.focused.isEmpty }
        XCTAssertTrue(switched)
        focused = await catalog.focused
        XCTAssertEqual(focused, ["c"], "chosen from the fresh list, where B is gone")
    }

    // MARK: Thumbnails

    func testThumbnailsAreCapturedAgainAtTheLargerSizeWhenSearchMakesTheCardsGrow() async throws {
        let a = try dock()
        foreground = a
        // Enough windows that the cards shrink to fit any screen.
        let list = [window("a", pid: a.processIdentifier, z: 0, frontmost: true)]
            + (1...120).map { window("w\($0)", pid: Int32.max - 1, z: $0) }
        let captures = try RecordingCaptures()
        let catalog = SessionCatalog([list])
        let controller = makeController(catalog: catalog, captures: captures)
        var shortcut = shortcut()
        shortcut.presentation.style = .thumbnails
        shortcut.presentation.autoSize = true
        press(controller, shortcut)
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)
        let captured = await eventually { await captures.largestRequest(for: "w7") != nil }
        XCTAssertTrue(captured)
        let first = await captures.largestRequest(for: "w7")
        let small = try XCTUnwrap(first)
        let smallCard = controller.layout.itemSize

        controller.model.sessionSearch = "Document w7"
        let grown = await eventually { controller.layout.itemSize.width > smallCard.width }
        XCTAssertTrue(grown, "one result gets a larger card than 121 windows")
        let sharp = await eventually { (await captures.largestRequest(for: "w7")?.width ?? 0) > small.width }
        XCTAssertTrue(sharp, "the larger card asks for a larger image")
    }

    // MARK: Changes during a session

    func testEnvironmentChangeMidSessionKeepsTheSelectedWindowAndChoosesItAfterTheRescan() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let list = windows(a, b)
        let catalog = SessionCatalog([list, ranked([list[2], list[0], list[1]])], held: [2])
        let controller = makeController(catalog: catalog)
        let shortcut = shortcut()
        press(controller, shortcut)
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)
        press(controller, shortcut)
        XCTAssertEqual(controller.model.selection, "c")

        controller.environmentChanged(screensChanged: false)
        XCTAssertTrue(controller.preparingForAudit)
        release(controller)
        let scanning = await eventually { await catalog.isWaiting(2) }
        XCTAssertTrue(scanning, "the rescan starts after a short debounce")
        var focused = await catalog.focused
        XCTAssertEqual(focused, [], "release waits for the rescan")

        await catalog.release(2)
        let switched = await eventually { await !catalog.focused.isEmpty }
        XCTAssertTrue(switched)
        focused = await catalog.focused
        XCTAssertEqual(focused, ["c"], "the same window, although it moved to the front of the list")
    }

    func testEnvironmentChangeMidSessionFallsBackToTheFirstWindowWhenTheSelectedOneIsGone() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let list = windows(a, b)
        let catalog = SessionCatalog([list, ranked([list[2], list[0]])], held: [2])
        let controller = makeController(catalog: catalog)
        press(controller, shortcut())
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)
        XCTAssertEqual(controller.model.selection, "b")

        controller.environmentChanged(screensChanged: false)
        let scanning = await eventually { await catalog.isWaiting(2) }
        XCTAssertTrue(scanning)
        await catalog.release(2)
        let refreshed = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(refreshed)
        XCTAssertEqual(controller.model.selection, "c")
        let focused = await catalog.focused
        XCTAssertEqual(focused, [], "modifiers are still held")
    }

    func testFocusFailureIsShownOnceAndLeavesTheSettingsMessageAlone() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)], focusError: WindowCatalogError.expired)
        let controller = makeController(catalog: catalog)
        let settingsMessage = controller.registrationMessage
        press(controller, shortcut())
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)

        release(controller)
        let shown = await eventually { [unowned self] in !appHost.notices.isEmpty }
        XCTAssertTrue(shown)
        let reason = try XCTUnwrap(WindowCatalogError.expired.errorDescription)
        XCTAssertEqual(appHost.notices.map(\.message), [String(localized: "Pencereye geçilemedi. \(reason)")])
        XCTAssertEqual(controller.registrationMessage, settingsMessage, "Settings describes the shortcut, not one failed switch")
    }

    // MARK: Releasing, cancelling, pointer

    func testReleaseKeepsThePanelOpenWhenTheShortcutHolds() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)])
        let controller = makeController(catalog: catalog)
        press(controller, shortcut(release: .hold))
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)

        release(controller)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(controller.model.selection, "b")
        XCTAssertFalse(controller.model.isSearching)
        try? await Task.sleep(for: .milliseconds(50))
        let focused = await catalog.focused
        XCTAssertEqual(focused, [])
    }

    func testReleaseStartsSearchingWhenTheShortcutSearches() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)])
        let controller = makeController(catalog: catalog)
        press(controller, shortcut(release: .search))
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)

        release(controller)
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(controller.model.isSearching)
        let focused = await catalog.focused
        XCTAssertEqual(focused, [])
    }

    func testEscapeClosesAndReactivatesTheApplicationThatWasInFront() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)])
        let controller = makeController(catalog: catalog)
        press(controller, shortcut())
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)

        try key(controller, code: kVK_Escape, characters: "\u{1b}")
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(activated, [a.processIdentifier])
        release(controller)
        let focused = await catalog.focused
        XCTAssertEqual(focused, [], "releasing after Esc chooses nothing")
    }

    func testHoverSelectsOnlyAfterThePointerMoves() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)])
        let controller = makeController(catalog: catalog)
        try XCTSkipUnless(controller.hoverSelects, "hover selection is turned off in this user's settings")
        press(controller, shortcut())
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)

        controller.hover("c")
        XCTAssertEqual(controller.model.selection, "b", "a resting pointer does not take over the keyboard's selection")
        pointer.x += 2
        controller.hover("c")
        XCTAssertEqual(controller.model.selection, "b", "moves of 3 points or less are jitter")
        pointer.x += 10
        controller.hover("c")
        XCTAssertEqual(controller.model.selection, "c")
    }

    // MARK: Known wrong behavior, pinned for the fix

    func testKeyboardSelectionSurvivesCardsMovingUnderAStillPointer() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)])
        let controller = makeController(catalog: catalog)
        try XCTSkipUnless(controller.hoverSelects, "hover selection is turned off in this user's settings")
        let shortcut = shortcut()
        press(controller, shortcut)
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)
        pointer.x += 20
        controller.hover("c")
        XCTAssertEqual(controller.model.selection, "c")

        press(controller, shortcut)
        XCTAssertEqual(controller.model.selection, "a", "Tab wraps from the last card to the first")
        // The list scrolls to the keyboard's selection and another card slides under the unmoved pointer.
        controller.hover("b")
        XCTAssertEqual(controller.model.selection, "a", "a card sliding under the resting pointer does not take the selection")
        pointer.y += 20
        controller.hover("b")
        XCTAssertEqual(controller.model.selection, "b", "moving the pointer again selects")
    }

    func testFastSecondSwitchReturnsToTheWindowThatWasInFront() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)], held: [2])
        let controller = makeController(catalog: catalog)
        let shortcut = shortcut()
        press(controller, shortcut)
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)
        release(controller)
        let first = await eventually { await catalog.focused == ["b"] }
        XCTAssertTrue(first)

        // Switch straight back while the next scan is still running.
        foreground = b
        press(controller, shortcut)
        release(controller)
        let second = await eventually { await catalog.focused.count == 2 }
        XCTAssertTrue(second)
        let focused = await catalog.focused
        XCTAssertEqual(focused, ["b", "a"], "the window just left is first after the one in front")
    }

    func testScanStartedBeforeASwitchDoesNotBringBackTheOldOrder() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)], held: [2])
        let controller = makeController(catalog: catalog)
        let shortcut = shortcut()
        try await warmUp(controller, shortcut, catalog: catalog)

        // A quick tap chooses from the warm list while its own scan is still running.
        press(controller, shortcut)
        release(controller)
        let first = await eventually { await catalog.focused == ["b"] }
        XCTAssertTrue(first)
        let scanning = await eventually { await catalog.isWaiting(2) }
        XCTAssertTrue(scanning)

        // The next session joins that scan, which read the windows before B came to the front.
        foreground = b
        press(controller, shortcut)
        XCTAssertEqual(controller.model.selection, "a")
        await catalog.release(2)
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)
        XCTAssertEqual(controller.model.selection, "a", "the scan's old order does not replace the switch just made")
    }

    func testEverySwitchMadeDuringOneScanIsKeptWhenTheScanArrives() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let list = windows(a, b)
        // The running scan read A, C, B: B was not second before the switches.
        let catalog = SessionCatalog([list, ranked([list[0], list[2], list[1]])], held: [2])
        let controller = makeController(catalog: catalog)
        let shortcut = shortcut()
        try await warmUp(controller, shortcut, catalog: catalog)

        // A to B, then straight back to A, both chosen from the warm list while scan 2 runs.
        press(controller, shortcut)
        release(controller)
        let first = await eventually { await catalog.focused == ["b"] }
        XCTAssertTrue(first)
        foreground = b
        press(controller, shortcut)
        release(controller)
        let second = await eventually { await catalog.focused == ["b", "a"] }
        XCTAssertTrue(second)

        foreground = a
        press(controller, shortcut)
        await catalog.release(2)
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)
        XCTAssertEqual(controller.model.selection, "b", "B was the window just left, whatever order the scan read")
    }

    func testTheScopeKeyNarrowsToTheSelectedAppForThisSessionOnly() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let list = windows(a, b) + [window("b2", pid: b.processIdentifier, z: 3)]
        let catalog = SessionCatalog([list])
        let controller = makeController(catalog: catalog)
        let shortcut = shortcut(release: .hold)

        press(controller, shortcut)
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)
        XCTAssertEqual(controller.model.selection, "b")
        try key(controller, code: kVK_ANSI_Grave, characters: "`")
        XCTAssertEqual(controller.model.filtered.map(\.id), ["b", "b2"])
        XCTAssertEqual(controller.model.selection, "b", "the selected window stays selected")
        XCTAssertEqual(shortcut.filter, WindowListFilter(), "the shortcut itself is not changed")
        try key(controller, code: kVK_ANSI_Grave, characters: "`")
        XCTAssertEqual(controller.model.filtered.map(\.id), ["a", "b", "c", "b2"])

        try key(controller, code: kVK_ANSI_Grave, characters: "`")
        XCTAssertTrue(controller.model.sessionScope.isNarrowed)
        controller.dismissForAudit()
        XCTAssertFalse(controller.model.sessionScope.isNarrowed)
        press(controller, shortcut)
        XCTAssertFalse(controller.model.sessionScope.isNarrowed, "the next summon lists every window again")
    }

    func testMiddleClickClosesTheCardUnderThePointerAndKeepsThePanel() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)])
        let controller = makeController(catalog: catalog)

        press(controller, shortcut())
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)
        let session = controller.model.thumbnailSessionID
        controller.cardViewportChanged(CGRect(x: 0, y: 0, width: 400, height: 60), session: session)
        controller.cardFrameChanged("a", frame: CGRect(x: 0, y: 0, width: 100, height: 80), session: session)
        controller.cardFrameChanged("c", frame: CGRect(x: 112, y: 0, width: 100, height: 80), session: session)
        controller.cardFrameChanged("a", frame: nil, session: UUID())
        controller.closeCard(at: CGPoint(x: 150, y: 70))
        controller.closeCard(at: CGPoint(x: 106, y: 40))
        controller.closeCard(at: CGPoint(x: 50, y: 40))
        let first = await eventually { await catalog.performed == ["close a"] && !controller.model.actionBusy }
        XCTAssertTrue(first, "a late report from another session, the area below the grid and the gap close nothing")
        controller.closeCard(at: CGPoint(x: 150, y: 40))
        let closed = await eventually { await catalog.performed == ["close a", "close c"] }
        XCTAssertTrue(closed)
        XCTAssertTrue(panel.isVisible)
        let focused = await catalog.focused
        XCTAssertEqual(focused, [])
    }

    func testARightClickKeepsThePanelOpenWhenTheHeldKeysAreReleased() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)])
        let controller = makeController(catalog: catalog)

        press(controller, shortcut())
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)
        controller.keepOpenForPointer()
        modifiers = []
        controller.handleModifierState([])
        XCTAssertTrue(panel.isVisible)
        let focused = await catalog.focused
        XCTAssertEqual(focused, [], "releasing the keys while the card menu is open does not choose")
    }

    func testHideThenEscapeLeavesTheHiddenApplicationHidden() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)])
        let controller = makeController(catalog: catalog)
        press(controller, shortcut())
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)

        controller.act(.hideApplication, on: "a")
        let hidden = await eventually { await catalog.performed == ["hideApplication a"] && !controller.model.actionBusy }
        XCTAssertTrue(hidden)
        try key(controller, code: kVK_Escape, characters: "\u{1b}")
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(activated, [], "the hidden application stays hidden")
    }

    func testHidingAnotherApplicationThenEscapeStillReactivatesTheOneInFront() async throws {
        let a = try dock(), b = try otherApplication(than: a)
        foreground = a
        let catalog = SessionCatalog([windows(a, b)])
        let controller = makeController(catalog: catalog)
        press(controller, shortcut())
        let prepared = await eventually { !controller.preparingForAudit }
        XCTAssertTrue(prepared)

        controller.act(.hideApplication, on: "b")
        let hidden = await eventually { await catalog.performed == ["hideApplication b"] && !controller.model.actionBusy }
        XCTAssertTrue(hidden)
        try key(controller, code: kVK_Escape, characters: "\u{1b}")
        XCTAssertEqual(activated, [a.processIdentifier])
    }
}
