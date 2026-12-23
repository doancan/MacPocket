import XCTest
@testable import MacPocketCore

final class WindowLayoutGeometryTests: XCTestCase {
    /// A 1440×875 visible frame starting 25 pt up (Dock at the bottom).
    private let area = CGRect(x: 0, y: 25, width: 1440, height: 875)

    private func frame(_ action: WindowLayoutAction, gap: CGFloat = 0, step: Int = 0, current: CGRect? = nil) -> CGRect? {
        WindowLayoutGeometry.frame(for: action, in: area, gap: gap, step: step, current: current)
    }

    func testHalvesQuartersAndThirdsWithoutGap() {
        XCTAssertEqual(frame(.leftHalf), CGRect(x: 0, y: 25, width: 720, height: 875))
        XCTAssertEqual(frame(.rightHalf), CGRect(x: 720, y: 25, width: 720, height: 875))
        XCTAssertEqual(frame(.topHalf), CGRect(x: 0, y: 463, width: 1440, height: 438), "y up: top half starts mid-screen")
        XCTAssertEqual(frame(.topLeft), CGRect(x: 0, y: 463, width: 720, height: 438))
        XCTAssertEqual(frame(.bottomRight), CGRect(x: 720, y: 25, width: 720, height: 438))
        XCTAssertEqual(frame(.centerThird), CGRect(x: 480, y: 25, width: 480, height: 875))
        XCTAssertEqual(frame(.rightTwoThirds), CGRect(x: 480, y: 25, width: 960, height: 875))
        XCTAssertEqual(frame(.maximize), area)
        XCTAssertEqual(frame(.almostMaximize), CGRect(x: 72, y: 69, width: 1296, height: 788))
    }

    func testGapSurroundsScreenEdgesAndSplitsBetweenNeighbours() throws {
        let left = try XCTUnwrap(frame(.leftHalf, gap: 10))
        let right = try XCTUnwrap(frame(.rightHalf, gap: 10))
        XCTAssertEqual(left.minX, 10)
        XCTAssertEqual(left.minY, 35)
        XCTAssertEqual(left.maxY, 890)
        XCTAssertEqual(right.maxX, 1430)
        XCTAssertEqual(right.minX - left.maxX, 10, "exactly one gap between the two halves")
        XCTAssertEqual(left.width, right.width)
    }

    func testRepeatedHalfCyclesWidth() {
        XCTAssertEqual(frame(.leftHalf, step: 1)?.width, 960)
        XCTAssertEqual(frame(.leftHalf, step: 2)?.width, 480)
        XCTAssertEqual(frame(.leftHalf, step: 3)?.width, 720, "wraps around")
        XCTAssertEqual(frame(.rightHalf, step: 1), CGRect(x: 480, y: 25, width: 960, height: 875))
    }

    func testCenterKeepsSizeAndShrinksOnlyWhenTooBig() {
        XCTAssertEqual(frame(.center, current: CGRect(x: 5, y: 5, width: 800, height: 600)), CGRect(x: 320, y: 163, width: 800, height: 600))
        XCTAssertEqual(frame(.center, gap: 10, current: CGRect(x: 0, y: 0, width: 3000, height: 2000)),
                       CGRect(x: 10, y: 35, width: 1420, height: 855))
        XCTAssertNil(frame(.center))
    }

    func testAWindowWithAMinimumSizeStaysAgainstTheEdgeItWasSentTo() throws {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let right = try XCTUnwrap(WindowLayoutGeometry.frame(for: .rightThird, in: area, gap: 0))
        let fitted = WindowLayoutGeometry.fit(CGSize(width: 800, height: 900), toward: right, in: area)
        XCTAssertEqual(fitted.maxX, area.maxX)
        XCTAssertEqual(fitted.width, 800)
        let left = try XCTUnwrap(WindowLayoutGeometry.frame(for: .leftThird, in: area, gap: 0))
        XCTAssertEqual(WindowLayoutGeometry.fit(CGSize(width: 800, height: 900), toward: left, in: area).minX, 0)
        let center = try XCTUnwrap(WindowLayoutGeometry.frame(for: .centerThird, in: area, gap: 0))
        XCTAssertEqual(WindowLayoutGeometry.fit(CGSize(width: 800, height: 900), toward: center, in: area).midX, area.midX)
        let bottom = try XCTUnwrap(WindowLayoutGeometry.frame(for: .bottomHalf, in: area, gap: 0))
        let tall = WindowLayoutGeometry.fit(CGSize(width: 1440, height: 600), toward: bottom, in: area)
        XCTAssertEqual(tall.minY, 0, "AppKit coordinates: the bottom half grows upwards")
        let top = try XCTUnwrap(WindowLayoutGeometry.frame(for: .topHalf, in: area, gap: 0))
        XCTAssertEqual(WindowLayoutGeometry.fit(CGSize(width: 1440, height: 600), toward: top, in: area).maxY, area.maxY)
    }

    func testAPlacedWindowThatStaysLargerIsBroughtBackOnTheScreen() {
        // The right third of a 1440-point screen, for a window that is never narrower than 800 points.
        let area = CGRect(x: 0, y: 0, width: 1_440, height: 875)
        var placed = CGRect(x: 100, y: 100, width: 900, height: 600)
        let applied = WindowPlacement.place(at: CGRect(x: 960, y: 0, width: 480, height: 875), in: area, primaryHeight: 900, frame: { placed },
                                            setFrame: { placed = $0; placed.size.width = max(800, $0.width); return true })
        XCTAssertTrue(applied)
        XCTAssertEqual(placed, CGRect(x: 640, y: 25, width: 800, height: 875), "Accessibility coordinates: the menu bar is above")
    }

    func testAWindowThatRefusesItsPlaceIsLeftAlone() {
        var calls = 0
        let area = CGRect(x: 0, y: 0, width: 1_440, height: 875)
        XCTAssertFalse(WindowPlacement.place(at: area, in: area, primaryHeight: 900, frame: { nil }, setFrame: { _ in calls += 1; return false }))
        XCTAssertEqual(calls, 1)
    }

    func testAWindowLargerThanTheScreenStartsAtItsEdgeAndAFittingSideKeepsItsPlace() throws {
        let area = CGRect(x: 100, y: 50, width: 1000, height: 700)
        let right = try XCTUnwrap(WindowLayoutGeometry.frame(for: .rightHalf, in: area, gap: 10))
        let fitted = WindowLayoutGeometry.fit(CGSize(width: 1200, height: right.height), toward: right, in: area)
        XCTAssertEqual(fitted.minX, area.minX)
        XCTAssertEqual(fitted.minY, right.minY)
    }

    func testNonRegionActionsHaveNoFrame() {
        XCTAssertNil(frame(.nextDisplay))
        XCTAssertNil(frame(.restore))
    }

    func testMovingBetweenDisplaysKeepsRelativePlacement() {
        let external = CGRect(x: 1440, y: 0, width: 2560, height: 1415)
        let left = CGRect(x: 0, y: 25, width: 720, height: 875)
        XCTAssertEqual(WindowLayoutGeometry.move(left, from: area, to: external), CGRect(x: 1440, y: 0, width: 1280, height: 1415))
        let small = CGRect(x: 1000, y: 500, width: 400, height: 300)
        let moved = WindowLayoutGeometry.move(small, from: area, to: external)
        XCTAssertTrue(external.contains(moved))
    }

    func testFlipBetweenAccessibilityAndAppKitCoordinates() {
        let ax = CGRect(x: 100, y: 50, width: 400, height: 300)
        let appKit = WindowLayoutGeometry.flip(ax, primaryHeight: 900)
        XCTAssertEqual(appKit, CGRect(x: 100, y: 550, width: 400, height: 300))
        XCTAssertEqual(WindowLayoutGeometry.flip(appKit, primaryHeight: 900), ax, "flipping twice is the identity")
    }

    func testCyclingNeedsSameHalfActionWithinShortInterval() {
        let now = Date()
        XCTAssertEqual(WindowLayoutGeometry.nextStep(previous: (.leftHalf, 0, now - 1), action: .leftHalf, now: now, cycling: true), 1)
        XCTAssertEqual(WindowLayoutGeometry.nextStep(previous: (.leftHalf, 0, now - 3), action: .leftHalf, now: now, cycling: true), 0)
        XCTAssertEqual(WindowLayoutGeometry.nextStep(previous: (.leftHalf, 0, now), action: .rightHalf, now: now, cycling: true), 0)
        XCTAssertEqual(WindowLayoutGeometry.nextStep(previous: (.maximize, 0, now), action: .maximize, now: now, cycling: true), 0)
        XCTAssertEqual(WindowLayoutGeometry.nextStep(previous: (.leftHalf, 0, now), action: .leftHalf, now: now, cycling: false), 0)
    }
}

final class WindowLayoutSettingsTests: XCTestCase {
    func testDefaultShortcutsAreValidAndDistinct() {
        let settings = WindowLayoutSettings()
        XCTAssertFalse(settings.enabled)
        XCTAssertEqual(settings.conflicts, [])
        for action in WindowLayoutAction.allCases {
            XCTAssertTrue(action.defaultShortcut.isValidGlobalShortcut, action.rawValue)
        }
        XCTAssertEqual(WindowLayoutAction.leftHalf.defaultShortcut.displayName, "⌃⌥←")
        XCTAssertEqual(WindowLayoutAction.nextDisplay.defaultShortcut.displayName, "⌃⌥⌘→")
    }

    func testConflictsListTheLaterDuplicate() {
        var settings = WindowLayoutSettings()
        settings.shortcuts[.maximize] = WindowLayoutAction.leftHalf.defaultShortcut
        XCTAssertEqual(settings.conflicts, [.maximize])
    }

    func testRoundTripKeepsCustomAndSwitchedOffShortcuts() throws {
        var settings = WindowLayoutSettings()
        settings.enabled = true
        settings.gap = 8
        settings.shortcuts[.center] = KeyCombo(keyCode: 8, modifiers: [.command, .option])
        settings.shortcuts[.restore] = .some(nil)
        let decoded = try JSONDecoder().decode(WindowLayoutSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
        XCTAssertNil(decoded.shortcut(for: .restore))
        XCTAssertEqual(decoded.shortcut(for: .center)?.displayName, "⌥⌘C")
        XCTAssertEqual(decoded.shortcut(for: .leftHalf), WindowLayoutAction.leftHalf.defaultShortcut)
    }

    func testDecodingClampsGapAndDropsInvalidEntries() throws {
        let json = #"{"gap":99,"shortcuts":{"leftHalf":{"keyCode":0,"modifiers":8},"bogus":{"keyCode":0,"modifiers":4}},"disabled":["nope"]}"#
        let settings = try JSONDecoder().decode(WindowLayoutSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.gap, 24)
        XCTAssertTrue(settings.shortcuts.isEmpty, "⇧A alone is invalid; unknown actions are ignored")
    }

    // MARK: Size presets

    func testASizeKeepsTheTopLeftCornerOrCentresTheWindow() {
        let area = CGRect(x: 0, y: 0, width: 2_560, height: 1_415)
        let current = CGRect(x: 100, y: 500, width: 800, height: 600) // top edge at 1100
        XCTAssertEqual(WindowLayoutGeometry.sized(CGSize(width: 1_280, height: 800), from: current, in: area, centered: false),
                       CGRect(x: 100, y: 300, width: 1_280, height: 800))
        XCTAssertEqual(WindowLayoutGeometry.sized(CGSize(width: 1_280, height: 800), from: current, in: area, centered: true),
                       CGRect(x: 640, y: 308, width: 1_280, height: 800))
    }

    func testASizeThatWouldLeaveTheScreenMovesInsideAndATooLargeOneShrinks() {
        let area = CGRect(x: 0, y: 25, width: 1_440, height: 875)
        let nearRight = CGRect(x: 1_000, y: 100, width: 300, height: 200)
        XCTAssertEqual(WindowLayoutGeometry.sized(CGSize(width: 1_280, height: 800), from: nearRight, in: area, centered: false),
                       CGRect(x: 160, y: 25, width: 1_280, height: 800))
        XCTAssertEqual(WindowLayoutGeometry.sized(CGSize(width: 1_920, height: 1_080), from: nearRight, in: area, centered: false),
                       area)
    }

    func testPresetsHaveDefaultsClampTheirSizeAndRoundTrip() throws {
        let settings = WindowLayoutSettings()
        XCTAssertEqual(settings.sizePresets.map(\.title), ["1280 × 800", "1440 × 900", "1920 × 1080"])
        XCTAssertFalse(settings.centersSizedWindows)
        XCTAssertEqual(WindowSizePreset(width: 10, height: 99_999).title, "200 × 8192")
        var changed = settings
        changed.sizePresets = [WindowSizePreset(width: 1_024, height: 768, shortcut: KeyCombo(keyCode: 18, modifiers: [.control, .option, .command]))]
        changed.centersSizedWindows = true
        XCTAssertEqual(try JSONDecoder().decode(WindowLayoutSettings.self, from: JSONEncoder().encode(changed)), changed)
        let old = try JSONDecoder().decode(WindowLayoutSettings.self, from: Data(#"{"enabled":true}"#.utf8))
        XCTAssertEqual(old.sizePresets.map(\.title), settings.sizePresets.map(\.title), "settings saved before presets get the defaults")
    }

    func testAPresetShortcutTakenByAnActionOrAnEarlierPresetConflicts() {
        var settings = WindowLayoutSettings()
        let free = KeyCombo(keyCode: 18, modifiers: [.control, .option, .command])
        let first = WindowSizePreset(width: 1_280, height: 800, shortcut: free)
        let duplicate = WindowSizePreset(width: 1_440, height: 900, shortcut: free)
        let action = WindowSizePreset(width: 1_920, height: 1_080, shortcut: WindowLayoutAction.leftHalf.defaultShortcut)
        settings.sizePresets = [first, duplicate, action]
        XCTAssertEqual(settings.presetConflicts, [duplicate.id, action.id])
    }
}
