import XCTest
import MacPocketCore
@testable import MacPocketMenuBarOrganizer
import MacPocketTestSupport

final class MenuBarOrganizerSettingsTests: XCTestCase {
    private let own = "app.macpocket.MacPocket"

    // MARK: Groups

    func testAnApplicationLivesInExactlyOneGroup() {
        var settings = MenuBarOrganizerSettings()
        XCTAssertEqual(settings.group(of: "org.example.A"), .visible)
        XCTAssertTrue(settings.setGroup(.hidden, for: "org.example.A", ownBundleID: own))
        XCTAssertEqual(settings.group(of: "org.example.A"), .hidden)
        XCTAssertTrue(settings.setGroup(.alwaysHidden, for: "org.example.A", ownBundleID: own))
        XCTAssertEqual(settings.hidden, [])
        XCTAssertEqual(settings.alwaysHidden, ["org.example.A"])
        XCTAssertFalse(settings.setGroup(.alwaysHidden, for: "org.example.A", ownBundleID: own), "same group is not a change")
        XCTAssertTrue(settings.setGroup(.visible, for: "org.example.A", ownBundleID: own))
        XCTAssertEqual(settings.alwaysHidden, [])
        XCTAssertEqual(settings.group(of: "org.example.A"), .visible)
    }

    func testSystemOwnAndEmptyIdentifiersCanNeverBeHidden() {
        var settings = MenuBarOrganizerSettings()
        for id in ["", "com.apple.controlcenter", "com.apple.Foo.evil", own, String(repeating: "a", count: 1_025)] {
            XCTAssertFalse(settings.setGroup(.hidden, for: id, ownBundleID: own), id)
            XCTAssertFalse(settings.setGroup(.alwaysHidden, for: id, ownBundleID: own), id)
        }
        XCTAssertEqual(settings.hidden, [])
        XCTAssertEqual(settings.alwaysHidden, [])
        XCTAssertTrue(MenuBarOrganizerSettings.canHide("COM.APPLE.lookalike", ownBundleID: own), "case-sensitive exact prefix, like macOS")
        XCTAssertTrue(MenuBarOrganizerSettings.canHide("org.örnek.Uygulama", ownBundleID: own))
    }

    // MARK: Persistence

    func testRoundTripKeepsEveryOptionAndSortsGroups() {
        let defaults = temporaryDefaults()
        var settings = MenuBarOrganizerSettings()
        _ = settings.setGroup(.hidden, for: "org.example.B", ownBundleID: own)
        _ = settings.setGroup(.hidden, for: "org.example.A", ownBundleID: own)
        _ = settings.setGroup(.alwaysHidden, for: "org.example.C", ownBundleID: own)
        settings.showsControl = false
        settings.controlSymbol = .ellipsis
        settings.showsHiddenCount = false
        settings.rehideDelay = .ten
        settings.shortcut = KeyCombo(keyCode: 11, modifiers: [.control, .option])
        settings.collapsed = true
        settings.save(to: defaults)
        let loaded = MenuBarOrganizerSettings.load(from: defaults, ownBundleID: own)
        XCTAssertEqual(loaded, settings)
        XCTAssertEqual(loaded.hidden, ["org.example.A", "org.example.B"])
    }

    func testFreshDefaultsAreDocumented() {
        let settings = MenuBarOrganizerSettings.load(from: temporaryDefaults(), ownBundleID: own)
        XCTAssertEqual(settings, MenuBarOrganizerSettings())
        XCTAssertTrue(settings.showsControl)
        XCTAssertEqual(settings.controlSymbol, .eye)
        XCTAssertTrue(settings.showsHiddenCount)
        XCTAssertEqual(settings.rehideDelay, .thirty)
        XCTAssertNil(settings.shortcut)
        XCTAssertFalse(settings.collapsed, "the first enable reveals everything while the person sorts the groups")
    }

    func testLegacyHiddenApplicationsMoveIntoTheHiddenGroupWithoutWriting() {
        let defaults = temporaryDefaults()
        defaults.set(["org.example.Legacy", "com.apple.Siri", "org.example.Legacy", ""], forKey: MenuBarOrganizerSettings.legacyHiddenKey)
        let settings = MenuBarOrganizerSettings.load(from: defaults, ownBundleID: own)
        XCTAssertEqual(settings.hidden, ["org.example.Legacy"])
        XCTAssertEqual(settings.alwaysHidden, [])
        XCTAssertNil(defaults.object(forKey: MenuBarOrganizerSettings.storageKey), "loading never writes")
        settings.save(to: defaults)
        XCTAssertNil(defaults.object(forKey: MenuBarOrganizerSettings.legacyHiddenKey), "the first save retires the old key")
    }

    func testWrongTypedLegacyValueIsIgnored() {
        let defaults = temporaryDefaults()
        defaults.set(42, forKey: MenuBarOrganizerSettings.legacyHiddenKey)
        XCTAssertEqual(MenuBarOrganizerSettings.load(from: defaults, ownBundleID: own), MenuBarOrganizerSettings())
        defaults.set([1, 2, 3], forKey: MenuBarOrganizerSettings.legacyHiddenKey)
        XCTAssertEqual(MenuBarOrganizerSettings.load(from: defaults, ownBundleID: own), MenuBarOrganizerSettings())
    }

    func testCorruptStoredValuesAreClampedNotFatal() throws {
        let defaults = temporaryDefaults()
        let json = """
        {"hidden":["org.example.Both","com.apple.controlcenter","app.macpocket.MacPocket","org.example.A","org.example.A",""],
         "alwaysHidden":["org.example.Both"],"controlSymbol":"sparkles","rehideDelay":7,"showsControl":"yes","collapsed":true}
        """
        defaults.set(Data(json.utf8), forKey: MenuBarOrganizerSettings.storageKey)
        let settings = MenuBarOrganizerSettings.load(from: defaults, ownBundleID: own)
        XCTAssertEqual(settings.hidden, ["org.example.A"])
        XCTAssertEqual(settings.alwaysHidden, ["org.example.Both"], "a corrupt id in both lists stays always hidden")
        XCTAssertEqual(settings.controlSymbol, .eye)
        XCTAssertEqual(settings.rehideDelay, .thirty)
        XCTAssertTrue(settings.showsControl)
        XCTAssertTrue(settings.collapsed, "valid fields survive a corrupt neighbour")

        defaults.set(Data("not json".utf8), forKey: MenuBarOrganizerSettings.storageKey)
        XCTAssertEqual(MenuBarOrganizerSettings.load(from: defaults, ownBundleID: own), MenuBarOrganizerSettings())
        defaults.set(12, forKey: MenuBarOrganizerSettings.storageKey)
        XCTAssertEqual(MenuBarOrganizerSettings.load(from: defaults, ownBundleID: own), MenuBarOrganizerSettings())
    }

    func testHugeStoredListsAreCapped() throws {
        let defaults = temporaryDefaults()
        let ids = (0..<5_000).map { "org.example.app\($0)" }
        let data = try JSONSerialization.data(withJSONObject: ["hidden": ids, "alwaysHidden": ids.reversed()])
        defaults.set(data, forKey: MenuBarOrganizerSettings.storageKey)
        let settings = MenuBarOrganizerSettings.load(from: defaults, ownBundleID: own)
        XCTAssertLessThanOrEqual(settings.hidden.count + settings.alwaysHidden.count, MenuBarOrganizerSettings.maximumApplications * 2)
        XCTAssertLessThanOrEqual(settings.alwaysHidden.count, MenuBarOrganizerSettings.maximumApplications)
        XCTAssertTrue(Set(settings.hidden).isDisjoint(with: settings.alwaysHidden))
    }

    func testRehideDelaysAndSymbols() {
        XCTAssertNil(MenuBarRehideDelay.never.seconds)
        XCTAssertEqual(MenuBarRehideDelay.allCases.compactMap(\.seconds), [5, 10, 30, 60])
        XCTAssertEqual(MenuBarControlSymbol.eye.symbolName(collapsed: true), "eye.slash")
        XCTAssertEqual(MenuBarControlSymbol.eye.symbolName(collapsed: false), "eye")
        XCTAssertEqual(MenuBarControlSymbol.chevron.symbolName(collapsed: true), "chevron.left")
        XCTAssertEqual(MenuBarControlSymbol.ellipsis.symbolName(collapsed: false), "ellipsis.circle.fill")
        XCTAssertEqual(MenuBarControlSymbol.dot.symbolName(collapsed: true), "circle.fill")
    }

    // MARK: Allowlist

    private func groups() -> MenuBarOrganizerSettings {
        var settings = MenuBarOrganizerSettings()
        _ = settings.setGroup(.hidden, for: "org.example.Hidden", ownBundleID: own)
        _ = settings.setGroup(.alwaysHidden, for: "org.example.Never", ownBundleID: own)
        _ = settings.setGroup(.hidden, for: "org.example.NotRunning", ownBundleID: own)
        return settings
    }

    private let running: Set<String> = ["org.example.Visible", "org.example.Hidden", "org.example.Never", "com.apple.Safari"]

    func testCollapsedAllowsOnlyVisibleSystemAndOwn() throws {
        let allowed = try XCTUnwrap(MenuBarAllowlist.allowed(running: running, settings: groups(), mode: .collapsed, ownBundleID: own))
        XCTAssertTrue(allowed.isSuperset(of: ["org.example.Visible", "com.apple.Safari", own]))
        XCTAssertTrue(allowed.isSuperset(of: MenuBarAllowlist.systemBundleIDs))
        XCTAssertFalse(allowed.contains("org.example.Hidden"))
        XCTAssertFalse(allowed.contains("org.example.Never"))
    }

    func testExpandedStillHidesTheAlwaysHiddenGroup() throws {
        let allowed = try XCTUnwrap(MenuBarAllowlist.allowed(running: running, settings: groups(), mode: .expanded, ownBundleID: own))
        XCTAssertTrue(allowed.contains("org.example.Hidden"))
        XCTAssertFalse(allowed.contains("org.example.Never"))
    }

    func testARestrictionStillCoversAppsThatQuit() throws {
        let applied = try XCTUnwrap(MenuBarAllowlist.allowed(running: running, settings: groups(), mode: .collapsed, ownBundleID: own))
        let fewer = try XCTUnwrap(MenuBarAllowlist.allowed(running: running.subtracting(["com.apple.Safari"]), settings: groups(),
                                                           mode: .collapsed, ownBundleID: own))
        XCTAssertTrue(MenuBarAllowlist.covers(applied, allowed: fewer, settings: groups(), mode: .collapsed, ownBundleID: own))
    }

    func testARestrictionDoesNotCoverANewAppOrANewlyHiddenOne() throws {
        let applied = try XCTUnwrap(MenuBarAllowlist.allowed(running: running, settings: groups(), mode: .collapsed, ownBundleID: own))
        let more = try XCTUnwrap(MenuBarAllowlist.allowed(running: running.union(["org.example.New"]), settings: groups(),
                                                          mode: .collapsed, ownBundleID: own))
        XCTAssertFalse(MenuBarAllowlist.covers(applied, allowed: more, settings: groups(), mode: .collapsed, ownBundleID: own))
        var hidesVisible = groups()
        _ = hidesVisible.setGroup(.hidden, for: "org.example.Visible", ownBundleID: own)
        let now = try XCTUnwrap(MenuBarAllowlist.allowed(running: running, settings: hidesVisible, mode: .collapsed, ownBundleID: own))
        XCTAssertFalse(MenuBarAllowlist.covers(applied, allowed: now, settings: hidesVisible, mode: .collapsed, ownBundleID: own))
        let afterQuit = try XCTUnwrap(MenuBarAllowlist.allowed(running: running.subtracting(["org.example.Visible"]), settings: hidesVisible,
                                                               mode: .collapsed, ownBundleID: own))
        XCTAssertFalse(MenuBarAllowlist.covers(applied, allowed: afterQuit, settings: hidesVisible, mode: .collapsed, ownBundleID: own),
                       "the app is on the list in force but hidden now, even after it quits")
    }

    func testNothingToHideReleasesTheRestriction() {
        XCTAssertNil(MenuBarAllowlist.allowed(running: running, settings: groups(), mode: .revealAll, ownBundleID: own))
        var onlyHidden = MenuBarOrganizerSettings()
        _ = onlyHidden.setGroup(.hidden, for: "org.example.Hidden", ownBundleID: own)
        XCTAssertNil(MenuBarAllowlist.allowed(running: running, settings: onlyHidden, mode: .expanded, ownBundleID: own))
        XCTAssertNil(MenuBarAllowlist.allowed(running: ["org.example.Visible"], settings: groups(), mode: .collapsed, ownBundleID: own),
                     "hidden apps that aren't running hide nothing")
        XCTAssertNil(MenuBarAllowlist.allowed(running: running, settings: MenuBarOrganizerSettings(), mode: .collapsed, ownBundleID: own))
    }

    func testOneOpenedApplicationCanBeLetThroughAlone() throws {
        let allowed = try XCTUnwrap(MenuBarAllowlist.allowed(running: running, settings: groups(), mode: .collapsed, ownBundleID: own,
                                                             alsoShowing: ["org.example.Never"]))
        XCTAssertTrue(allowed.contains("org.example.Never"))
        XCTAssertFalse(allowed.contains("org.example.Hidden"), "only the opened app, not its whole group")
        XCTAssertNil(MenuBarAllowlist.allowed(running: running, settings: groups(), mode: .expanded, ownBundleID: own, alsoShowing: ["org.example.Never"]))
    }

    func testAFullGroupRefusesInsteadOfDroppingTheApp() {
        var settings = MenuBarOrganizerSettings()
        for index in 0..<MenuBarOrganizerSettings.maximumApplications {
            settings.setGroup(.alwaysHidden, for: "org.example.app\(index)", ownBundleID: own)
        }
        settings.setGroup(.hidden, for: "org.example.Extra", ownBundleID: own)
        XCTAssertFalse(settings.setGroup(.alwaysHidden, for: "org.example.Extra", ownBundleID: own))
        XCTAssertEqual(settings.group(of: "org.example.Extra"), .hidden, "stays where it was")
    }

    func testBlockedApplicationsNeverIncludeProtectedOnes() {
        XCTAssertEqual(MenuBarAllowlist.blocked(running: running, settings: groups(), mode: .collapsed, ownBundleID: own),
                       ["org.example.Hidden", "org.example.Never"])
        XCTAssertEqual(MenuBarAllowlist.blocked(running: running, settings: groups(), mode: .expanded, ownBundleID: own), ["org.example.Never"])
        XCTAssertEqual(MenuBarAllowlist.blocked(running: running, settings: groups(), mode: .revealAll, ownBundleID: own), [])
    }

    /// Settings listeners reload only when a key in `storageKeys` changes, so `load` reads nothing outside it.
    func testLoadReadsOnlyItsStorageKeys() throws {
        let defaults = try recordingDefaults()
        assertReads(defaults, within: MenuBarOrganizerSettings.storageKeys) { _ = MenuBarOrganizerSettings.load(from: defaults, ownBundleID: nil) }
        MenuBarOrganizerSettings().save(to: defaults)
        assertReads(defaults, within: MenuBarOrganizerSettings.storageKeys) { _ = MenuBarOrganizerSettings.load(from: defaults, ownBundleID: nil) }
    }
}
