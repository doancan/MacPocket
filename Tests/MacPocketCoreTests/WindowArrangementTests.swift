import CoreGraphics
import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class WindowArrangementTests: XCTestCase {
    private let laptop = ArrangementDisplay(id: "LAPTOP", frame: CGRect(x: 0, y: 0, width: 1_512, height: 982))
    private let monitor = ArrangementDisplay(id: "MONITOR", frame: CGRect(x: 1_512, y: -400, width: 2_560, height: 1_440))

    private func window(_ bundleID: String, _ title: String, _ frame: CGRect) -> ArrangedWindow {
        ArrangedWindow(bundleID: bundleID, title: title, frame: frame)
    }

    func testTheSetupKeyIgnoresDisplayOrderButNotArrangement() {
        XCTAssertEqual(WindowArrangementSetup.key([laptop, monitor]), WindowArrangementSetup.key([monitor, laptop]))
        XCTAssertNotEqual(WindowArrangementSetup.key([laptop, monitor]), WindowArrangementSetup.key([laptop]))
        let movedMonitor = ArrangementDisplay(id: "MONITOR", frame: monitor.frame.offsetBy(dx: -4_072, dy: 0))
        XCTAssertNotEqual(WindowArrangementSetup.key([laptop, monitor]), WindowArrangementSetup.key([laptop, movedMonitor]))
    }

    func testWindowsGoBackByTitleThenByOrderWithinTheirApp() {
        let editor = CGRect(x: 1_600, y: 0, width: 1_200, height: 1_000)
        let browserA = CGRect(x: 0, y: 30, width: 1_500, height: 900)
        let browserB = CGRect(x: 2_800, y: 0, width: 1_200, height: 1_000)
        let saved = [window("com.apple.dt.Xcode", "MacPocket — WindowLayout.swift", editor),
                     window("com.apple.Safari", "Docs", browserA),
                     window("com.apple.Safari", "Pull requests", browserB)]
        let piled = CGRect(x: 10, y: 40, width: 1_400, height: 900)
        let current = [window("com.apple.Safari", "Pull requests", piled),
                       window("com.apple.dt.Xcode", "MacPocket — WindowLayout.swift", piled),
                       window("com.apple.Safari", "Docs — changed title", piled)]
        let moves = WindowArrangementPlan.moves(saved: saved, current: current, displays: [laptop.frame, monitor.frame], excluded: [])
        XCTAssertEqual(moves, [.init(index: 0, frame: browserB), .init(index: 1, frame: editor), .init(index: 2, frame: browserA)])
    }

    func testExcludedAppsUnchangedWindowsAndUnknownWindowsStay() {
        let frame = CGRect(x: 100, y: 100, width: 800, height: 600)
        let saved = [window("com.apple.Terminal", "zsh", frame.offsetBy(dx: 2_000, dy: 0)),
                     window("com.apple.Notes", "Notes", frame)]
        let current = [window("com.apple.Terminal", "zsh", frame),
                       window("com.apple.Notes", "Notes", frame.offsetBy(dx: 0.5, dy: 0)),
                       window("com.apple.Mail", "Inbox", frame)]
        XCTAssertEqual(WindowArrangementPlan.moves(saved: saved, current: current, displays: [laptop.frame, monitor.frame],
                                                   excluded: ["com.apple.Terminal"]), [])
    }

    func testAPlaceOffEveryDisplayIsLeftAlone() {
        let saved = [window("com.apple.Notes", "Notes", CGRect(x: 6_000, y: 100, width: 800, height: 600))]
        let current = [window("com.apple.Notes", "Notes", CGRect(x: 100, y: 100, width: 800, height: 600))]
        XCTAssertEqual(WindowArrangementPlan.moves(saved: saved, current: current, displays: [laptop.frame, monitor.frame], excluded: []), [])
    }

    func testTheStoreKeepsOneArrangementPerSetupAndOnlyTheNewestSetups() {
        var store = WindowArrangementStore()
        for index in 0..<(WindowArrangementStore.limit + 2) {
            store.save(WindowArrangement(setup: "setup-\(index)", windows: [], savedAt: Date(timeIntervalSince1970: Double(index))))
        }
        store.save(WindowArrangement(setup: "setup-9", windows: [window("a", "b", .zero)], savedAt: Date(timeIntervalSince1970: 100)))
        XCTAssertEqual(store.arrangements.count, WindowArrangementStore.limit)
        XCTAssertNil(store.arrangement(for: "setup-0"))
        XCTAssertEqual(store.arrangement(for: "setup-9")?.windows.count, 1)

        let defaults = temporaryDefaults()
        store.save(to: defaults)
        XCTAssertEqual(WindowArrangementStore.load(from: defaults), store)
    }

    func testRestoringIsOffUntilTurnedOnAndOldSettingsStillLoad() throws {
        XCTAssertFalse(WindowLayoutSettings().restoresArrangement)
        let old = #"{"enabled":true,"gap":4,"cycleOnRepeat":true,"shortcuts":{},"disabled":[]}"#
        let settings = try JSONDecoder().decode(WindowLayoutSettings.self, from: Data(old.utf8))
        XCTAssertFalse(settings.restoresArrangement)
        XCTAssertEqual(settings.arrangementExcludedBundleIDs, [])
        var changed = settings
        changed.restoresArrangement = true
        changed.arrangementExcludedBundleIDs = ["com.apple.Terminal"]
        XCTAssertEqual(try JSONDecoder().decode(WindowLayoutSettings.self, from: JSONEncoder().encode(changed)), changed)
    }

    func testWindowsGoBackWhenTheSetOfDisplaysChanged() {
        XCTAssertEqual(WindowArrangementTiming.afterSettling(hasSavedArrangement: true, setupBefore: "A", setupNow: "B", wokeFromSleep: false),
                       .restoreThenResume)
        XCTAssertEqual(WindowArrangementTiming.afterSettling(hasSavedArrangement: false, setupBefore: "A", setupNow: "B", wokeFromSleep: false),
                       .resume)
    }

    func testANotificationWithTheSameDisplaysLeavesWindowsTheUserMoved() {
        XCTAssertEqual(WindowArrangementTiming.afterSettling(hasSavedArrangement: true, setupBefore: "A", setupNow: "A", wokeFromSleep: false),
                       .resume)
    }

    func testWakingOnTheSameDisplaysPutsWindowsBack() {
        XCTAssertEqual(WindowArrangementTiming.afterSettling(hasSavedArrangement: true, setupBefore: "A", setupNow: "A", wokeFromSleep: true),
                       .restoreThenResume)
        XCTAssertEqual(WindowArrangementTiming.afterSettling(hasSavedArrangement: false, setupBefore: "A", setupNow: "A", wokeFromSleep: true),
                       .resume)
    }

    func testARestoreWaitsForARunningSaveInsteadOfBeingDropped() {
        XCTAssertEqual(WindowArrangementTiming.afterSettling(hasSavedArrangement: true, setupBefore: "A", setupNow: "B", wokeFromSleep: false,
                                                             busy: true), .waitForIdle)
        XCTAssertEqual(WindowArrangementTiming.afterSettling(hasSavedArrangement: true, setupBefore: "A", setupNow: "A", wokeFromSleep: true,
                                                             busy: true), .waitForIdle)
        XCTAssertEqual(WindowArrangementTiming.afterSettling(hasSavedArrangement: true, setupBefore: "A", setupNow: "B", wokeFromSleep: false,
                                                             busy: false), .restoreThenResume)
        XCTAssertEqual(WindowArrangementTiming.afterSettling(hasSavedArrangement: true, setupBefore: "A", setupNow: "A", wokeFromSleep: false,
                                                             busy: true), .resume, "nothing to restore, nothing to wait for")
    }

    func testAReadIsKeptOnlyWhenNothingChangedWhileItRan() {
        XCTAssertTrue(WindowArrangementTiming.keepsRead(startedIn: 3, finishedIn: 3, setupAtStart: "A", setupNow: "A", windowCount: 4))
        XCTAssertFalse(WindowArrangementTiming.keepsRead(startedIn: 3, finishedIn: 4, setupAtStart: "A", setupNow: "A", windowCount: 4),
                       "a display change during the read")
        XCTAssertFalse(WindowArrangementTiming.keepsRead(startedIn: 3, finishedIn: 3, setupAtStart: "A", setupNow: "B", windowCount: 4),
                       "displays changed before the notification arrived")
        XCTAssertFalse(WindowArrangementTiming.keepsRead(startedIn: 3, finishedIn: 3, setupAtStart: "A", setupNow: "A", windowCount: 0),
                       "an empty read never replaces an arrangement")
    }

    func testTheArrangementsStayOnThisMac() {
        XCTAssertFalse(SettingsTransfer.isTransferable(WindowArrangementStore.storageKey))
    }
}
