import AppKit
import XCTest
@testable import MacPocketCore
import MacPocketTestSupport
import Synchronization

final class WindowCatalogTests: XCTestCase {
    private func window(_ id: String, app: String = "Browser", pid: Int32 = 10, minimized: Bool = false,
                        hidden: Bool = false, accessible: Bool = true, focusedAt: Date? = nil) -> SwitchableWindow {
        .init(id: id, processID: pid, application: app, title: id, applicationURL: URL(fileURLWithPath: "/Applications/\(app).app"),
              minimized: minimized, hidden: hidden, fullScreen: false, frontmost: false, windowAccessible: accessible,
              canClose: accessible, canMinimize: accessible, canFullScreen: accessible, launchedAt: nil, lastFocusedAt: focusedAt)
    }
    func testIndependentVisibilityFiltersAndBlacklist() {
        let input = [window("normal"), window("min", minimized: true), window("hidden", hidden: true),
                     window("no-window", accessible: false), window("excluded", app: "Excluded")]
        XCTAssertEqual(WindowFiltering.apply(input, includeMinimized: false, includeHidden: false, includeWindowless: false,
                                            excludedBundlePaths: ["/Applications/Excluded.app"]).map(\.id), ["normal"])
        XCTAssertEqual(WindowFiltering.apply(input, includeHidden: false).count, 4)
        XCTAssertEqual(WindowFiltering.apply(input, includeMinimized: false).count, 4)
    }
    func testApplicationScopeAndCaseInsensitiveSearchCompose() {
        let input = [window("Document A", app: "Editor", pid: 1), window("document B", app: "Editor", pid: 2), window("Other", pid: 1)]
        XCTAssertEqual(WindowFiltering.apply(input, search: "DOCUMENT", currentApplication: 1).map(\.id), ["Document A"])
        XCTAssertTrue(WindowFiltering.apply(input, currentApplication: 99).isEmpty)
    }
    func testRecentOrderUsesObservedHistoryAndPreservesUnknownTies() {
        let input = [window("unknown-A"), window("old", focusedAt: Date(timeIntervalSince1970: 10)),
                     window("recent", focusedAt: Date(timeIntervalSince1970: 20)), window("unknown-B")]
        XCTAssertEqual(WindowFiltering.apply(input).map(\.id), ["recent", "old", "unknown-A", "unknown-B"])
        XCTAssertEqual(WindowFiltering.apply(input, order: .title).map(\.id), ["old", "recent", "unknown-A", "unknown-B"])
    }
    func testPromotingAFocusedWindowPutsItFirstAndTheWindowLeftSecond() {
        let left = Date(timeIntervalSince1970: 20)
        let input = [window("left", pid: 1, focusedAt: left), window("chosen", pid: 2, focusedAt: Date(timeIntervalSince1970: 10)),
                     window("other", pid: 3)]
        let promoted = SwitchableWindow.promoting("chosen", in: input, at: Date(timeIntervalSince1970: 30))
        XCTAssertEqual(WindowFiltering.apply(promoted).map(\.id), ["chosen", "left", "other"])
        XCTAssertEqual(promoted.filter(\.frontmost).map(\.id), ["chosen"])
        XCTAssertEqual(WindowSwitchSelection.initial(WindowFiltering.apply(promoted), foregroundPID: 2, backwards: false), "left")
        XCTAssertEqual(SwitchableWindow.promoting("gone", in: input, at: left), input, "an unknown window leaves the list as it was")
    }
    func testSwitchSelectionUsesCapturedForegroundAfterPanelHasTakenFocus() {
        let input = [window("current", pid: 1), window("previous", pid: 2), window("third", pid: 3)]
        XCTAssertEqual(WindowSwitchSelection.initial(input, foregroundPID: 1, backwards: false), "previous")
        XCTAssertEqual(WindowSwitchSelection.initial(input, foregroundPID: 1, backwards: true), "third")
    }
    func testSwitchSelectionWithoutTheForegroundApplicationStartsAtEitherEnd() {
        let input = [window("a", pid: 1), window("b", pid: 2), window("c", pid: 3)]
        XCTAssertEqual(WindowSwitchSelection.initial(input, foregroundPID: 99, backwards: false), "a")
        XCTAssertEqual(WindowSwitchSelection.initial(input, foregroundPID: 99, backwards: true), "c")
        XCTAssertNil(WindowSwitchSelection.initial([], foregroundPID: 1, backwards: false))
    }
    func testUnknownHandlesFailBeforeAnyWindowMutation() async {
        let catalog = WindowCatalog()
        for action in [WindowAction.close, .minimize, .restore, .toggleFullScreen, .hideApplication] {
            do { try await catalog.perform(action, on: "not-a-live-handle"); XCTFail("Unknown handle accepted") }
            catch WindowCatalogError.expired {} catch { XCTFail("Unexpected error: \(error)") }
        }
        do { try await catalog.focus("not-a-live-handle"); XCTFail("Unknown focus accepted") }
        catch WindowCatalogError.expired {} catch { XCTFail("Unexpected error: \(error)") }
    }

    /// A paused (SIGSTOP) app cannot answer Accessibility, so each read waited out its timeout on every scan.
    /// It is skipped and the scan stays partial, as it did when those reads timed out.
    func testAStoppedApplicationIsNotAskedOverAccessibility() async throws {
        // Without Accessibility permission the catalog never reaches the stopped check.
        try XCTSkipUnless(AXIsProcessTrusted(), "Needs Accessibility permission for the test runner")
        let pid = ProcessInfo.processInfo.processIdentifier
        // Touching NSApplication registers the test runner as a running application the catalog scans.
        let listed = await MainActor.run { () -> Bool in
            _ = NSApplication.shared
            return NSWorkspace.shared.runningApplications.contains { $0.processIdentifier == pid }
        }
        XCTAssertTrue(listed)
        let checked = Mutex<[Int32]>([])
        let catalog = WindowCatalog(processStopped: { candidate in
            checked.withLock { $0.append(candidate) }
            return candidate == pid
        })
        let report = await catalog.snapshot(processIDs: [pid], includingCurrentApplication: true)
        let rows = report.windows.filter { $0.processID == pid }
        XCTAssertFalse(rows.isEmpty)
        XCTAssertTrue(rows.allSatisfy { !$0.windowAccessible })
        XCTAssertTrue(report.partial)
        XCTAssertEqual(checked.withLock { $0 }, [pid])
    }

    /// Native tabs are separate windows stacked at one frame; only such a window is worth reading for a tab bar.
    func testOnlyAWindowStackedWithAnotherAtItsFrameIsScannedForTabs() {
        let frame = CGRect(x: 10, y: 20, width: 800, height: 600)
        let anchor = ServerWindow(id: 1, pid: 7, frame: frame, title: nil, onScreen: true)
        let inactiveTab = ServerWindow(id: 2, pid: 7, frame: frame, title: nil, onScreen: false)
        let elsewhere = ServerWindow(id: 3, pid: 7, frame: frame.offsetBy(dx: 1, dy: 0), title: nil, onScreen: true)
        XCTAssertTrue(WindowCatalog.mayHoldNativeTabs(windowID: 1, among: [anchor, elsewhere, inactiveTab]))
        XCTAssertFalse(WindowCatalog.mayHoldNativeTabs(windowID: 1, among: [anchor, elsewhere]))
        XCTAssertFalse(WindowCatalog.mayHoldNativeTabs(windowID: 1, among: [inactiveTab]), "The window itself must be listed")
        XCTAssertFalse(WindowCatalog.mayHoldNativeTabs(windowID: nil, among: [anchor, inactiveTab]))
    }

    /// The scan gate must not hide a tab group the projection would show: without a second window at the anchor's
    /// frame, a tab bar never turns into tab cards.
    func testATabBarWithoutAStackedWindowIsNotProjected() throws {
        let frame = CGRect(x: 10, y: 20, width: 800, height: 600)
        let anchor = SwitchableWindow(id: "w1", processID: 7, application: "Editor", title: "One", applicationURL: nil, minimized: false,
                                      hidden: false, fullScreen: false, frontmost: true, windowAccessible: true, canClose: true,
                                      canMinimize: true, canFullScreen: true, launchedAt: Date(timeIntervalSince1970: 1), lastFocusedAt: nil,
                                      windowID: 1, frame: frame)
        let bar = try XCTUnwrap(WindowTabBar(groupID: "g", anchorID: "w1", controls: [
            .init(id: "a", title: "One", selected: true), .init(id: "b", title: "Two", selected: false),
        ]))
        let surfaces = [WindowTabSurface(id: 1, processID: 7, frame: frame, spaceIDs: [1]),
                        WindowTabSurface(id: 2, processID: 7, frame: frame.offsetBy(dx: 1, dy: 0), spaceIDs: [])]
        XCTAssertEqual(WindowTabProjectionResolver.project([anchor], surfaces: surfaces, bars: [bar]).windows.map(\.id), ["w1"])
        let stacked = [surfaces[0], WindowTabSurface(id: 2, processID: 7, frame: frame, spaceIDs: [])]
        XCTAssertEqual(WindowTabProjectionResolver.project([anchor], surfaces: stacked, bars: [bar]).windows.count, 2,
                       "Control: the same bar is projected once a second window shares the frame")
    }

    func testGeometryFallbackRequiresOneUnambiguousWindow() {
        let frame = CGRect(x: 100, y: 100, width: 600, height: 400)
        let first = ServerWindow(id: 1, pid: 10, frame: frame, title: "Same title", onScreen: true)
        let duplicate = ServerWindow(id: 2, pid: 10, frame: frame, title: "Same title", onScreen: true)
        let near = ServerWindow(id: 3, pid: 10, frame: frame.offsetBy(dx: 1, dy: 1), title: "Another tab", onScreen: false)
        XCTAssertEqual(WindowCatalog.uniqueWindowID(matching: frame, candidates: [first]), 1)
        XCTAssertNil(WindowCatalog.uniqueWindowID(matching: frame, candidates: [first, duplicate]))
        XCTAssertNil(WindowCatalog.uniqueWindowID(matching: frame, candidates: [first, near]))
        XCTAssertNil(WindowCatalog.uniqueWindowID(matching: frame.offsetBy(dx: 100, dy: 0), candidates: [first]))
    }

    func testEnvironmentRefreshRetainsTargetOrStartsAtTheFirstWindow() {
        let fresh = [window("new"), window("kept"), window("other")]
        XCTAssertEqual(WindowSwitchSelection.refreshed(fresh, preserving: "kept"), "kept")
        XCTAssertEqual(WindowSwitchSelection.refreshed(fresh, preserving: "gone"), "new")
        XCTAssertEqual(WindowSwitchSelection.refreshed(fresh, preserving: nil), "new")
        XCTAssertNil(WindowSwitchSelection.refreshed([], preserving: "kept"))
    }

    func testSearchMatchesEveryTermIgnoringCaseAndDiacritics() {
        let input = [window("Google Chrome Issues"), window("Sıkıştırılmış rapor"), window("Günlük RAPOR")]
        XCTAssertEqual(WindowFiltering.apply(input, search: "goo chr").map(\.id), ["Google Chrome Issues"])
        XCTAssertEqual(WindowFiltering.apply(input, search: "SIKISTIR").map(\.id), ["Sıkıştırılmış rapor"])
        XCTAssertEqual(Set(WindowFiltering.apply(input, search: "rapor").map(\.id)), ["Sıkıştırılmış rapor", "Günlük RAPOR"])
        XCTAssertTrue(WindowFiltering.apply(input, search: "chrome mail").isEmpty)
    }

    func testSearchRanksTitleAndApplicationPrefixesAboveLooserMatches() {
        let input = [window("Notes about Safari", app: "Notes"), window("Daily report", app: "Safari"),
                     window("Reading list", app: "Browser"), window("Safari help", app: "Browser")]
        XCTAssertEqual(WindowFiltering.apply(input, search: "safari").map(\.id), ["Daily report", "Safari help", "Notes about Safari"])
        XCTAssertEqual(WindowFiltering.apply(input, search: "safari", order: .title).map(\.id), ["Daily report", "Safari help", "Notes about Safari"])
    }
    func testSearchFindsApplicationsAndWindowsByWordInitials() {
        let input = [window("Welcome", app: "Visual Studio Code", pid: 1), window("Inbox", app: "Mail", pid: 2),
                     window("Very serious column", app: "Browser", pid: 3), window("Docs", app: "Google Chrome", pid: 4)]
        XCTAssertEqual(WindowFiltering.apply(input, search: "vsc").map(\.id), ["Welcome", "Very serious column"])
        XCTAssertEqual(WindowFiltering.apply(input, search: "gc").map(\.id), ["Docs"])
    }
    func testSearchRanksInitialsBetweenWordStartAndContains() {
        let input = [window("Tape deck", app: "Tool"), window("Photo editor", app: "Tool"), window("Big pen", app: "Tool"),
                     window("Pelican", app: "Tool"), window("Pe", app: "Tool"), window("Unrelated", app: "Tool")]
        // exact title, title prefix, word start, word initials, contained.
        XCTAssertEqual(WindowFiltering.apply(input, search: "pe").map(\.id), ["Pe", "Pelican", "Big pen", "Photo editor", "Tape deck"])
    }
    func testSearchFoldsTurkishLettersAndDiacritics() {
        let input = [window("Işık notları"), window("Café menu"), window("Unrelated")]
        XCTAssertEqual(WindowFiltering.apply(input, search: "isik").map(\.id), ["Işık notları"])
        XCTAssertEqual(WindowFiltering.apply(input, search: "IŞIK NOTLARI").map(\.id), ["Işık notları"])
        XCTAssertEqual(WindowFiltering.apply(input, search: "cafe").map(\.id), ["Café menu"])
    }
    func testSearchTiesKeepTheRequestedOrder() {
        let old = Date(timeIntervalSince1970: 10), recent = Date(timeIntervalSince1970: 20)
        let input = [window("Report A", focusedAt: old), window("Report B", focusedAt: recent), window("Report C")]
        XCTAssertEqual(WindowFiltering.apply(input, search: "report").map(\.id), ["Report B", "Report A", "Report C"])
        XCTAssertEqual(WindowFiltering.apply(input, search: "report", order: .title).map(\.id), ["Report A", "Report B", "Report C"])
    }
    func testSearchRankingKeepsTrailingGroupsAndEmptySearchUnchanged() {
        let input = [window("Memo", focusedAt: Date(timeIntervalSince1970: 5)), window("Memo draft", minimized: true),
                     window("Plan memo", focusedAt: Date(timeIntervalSince1970: 9)), window("Other")]
        XCTAssertEqual(WindowFiltering.apply(input, search: "").map(\.id), WindowFiltering.apply(input).map(\.id))
        XCTAssertEqual(WindowFiltering.apply(input, search: "   ").map(\.id), WindowFiltering.apply(input).map(\.id))
        XCTAssertEqual(WindowFiltering.apply(input, search: "memo").map(\.id), ["Memo", "Memo draft", "Plan memo"])
        var filter = WindowListFilter()
        filter.minimized = .atEnd
        XCTAssertEqual(WindowFiltering.apply(input, filter: filter, search: "memo").map(\.id), ["Memo", "Plan memo", "Memo draft"])
        XCTAssertTrue(WindowFiltering.apply(input, search: "zzz").isEmpty)
    }
}

final class SwitcherConfigurationTests: XCTestCase {
    private func window(_ id: String, otherSpace: Bool = false, display: UInt32? = nil, zOrder: Int? = nil,
                        windowID: UInt32? = 1, accessible: Bool = false) -> SwitchableWindow {
        .init(id: id, processID: 1, application: "Safari", title: id, applicationURL: nil, minimized: false, hidden: false,
              fullScreen: false, frontmost: false, windowAccessible: accessible, canClose: false, canMinimize: false,
              canFullScreen: false, launchedAt: nil, lastFocusedAt: nil, windowID: windowID, displayID: display,
              otherSpace: otherSpace, zOrder: zOrder)
    }

    func testSpaceAndScreenFiltersAndServerOnlyWindowsCountAsReal() {
        let input = [window("here", display: 1), window("elsewhere", otherSpace: true, display: 1), window("second", display: 2),
                     window("windowless", windowID: nil)]
        XCTAssertEqual(WindowFiltering.apply(input, includeWindowless: false).map(\.id), ["here", "elsewhere", "second"])
        XCTAssertEqual(WindowFiltering.apply(input, includeWindowless: false, currentSpaceOnly: true).map(\.id), ["here", "second"])
        XCTAssertEqual(WindowFiltering.apply(input, includeWindowless: false, displayID: 2).map(\.id), ["second"])
    }

    func testUnobservedWindowsFollowStackingOrder() {
        let input = [window("back", zOrder: 5), window("offscreen"), window("front", zOrder: 1)]
        XCTAssertEqual(WindowFiltering.apply(input).map(\.id), ["front", "back", "offscreen"])
    }

    func testCarbonFlagsAndDisplayName() {
        let shortcut = SwitcherShortcut(keyCode: SwitcherKeys.tab, modifiers: [.control, .option])
        XCTAssertEqual(shortcut.modifiers.carbonFlags, 0x1800)
        XCTAssertEqual(SwitcherModifiers.command.carbonFlags, 0x0100)
        XCTAssertEqual(shortcut.displayName, "⌃⌥⇥")
        XCTAssertEqual(SwitcherShortcut(keyCode: SwitcherKeys.grave, modifiers: .command).displayName, "⌘`")
    }

    func testValidationRejectsReservedDuplicateUnmodifiedAndTooMany() {
        XCTAssertTrue(SwitcherShortcutValidation.problems([.defaultOptionTab]).isEmpty)
        XCTAssertFalse(SwitcherShortcutValidation.problems([]).isEmpty)
        XCTAssertFalse(SwitcherShortcutValidation.problems([.init(keyCode: SwitcherKeys.tab, modifiers: .init(rawValue: 128))]).isEmpty)
        XCTAssertTrue(SwitcherShortcutValidation.problems([.init(keyCode: SwitcherKeys.tab, modifiers: .command)]).isEmpty)
        XCTAssertFalse(SwitcherShortcutValidation.problems([.init(keyCode: SwitcherKeys.tab, modifiers: [])]).isEmpty)
        XCTAssertFalse(SwitcherShortcutValidation.problems([.defaultOptionTab, .defaultOptionTab]).isEmpty)
        XCTAssertFalse(SwitcherShortcutValidation.problems([.init(keyCode: SwitcherKeys.escape, modifiers: .option)]).isEmpty)
        let ten = (0..<10).map { SwitcherShortcut(keyCode: UInt16(18 + $0 % 9), modifiers: $0 < 9 ? .option : .control) }
        XCTAssertTrue(SwitcherShortcutValidation.problems(ten).contains { $0.contains("En fazla") })
    }

    func testStoreMigratesLegacyPresetAndRoundTrips() throws {
        let defaults = temporaryDefaults()
        defaults.set("controlOptionSpace", forKey: "switcher.shortcut")
        defaults.set(false, forKey: "switcher.releaseToChoose")
        defaults.set(true, forKey: "switcher.currentApplication")
        let migrated = SwitcherShortcutStore.load(defaults)
        XCTAssertEqual(migrated.count, 1)
        XCTAssertEqual(migrated[0].displayName, "⌃⌥" + String(localized: "Boşluk"))
        XCTAssertFalse(migrated[0].releaseToChoose)
        XCTAssertTrue(migrated[0].filter.currentApplicationOnly)
        var second = SwitcherShortcut(keyCode: SwitcherKeys.grave, modifiers: .option)
        second.filter.currentSpaceOnly = true
        SwitcherShortcutStore.save(migrated + [second], defaults)
        XCTAssertEqual(SwitcherShortcutStore.load(defaults), migrated + [second])
    }

    func testAutoSizeShrinksToFitAndTitlesUseOneColumn() {
        let screen = CGSize(width: 1440, height: 900)
        let few = SwitcherLayout.compute(count: 3, style: .thumbnails, available: screen, autoSize: true)
        XCTAssertEqual(few.columns, 3)
        XCTAssertEqual(few.rows, 1)
        let many = SwitcherLayout.compute(count: 40, style: .thumbnails, available: screen, autoSize: true)
        XCTAssertLessThan(many.itemSize.width, few.itemSize.width)
        XCTAssertLessThanOrEqual(many.panelSize.width, screen.width * 0.9 + 0.5)
        XCTAssertLessThanOrEqual(many.panelSize.height, screen.height * 0.8 + 0.5)
        let fixed = SwitcherLayout.compute(count: 40, style: .thumbnails, available: screen, autoSize: false)
        XCTAssertEqual(fixed.itemSize.width, few.itemSize.width)
        let titles = SwitcherLayout.compute(count: 6, style: .titles, available: screen, autoSize: true)
        XCTAssertEqual(titles.columns, 1)
        XCTAssertEqual(titles.rows, 6)
    }
}
