import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class MouseButtonTests: XCTestCase {
    private func input(_ id: Int = 3) -> MouseButtonInput { MouseButtonInput(rawValue: id)! }
    func testPrimaryButtonsAndOutOfRangeCannotBeAssigned() {
        for invalid in [-1, 0, 1, 32, 99, 102, Int.max] { XCTAssertNil(MouseButtonInput(rawValue: invalid)) }
        XCTAssertEqual(MouseButtonInput.allCases.count, 32)
        XCTAssertFalse(input(2).isWheel)
        XCTAssertTrue(input(100).isWheel)
    }
    /// Back and forward buttons already go back and forward on their own: a fresh setup leaves every button as
    /// it is, so turning the module on changes nothing until the person picks an action.
    func testModuleStartsDisabledAndLeavesEveryButtonUnchanged() {
        var settings = MouseButtonSettings()
        XCTAssertFalse(settings.enabled)
        XCTAssertTrue(settings.bindings.isEmpty)
        settings.enabled = true
        for number in [2, 3, 4, 100, 101] {
            XCTAssertEqual(settings.binding(for: input(number), application: "app").action, .native)
        }
    }
    /// Back and forward are asked of the frontmost app (its Back/Forward menu item) and fall back to the mouse's
    /// own back and forward buttons, which apps without such an item understand; ⌘[ is not universal (VS Code
    /// uses ⌃-, and Chromium apps on a Turkish layout listen for ⌘Ğ).
    func testBackAndForwardAreAppCommandsNotFixedKeys() {
        XCTAssertNil(MouseButtonBinding(.back).keyCombo)
        XCTAssertNil(MouseButtonBinding(.forward).keyCombo)
        XCTAssertEqual(MouseButtonBinding(.back).effect, .appCommand(.back))
        XCTAssertEqual(MouseButtonBinding(.forward).effect, .appCommand(.forward))
        XCTAssertTrue(MouseButtonBinding(.back).isExecutable(on: input(3)))
    }
    func testPerAppInheritanceExplicitOptOutAndExclusionPriority() {
        var settings = MouseButtonSettings()
        settings.enabled = true
        settings.set(.init(.back), for: input(), application: nil)
        XCTAssertEqual(settings.binding(for: input(), application: "app").action, .back)
        settings.set(.init(.native), for: input(), application: "app")
        XCTAssertEqual(settings.binding(for: input(), application: "app").action, .native)
        XCTAssertEqual(settings.binding(for: input(), application: "other").action, .back)
        settings.set(.init(.copy), for: input(), application: "app")
        XCTAssertEqual(settings.binding(for: input(), application: "app").action, .copy)
        settings.excludedBundleIDs = ["app"]
        XCTAssertEqual(settings.binding(for: input(), application: "app").action, .native)
        settings.excludedBundleIDs = []
        settings.set(nil, for: input(), application: "app")
        XCTAssertEqual(settings.binding(for: input(), application: "app").action, .back)
    }
    func testIncompleteAndUnsupportedShortcutsPassThrough() {
        XCTAssertFalse(MouseButtonBinding(.shortcut).isExecutable)
        XCTAssertFalse(MouseButtonBinding(.shortcut, shortcut: .init(keyCode: .max, modifiers: .command)).isExecutable)
        XCTAssertFalse(MouseButtonBinding(.shortcut, shortcut: .init(keyCode: 8, modifiers: .init(rawValue: 32))).isExecutable)
        XCTAssertTrue(MouseButtonBinding(.shortcut, shortcut: .init(keyCode: 36, modifiers: [])).isExecutable)
        XCTAssertTrue(MouseButtonBinding(.shelf).isExecutable)
    }
    func testConsumedPressOwnsDragAndReleaseAcrossSettingsChange() {
        var router = MouseButtonRouter()
        XCTAssertEqual(router.button(3, phase: .down, proposed: .init(.copy)), .perform(.init(.copy)))
        XCTAssertEqual(router.button(3, phase: .drag, proposed: nil), .consume)
        XCTAssertEqual(router.button(3, phase: .up, proposed: nil), .consume)
        XCTAssertEqual(router.button(3, phase: .up, proposed: .init(.paste)), .pass)
        XCTAssertTrue(router.pressed.isEmpty)
    }
    func testUnmappedPressNeverSwallowsItsReleaseWhenMappingIsAdded() {
        var router = MouseButtonRouter()
        XCTAssertEqual(router.button(3, phase: .down, proposed: nil), .pass)
        XCTAssertEqual(router.button(3, phase: .drag, proposed: .init(.copy)), .pass)
        XCTAssertEqual(router.button(3, phase: .up, proposed: .init(.copy)), .pass)
    }
    func testDuplicateDownDoesNotFireTwiceAndMultipleButtonsAreIndependent() {
        var router = MouseButtonRouter()
        XCTAssertEqual(router.button(3, phase: .down, proposed: .init(.copy)), .perform(.init(.copy)))
        XCTAssertEqual(router.button(3, phase: .down, proposed: .init(.paste)), .consume)
        XCTAssertEqual(router.button(4, phase: .down, proposed: .init(.paste)), .perform(.init(.paste)))
        XCTAssertEqual(router.pressed, [3, 4])
        XCTAssertEqual(router.button(3, phase: .up, proposed: nil), .consume)
        XCTAssertEqual(router.pressed, [4])
        router.reset()
        XCTAssertTrue(router.pressed.isEmpty)
    }
    func testPrimaryButtonRemainsNativeEvenWithProposedAction() {
        var router = MouseButtonRouter()
        for id in [0, 1, 100] { XCTAssertEqual(router.button(id, phase: .down, proposed: .init(.copy)), .pass) }
    }
    func testSideWheelIgnoresContinuousDiagonalVerticalAndInvalidPackets() {
        XCTAssertEqual(MouseButtonInput.wheel(vertical: 0, horizontal: 2, continuous: false), input(100))
        XCTAssertEqual(MouseButtonInput.wheel(vertical: 0, horizontal: -2, continuous: false), input(101))
        XCTAssertNil(MouseButtonInput.wheel(vertical: 0, horizontal: 2, continuous: true))
        XCTAssertNil(MouseButtonInput.wheel(vertical: 2, horizontal: 2, continuous: false))
        XCTAssertNil(MouseButtonInput.wheel(vertical: -3, horizontal: 2, continuous: false))
        XCTAssertNil(MouseButtonInput.wheel(vertical: .nan, horizontal: 2, continuous: false))
        XCTAssertNil(MouseButtonInput.wheel(vertical: 0, horizontal: .infinity, continuous: false))
    }
    func testSideWheelBurstGateConsumesChatterAndRearmsAfterQuietOrDirectionChange() {
        var router = MouseButtonRouter()
        let action = MouseButtonBinding(.copy)
        XCTAssertEqual(router.wheel(input(100), at: 1, proposed: action), .perform(action))
        XCTAssertEqual(router.wheel(input(100), at: 1.01, proposed: action), .consume)
        XCTAssertEqual(router.wheel(input(100), at: 1.1, proposed: action), .consume)
        XCTAssertEqual(router.wheel(input(101), at: 1.11, proposed: action), .perform(action))
        XCTAssertEqual(router.wheel(input(101), at: 1.4, proposed: action), .perform(action))
        XCTAssertEqual(router.wheel(input(100), at: .nan, proposed: action), .pass)
        router.reset()
        XCTAssertEqual(router.wheel(input(101), at: 1.41, proposed: action), .perform(action))
    }
    func testRoundTripAndFilteringOfImportedInvalidButtons() throws {
        let defaults = temporaryDefaults()
        var settings = MouseButtonSettings()
        settings.enabled = true
        settings.set(.init(.shortcut, shortcut: .init(keyCode: 8, modifiers: [.command, .shift])), for: input(8), application: "app")
        settings.excludedBundleIDs = ["other"]
        settings.save(to: defaults)
        XCTAssertEqual(MouseButtonSettings.load(from: defaults), settings)
        settings.bindings["0"] = .init(.copy)
        settings.bindings["garbage"] = .init(.paste)
        settings.profiles["app"]?["1"] = .init(.copy)
        settings.save(to: defaults)
        let loaded = MouseButtonSettings.load(from: defaults)
        XCTAssertNil(loaded.bindings["0"])
        XCTAssertNil(loaded.bindings["garbage"])
        XCTAssertNil(loaded.profiles["app"]?["1"])
        defaults.set(Data("bad".utf8), forKey: MouseButtonSettings.storageKey)
        XCTAssertFalse(MouseButtonSettings.load(from: defaults).enabled)
    }
    func testExtremeScrollDeltaAndMutatedSettingsAreFiniteAndBounded() {
        var settings = MouseScrollSettings()
        settings.enabled = true
        settings.linear = false
        settings.verticalSpeed = .infinity; settings.horizontalSpeed = .infinity
        XCTAssertEqual(MouseScrollTransform.plan(vertical: .min, horizontal: .max, isContinuous: false, settings: settings), .lines(vertical: -10_000, horizontal: 10_000))
        settings.smooth = true
        XCTAssertEqual(MouseScrollTransform.plan(vertical: .min, horizontal: .max, isContinuous: false, settings: settings), .glide(vertical: -100_000, horizontal: 100_000))
    }
    func testSmoothScrollRejectsNonfiniteInputAndBoundsBacklog() {
        var scroller = SmoothScroller()
        scroller.add(vertical: .nan, horizontal: 1, frames: 10)
        XCTAssertTrue(scroller.isIdle)
        scroller.add(vertical: .greatestFiniteMagnitude, horizontal: -.greatestFiniteMagnitude, frames: .max)
        var count = 0, total = 0.0
        while !scroller.isIdle { let step = scroller.nextFrame(); XCTAssertTrue(step.vertical.isFinite); total += step.vertical; count += 1 }
        XCTAssertEqual(count, 240)
        XCTAssertEqual(total, 1_000_000, accuracy: 0.001)
    }

    // MARK: - Actions

    func testActionRawValuesAreStablePersistedIdentifiers() {
        XCTAssertEqual(MouseButtonAction.allCases.map(\.rawValue), [
            "native", "back", "forward", "copy", "paste", "shortcut", "commandBar", "clipboard", "shelf",
            "missionControl", "appExpose", "showDesktop", "applications", "spaceLeft", "spaceRight",
            "closeTab", "newTab", "reopenTab", "playPause", "volumeUp", "volumeDown", "mute", "middleClick",
            "previousTab", "nextTab", "leftSidebar", "rightSidebar", "optionClick", "reopenOrNewTab"])
        for action in MouseButtonAction.allCases { XCTAssertFalse(action.localizedTitle.isEmpty, action.rawValue) }
    }
    func testUnknownStoredActionDecodesAsNativeWithoutLosingOtherBindings() throws {
        let json = #"{"enabled":true,"bindings":{"3":{"action":"teleport"},"4":{"action":"forward"}},"profiles":{},"excludedBundleIDs":[]}"#
        let defaults = temporaryDefaults()
        defaults.set(Data(json.utf8), forKey: MouseButtonSettings.storageKey)
        let loaded = MouseButtonSettings.load(from: defaults)
        XCTAssertTrue(loaded.enabled)
        XCTAssertEqual(loaded.bindings["3"]?.action, .native)
        XCTAssertEqual(loaded.bindings["4"]?.action, .forward)
    }
    func testEveryActionHasExactlyOneEffect() {
        XCTAssertEqual(MouseButtonBinding(.closeTab).effect, .keys(.init(keyCode: 13, modifiers: .command)))
        XCTAssertEqual(MouseButtonBinding(.newTab).effect, .keys(.init(keyCode: 17, modifiers: .command)))
        XCTAssertEqual(MouseButtonBinding(.reopenTab).effect, .keys(.init(keyCode: 17, modifiers: [.command, .shift])))
        XCTAssertEqual(MouseButtonBinding(.reopenOrNewTab).effect, .reopenOrNewTab)
        XCTAssertEqual(MouseButtonBinding(.spaceLeft).effect, .keys(.init(keyCode: 123, modifiers: .control)))
        XCTAssertEqual(MouseButtonBinding(.spaceRight).effect, .keys(.init(keyCode: 124, modifiers: .control)))
        XCTAssertEqual(MouseButtonBinding(.playPause).effect, .media(.playPause))
        XCTAssertEqual(MouseButtonBinding(.volumeUp).effect, .media(.volumeUp))
        XCTAssertEqual(MouseButtonBinding(.volumeDown).effect, .media(.volumeDown))
        XCTAssertEqual(MouseButtonBinding(.mute).effect, .media(.mute))
        XCTAssertEqual(MouseButtonBinding(.missionControl).effect, .dock(.missionControl))
        XCTAssertEqual(MouseButtonBinding(.appExpose).effect, .dock(.appExpose))
        XCTAssertEqual(MouseButtonBinding(.showDesktop).effect, .dock(.showDesktop))
        XCTAssertEqual(MouseButtonBinding(.applications).effect, .applications)
        XCTAssertEqual(MouseButtonBinding(.middleClick).effect, .middleClick)
        XCTAssertEqual(MouseButtonBinding(.optionClick).effect, .optionClick)
        XCTAssertEqual(MouseButtonBinding(.previousTab).effect, .appCommand(.previousTab))
        XCTAssertEqual(MouseButtonBinding(.nextTab).effect, .appCommand(.nextTab))
        XCTAssertEqual(MouseButtonBinding(.leftSidebar).effect, .appCommand(.leftSidebar))
        XCTAssertEqual(MouseButtonBinding(.rightSidebar).effect, .appCommand(.rightSidebar))
        XCTAssertEqual(MouseButtonBinding(.native).effect, .none)
        XCTAssertEqual(MouseButtonBinding(.shortcut).effect, .none, "an unrecorded shortcut does nothing")
        for action in MouseButtonAction.allCases where ![.native, .shortcut].contains(action) {
            XCTAssertTrue(MouseButtonBinding(action).isExecutable, action.rawValue)
        }
    }
    func testNXMediaKeyCodesMatchTheSystemConstants() {
        // NX_KEYTYPE_SOUND_UP 0, NX_KEYTYPE_SOUND_DOWN 1, NX_KEYTYPE_MUTE 7, NX_KEYTYPE_PLAY 16 (ev_keymap.h).
        XCTAssertEqual(MediaKey.volumeUp.rawValue, 0)
        XCTAssertEqual(MediaKey.volumeDown.rawValue, 1)
        XCTAssertEqual(MediaKey.mute.rawValue, 7)
        XCTAssertEqual(MediaKey.playPause.rawValue, 16)
    }
    func testMiddleClickOnTheMiddleButtonItselfPassesThrough() {
        XCTAssertFalse(MouseButtonBinding(.middleClick).isExecutable(on: input(2)))
        XCTAssertTrue(MouseButtonBinding(.middleClick).isExecutable(on: input(3)))
        XCTAssertTrue(MouseButtonBinding(.copy).isExecutable(on: input(2)))
        XCTAssertTrue(MouseButtonBinding(.optionClick).isExecutable(on: input(2)))
        XCTAssertTrue(MouseButtonBinding(.nextTab).isExecutable(on: input(2)))
    }
    func testMenuSectionsListEveryActionOnceAndHideApplicationsWhenMissing() {
        let all = MouseButtonAction.menuSections(applicationsAvailable: true).flatMap(\.actions)
        XCTAssertEqual(all.count, MouseButtonAction.allCases.count)
        XCTAssertEqual(Set(all), Set(MouseButtonAction.allCases))
        XCTAssertEqual(all.first, .native)
        XCTAssertEqual(all.last, .shortcut)
        let withoutApps = MouseButtonAction.menuSections(applicationsAvailable: false).flatMap(\.actions)
        XCTAssertFalse(withoutApps.contains(.applications))
        XCTAssertEqual(withoutApps.count, MouseButtonAction.allCases.count - 1)
        let sections = MouseButtonAction.menuSections(applicationsAvailable: true)
        func section(containing action: MouseButtonAction) -> String? { sections.first { $0.actions.contains(action) }?.title }
        XCTAssertEqual(section(containing: .previousTab), section(containing: .closeTab))
        XCTAssertEqual(section(containing: .nextTab), section(containing: .closeTab))
        XCTAssertEqual(section(containing: .optionClick), section(containing: .middleClick))
        XCTAssertEqual(sections.first { $0.actions.contains(.leftSidebar) }?.actions, [.leftSidebar, .rightSidebar])
    }
    func testNewActionsRoundTripThroughStoredSettings() throws {
        let defaults = temporaryDefaults()
        var settings = MouseButtonSettings()
        let added: [MouseButtonAction] = [.previousTab, .nextTab, .leftSidebar, .rightSidebar, .optionClick]
        for (offset, action) in added.enumerated() { settings.bindings[String(5 + offset)] = .init(action) }
        settings.save(to: defaults)
        let loaded = MouseButtonSettings.load(from: defaults)
        XCTAssertEqual(added.enumerated().map { loaded.bindings[String(5 + $0.offset)]?.action }, added)
        let stored = try XCTUnwrap(String(data: XCTUnwrap(defaults.data(forKey: MouseButtonSettings.storageKey)), encoding: .utf8))
        for action in added { XCTAssertTrue(stored.contains("\"\(action.rawValue)\""), action.rawValue) }
    }

    // MARK: - App profiles

    /// Mouse buttons share the Trackpad's app list: switching an app off keeps its profile, a copy replaces the
    /// target's, and the list says which row acts in an app.
    func testProfilesShareTheAppListRules() {
        var settings = MouseButtonSettings()
        settings.enabled = true
        settings.set(.init(.back), for: input(3), application: nil)
        settings.set(.init(.copy), for: input(4), application: "safari")
        XCTAssertEqual(settings.overriddenCount(for: "safari"), 1)
        XCTAssertEqual(settings.governingApplication(for: "safari"), "safari")
        XCTAssertNil(settings.governingApplication(for: "notes"), "an app without a profile follows the global row")
        XCTAssertNil(settings.governingApplication(for: nil))

        XCTAssertTrue(settings.setAppEnabled(false, in: "safari"))
        XCTAssertEqual(settings.binding(for: input(4), application: "safari").action, .native)
        XCTAssertEqual(settings.binding(for: input(3), application: "safari").action, .native, "not even the global ones")
        XCTAssertEqual(settings.profiles["safari"]?[input(4).key], .init(.copy), "the profile stays")
        XCTAssertTrue(settings.setAppEnabled(true, in: "safari"))
        XCTAssertEqual(settings.binding(for: input(4), application: "safari").action, .copy)
        XCTAssertEqual(settings.binding(for: input(3), application: "safari").action, .back, "the rest is inherited")

        XCTAssertTrue(settings.copyProfile(from: "safari", to: "chrome"))
        XCTAssertEqual(settings.binding(for: input(4), application: "chrome").action, .copy)
        XCTAssertFalse(settings.copyProfile(from: "safari", to: "safari"))
        XCTAssertEqual(settings.listedApplications, ["chrome", "safari"])
    }

    func testAddingAProfileKeepsAnExistingOneAndStopsAtTheLimit() {
        var settings = MouseButtonSettings()
        settings.set(.init(.copy), for: input(4), application: "safari")
        XCTAssertTrue(settings.addProfile(for: "safari"))
        XCTAssertEqual(settings.overriddenCount(for: "safari"), 1, "adding again keeps the assignments")
        for index in settings.profiles.count..<MouseButtonSettings.maximumProfiles { settings.profiles["app\(index)"] = [:] }
        XCTAssertFalse(settings.addProfile(for: "one.too.many"))
        XCTAssertNil(settings.profiles["one.too.many"])
        XCTAssertFalse(settings.addProfile(for: ""))
    }

    /// Settings saved before profiles could be switched off still load, with excluded apps as switched-off rows.
    func testStoredSettingsFromEarlierVersionsLoad() throws {
        let defaults = temporaryDefaults()
        let json = #"{"enabled":true,"bindings":{"3":{"action":"back"},"4":{"action":"forward"}},"profiles":{"safari":{"3":{"action":"copy"}}},"excludedBundleIDs":["game"]}"#
        defaults.set(Data(json.utf8), forKey: MouseButtonSettings.storageKey)
        let loaded = MouseButtonSettings.load(from: defaults)
        XCTAssertEqual(loaded.bindings["3"], .init(.back), "a stored back binding is kept")
        XCTAssertEqual(loaded.listedApplications, ["game", "safari"])
        XCTAssertFalse(loaded.appEnabled(in: "game"))
    }
}

