import XCTest
@testable import MacPocketCore

final class DockPreviewInteractionTests: XCTestCase {
    private func window(_ id: String, title: String = "", minimized: Bool = false, windowID: UInt32? = nil, zOrder: Int? = nil,
                        frontmost: Bool = false, focused: Date? = nil) -> SwitchableWindow {
        SwitchableWindow(id: id, processID: 1, application: "Fixture", title: title, applicationURL: nil, minimized: minimized,
                         hidden: false, fullScreen: false, frontmost: frontmost, windowAccessible: true, canClose: true,
                         canMinimize: true, canFullScreen: true, launchedAt: nil, lastFocusedAt: focused,
                         windowID: windowID ?? UInt32(abs(id.hashValue % 10_000) + 1), zOrder: zOrder)
    }

    // MARK: - Projection

    func testRecentOrderPutsTheFrontWindowFirstThenWindowServerDepth() {
        let rows = [window("back", zOrder: 3), window("front", zOrder: 0, frontmost: true), window("middle", zOrder: 1),
                    window("minimized", minimized: true)]
        let projected = DockPreviewProjection(rows, settings: DockPreviewSettings())
        XCTAssertEqual(projected.windows.map(\.id), ["front", "middle", "back", "minimized"])
    }

    func testTitleOrderIsStableAndDeterministicForUnicodeAndEmptyTitles() {
        var settings = DockPreviewSettings()
        settings.windowOrder = .title
        let rows = [window("1", title: "ılık"), window("2", title: "Işık"), window("3", title: ""), window("4", title: "Zeta"),
                    window("5", title: "abc 👋"), window("6", title: "漢字"), window("7", title: "Zeta")]
        let first = DockPreviewProjection(rows, settings: settings).windows.map(\.id)
        XCTAssertEqual(DockPreviewProjection(rows, settings: settings).windows.map(\.id), first)
        XCTAssertEqual(Set(first), Set(rows.map(\.id)))
        // Equal titles keep their catalog order.
        let zetas = first.filter { ["4", "7"].contains($0) }
        XCTAssertEqual(zetas, ["4", "7"])
        XCTAssertEqual(first.first, "3", "An empty title sorts first, never dropped")
    }

    /// Window numbers are not creation evidence (WindowLifecycle); opening order uses observed creation events, the
    /// same rule as the Window Switcher, and windows without one follow in recent-use order.
    func testOpeningOrderUsesObservedCreationNotWindowNumbers() {
        var settings = DockPreviewSettings()
        settings.windowOrder = .creation
        let session = UUID()
        func observed(_ sequence: UInt64) -> WindowCreationObservation { .init(sessionID: session, sequence: sequence, observedAt: .now) }
        var newest = window("newest", windowID: 12, zOrder: 1)
        newest.creationObservation = observed(9)
        var oldest = window("oldest", windowID: 900, zOrder: 2)
        oldest.creationObservation = observed(3)
        let preexisting = window("preexisting", windowID: 5, zOrder: 0, frontmost: true)
        XCTAssertEqual(DockPreviewProjection([newest, preexisting, oldest], settings: settings).windows.map(\.id),
                       ["oldest", "newest", "preexisting"])
    }

    func testHidingMinimizedWindowsReportsHowManyWereLeftOut() {
        var settings = DockPreviewSettings()
        settings.showMinimized = false
        let rows = [window("a", zOrder: 0), window("b", minimized: true), window("c", minimized: true)]
        let projected = DockPreviewProjection(rows, settings: settings)
        XCTAssertEqual(projected.windows.map(\.id), ["a"])
        XCTAssertEqual(projected.hiddenMinimized, 2)
        let allMinimized = DockPreviewProjection(rows.filter(\.minimized), settings: settings)
        XCTAssertTrue(allMinimized.windows.isEmpty)
        XCTAssertEqual(allMinimized.hiddenMinimized, 2)
        settings.showMinimized = true
        XCTAssertEqual(DockPreviewProjection(rows, settings: settings).hiddenMinimized, 0)
    }

    func testLargeWindowListsProjectQuickly() {
        var settings = DockPreviewSettings()
        settings.windowOrder = .title
        let rows = (0..<500).map { window("w\($0)", title: "Belge \(500 - $0)", windowID: UInt32($0 + 1)) }
        measure { XCTAssertEqual(DockPreviewProjection(rows, settings: settings).windows.count, 500) }
    }

    // MARK: - Selection after a change

    func testSelectionMovesToTheNeighbourWhenTheSelectedWindowCloses() {
        let before = ["a", "b", "c", "d"]
        XCTAssertEqual(DockPreviewSelection.retained("b", previous: before, current: ["a", "c", "d"]), "c")
        XCTAssertEqual(DockPreviewSelection.retained("d", previous: before, current: ["a", "b", "c"]), "c")
        XCTAssertEqual(DockPreviewSelection.retained("c", previous: before, current: ["a", "b", "c", "d"]), "c")
        XCTAssertEqual(DockPreviewSelection.retained("a", previous: before, current: []), nil)
        XCTAssertEqual(DockPreviewSelection.retained(nil, previous: [], current: ["x"]), "x")
        XCTAssertEqual(DockPreviewSelection.retained("gone", previous: [], current: ["x", "y"]), "x")
    }

    // MARK: - Keyboard

    private func key(_ code: UInt16, _ characters: String = "", command: Bool = false, option: Bool = false, control: Bool = false,
                     shift: Bool = false, isRepeat: Bool = false) -> DockPreviewKey {
        DockPreviewKey(keyCode: code, characters: characters, command: command, control: control, option: option, shift: shift,
                       isRepeat: isRepeat)
    }

    func testDigitsPickTheWindowAtThatPosition() {
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(18, "1"), windowCount: 3, columns: 3), .activate(index: 0))
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(20, "3"), windowCount: 3, columns: 3), .activate(index: 2))
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(25, "9"), windowCount: 12, columns: 3), .activate(index: 8))
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(84, "2"), windowCount: 3, columns: 3), .activate(index: 1), "keypad")
        // AZERTY: the top row types symbols unless Shift is held; the key code is the same.
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(18, "&", shift: true), windowCount: 3, columns: 3), .activate(index: 0))
    }

    func testDigitsOutOfRangeZeroModifiersAndRepeatsDoNothing() {
        XCTAssertNil(DockPreviewKeyMap.command(for: key(21, "4"), windowCount: 3, columns: 3))
        XCTAssertNil(DockPreviewKeyMap.command(for: key(29, "0"), windowCount: 3, columns: 3))
        XCTAssertNil(DockPreviewKeyMap.command(for: key(18, "1", command: true), windowCount: 3, columns: 3))
        XCTAssertNil(DockPreviewKeyMap.command(for: key(18, "1", option: true), windowCount: 3, columns: 3))
        XCTAssertNil(DockPreviewKeyMap.command(for: key(18, "1", isRepeat: true), windowCount: 3, columns: 3))
        XCTAssertNil(DockPreviewKeyMap.command(for: key(18, "1"), windowCount: 0, columns: 1))
    }

    func testCommandWClosesAndMMinimizesOnlyOncePerPress() {
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(13, "w", command: true), windowCount: 2, columns: 2), .closeSelected)
        XCTAssertNil(DockPreviewKeyMap.command(for: key(13, "w", command: true, isRepeat: true), windowCount: 2, columns: 2))
        XCTAssertNil(DockPreviewKeyMap.command(for: key(13, "w"), windowCount: 2, columns: 2))
        XCTAssertNil(DockPreviewKeyMap.command(for: key(13, "w", command: true, shift: true), windowCount: 2, columns: 2))
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(46, "m"), windowCount: 2, columns: 2), .toggleMinimizeSelected)
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(46, "M", shift: true), windowCount: 2, columns: 2), nil)
        XCTAssertNil(DockPreviewKeyMap.command(for: key(46, "m", command: true), windowCount: 2, columns: 2))
        XCTAssertNil(DockPreviewKeyMap.command(for: key(46, "m", isRepeat: true), windowCount: 2, columns: 2))
        XCTAssertNil(DockPreviewKeyMap.command(for: key(13, "w", command: true), windowCount: 0, columns: 1))
        // Layouts that put W elsewhere still close with the key that types w.
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(43, "w", command: true), windowCount: 1, columns: 1), .closeSelected)
    }

    func testArrowsReturnAndEscape() {
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(124), windowCount: 4, columns: 2), .move(1))
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(123, isRepeat: true), windowCount: 4, columns: 2), .move(-1))
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(125), windowCount: 4, columns: 2), .move(2))
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(126), windowCount: 4, columns: 2), .move(-2))
        XCTAssertNil(DockPreviewKeyMap.command(for: key(124, command: true), windowCount: 4, columns: 2))
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(36), windowCount: 4, columns: 2), .activateSelected)
        XCTAssertNil(DockPreviewKeyMap.command(for: key(36), windowCount: 0, columns: 2))
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(53), windowCount: 0, columns: 1), .dismiss)
        XCTAssertEqual(DockPreviewKeyMap.command(for: key(53, command: true), windowCount: 3, columns: 1), .dismiss)
    }

    // MARK: - Middle click

    func testMiddleClickClosesTheCardItWasPressedAndReleasedOn() {
        var click = DockPreviewMiddleClick()
        click.press(button: 2, card: "a")
        XCTAssertEqual(click.release(button: 2, card: "a"), "a")
        XCTAssertNil(click.release(button: 2, card: "a"), "One press closes once")
    }

    func testOtherButtonsDragsOffTheCardAndStrayReleasesAreIgnored() {
        var click = DockPreviewMiddleClick()
        XCTAssertNil(click.release(button: 2, card: "a"))
        click.press(button: 3, card: "a")
        XCTAssertNil(click.release(button: 3, card: "a"))
        click.press(button: 2, card: "a")
        XCTAssertNil(click.release(button: 2, card: "b"))
        click.press(button: 2, card: nil)
        XCTAssertNil(click.release(button: 2, card: nil))
        click.press(button: 2, card: "a")
        click.cancel()
        XCTAssertNil(click.release(button: 2, card: "a"))
    }

    // MARK: - Hover

    private let appA = URL(fileURLWithPath: "/Applications/A.app")
    private let appB = URL(fileURLWithPath: "/Applications/B.app")

    func testMovingToAnotherIconWhileAPreviewIsOpenSwitchesAtOnce() {
        var policy = DockHoverPolicy()
        XCTAssertEqual(policy.decide(hovered: appA, shown: nil), .schedule)
        XCTAssertEqual(policy.decide(hovered: appA, shown: appA), .keep)
        XCTAssertEqual(policy.decide(hovered: appB, shown: appA), .switchNow)
    }

    func testDismissedIconStaysClosedUntilThePointerLeavesIt() {
        var policy = DockHoverPolicy()
        policy.dismissed(appA)
        XCTAssertEqual(policy.decide(hovered: appA, shown: nil), .ignore)
        XCTAssertEqual(policy.decide(hovered: appA, shown: nil), .ignore)
        XCTAssertEqual(policy.decide(hovered: nil, shown: nil), .ignore)
        XCTAssertEqual(policy.decide(hovered: appA, shown: nil), .schedule)
    }

    func testDismissalOnlySuppressesThatIcon() {
        var policy = DockHoverPolicy()
        policy.dismissed(appA)
        XCTAssertEqual(policy.decide(hovered: appB, shown: nil), .schedule)
        XCTAssertEqual(policy.decide(hovered: appA, shown: nil), .schedule, "Leaving for another icon ends the suppression")
    }
}
