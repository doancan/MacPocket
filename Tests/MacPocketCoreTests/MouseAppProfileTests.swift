@testable import MacPocketCore
import MacPocketTestSupport
import XCTest

/// Per-app scroll settings, and the one list of apps the mouse's two tabs share.
final class MouseAppProfileTests: XCTestCase {
    private let editor = "com.example.editor", game = "com.example.game"

    // MARK: - Overrides

    func testAnAppChangesOnlyWhatItSets() {
        var settings = MouseScrollSettings()
        settings.enabled = true
        settings.mouseDirection = .natural
        settings.verticalSpeed = 2
        settings.profiles[editor] = .init()
        settings.profiles[editor]?.smooth = true
        settings.profiles[editor]?.mouseDirection = .system
        let own = settings.effective(in: editor)
        XCTAssertTrue(own.smooth)
        XCTAssertNil(own.mouseDirection, "follows macOS although the other apps do not")
        XCTAssertEqual(own.verticalSpeed, 2, "the rest is inherited")
        XCTAssertTrue(own.enabled)
        XCTAssertEqual(settings.overriddenCount(for: editor), 2)

        settings.verticalSpeed = 3
        XCTAssertEqual(settings.effective(in: editor).verticalSpeed, 3, "a later general change reaches the app")
        settings.profiles[editor]?.smooth = nil
        XCTAssertFalse(settings.effective(in: editor).smooth, "back to the general setting")

        var general = settings
        general.profiles = [:]
        XCTAssertEqual(settings.effective(in: game), general)
        XCTAssertEqual(settings.effective(in: nil), general)
    }

    func testEveryOverrideReachesTheSettings() {
        var overrides = MouseScrollOverrides()
        overrides.trackpadDirection = .standard
        overrides.mouseDirection = .natural
        overrides.verticalSpeed = 0.5
        overrides.horizontalSpeed = 2.5
        overrides.reverseHorizontal = true
        overrides.linear = false
        overrides.linesPerNotch = 7
        overrides.smooth = true
        overrides.smoothDurationMilliseconds = 300
        overrides.optionMultiplier = 3
        overrides.shiftScrollsHorizontally = true
        XCTAssertEqual(overrides.count, Mirror(reflecting: overrides).children.count, "each is counted")
        var expected = MouseScrollSettings()
        expected.trackpadDirection = .standard
        expected.mouseDirection = .natural
        expected.verticalSpeed = 0.5
        expected.horizontalSpeed = 2.5
        expected.reverseHorizontal = true
        expected.linear = false
        expected.linesPerNotch = 7
        expected.smooth = true
        expected.smoothDurationMilliseconds = 300
        expected.optionMultiplier = 3
        expected.shiftScrollsHorizontally = true
        var settings = MouseScrollSettings()
        settings.profiles[editor] = overrides
        XCTAssertEqual(settings.effective(in: editor), expected)
    }

    /// A listed app may have no scroll profile yet: it is only switched off, or has only buttons. Loading keeps 128, so
    /// one more would push out another app's.
    func testTheFirstChangeInAnAppRespectsTheProfileLimit() {
        var settings = MouseScrollSettings()
        for index in 1..<MouseScrollSettings.maximumProfiles { settings.profiles["app\(index)"] = .init() }
        XCTAssertTrue(settings.setOwn(2, for: \.verticalSpeed, in: editor))
        XCTAssertEqual(settings.profiles[editor]?.verticalSpeed, 2)
        let full = settings
        XCTAssertFalse(settings.setOwn(2, for: \.verticalSpeed, in: game))
        XCTAssertEqual(settings, full)
        XCTAssertTrue(settings.setOwn(3, for: \.verticalSpeed, in: editor), "an app that has a profile")
    }

    func testADirectionInOneAppNeedsTheTap() {
        var settings = MouseScrollSettings()
        settings.profiles[editor] = .init()
        settings.profiles[editor]?.mouseDirection = .system
        XCTAssertFalse(settings.choosesDirectionAnywhere)
        settings.profiles[editor]?.mouseDirection = .standard
        XCTAssertTrue(settings.choosesDirectionAnywhere)
        XCTAssertFalse(settings.choosesDirection)
    }

    // MARK: - Storage

    func testSettingsWithoutProfilesAreStoredAsBefore() throws {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(MouseScrollSettings())) as? [String: Any])
        XCTAssertNil(object["profiles"])
        let defaults = temporaryDefaults()
        defaults.set(Data(#"{"enabled":true,"linesPerNotch":4,"excludedBundleIDs":["com.example.game"]}"#.utf8), forKey: MouseScrollSettings.storageKey)
        let loaded = MouseScrollSettings.load(from: defaults)
        XCTAssertEqual(loaded.linesPerNotch, 4)
        XCTAssertEqual(loaded.excludedBundleIDs, [game])
        XCTAssertEqual(loaded.profiles, [:])
    }

    func testProfilesSurviveSavingAndStrangeValuesAreLeftOut() {
        let defaults = temporaryDefaults()
        var settings = MouseScrollSettings()
        settings.profiles[editor] = .init()
        settings.profiles[editor]?.verticalSpeed = 1.5
        settings.save(to: defaults)
        XCTAssertEqual(MouseScrollSettings.load(from: defaults), settings)

        let json = #"{"enabled":true,"profiles":{"com.example.editor":{"mouseDirection":"sideways","verticalSpeed":99,"linesPerNotch":0,"#
            + #""optionMultiplier":4,"smooth":true},"":{"smooth":true}}}"#
        defaults.set(Data(json.utf8), forKey: MouseScrollSettings.storageKey)
        let loaded = MouseScrollSettings.load(from: defaults)
        XCTAssertEqual(Array(loaded.profiles.keys), [editor])
        let profile = loaded.profiles[editor]
        XCTAssertNil(profile?.mouseDirection)
        XCTAssertEqual(profile?.verticalSpeed, 3)
        XCTAssertEqual(profile?.linesPerNotch, 1)
        XCTAssertEqual(profile?.optionMultiplier, 1)
        XCTAssertEqual(profile?.smooth, true)

        defaults.set(Data(#"{"enabled":true,"linesPerNotch":4,"profiles":"none"}"#.utf8), forKey: MouseScrollSettings.storageKey)
        XCTAssertEqual(MouseScrollSettings.load(from: defaults).linesPerNotch, 4, "unreadable profiles do not take the rest along")
    }

    // MARK: - One list

    private func shared(_ area: MouseProfileSettings.Area) -> MouseProfileSettings {
        var buttons = MouseButtonSettings()
        buttons.set(.init(.copy), for: MouseButtonInput(rawValue: 3)!, application: editor)
        var scrolling = MouseScrollSettings()
        scrolling.excludedBundleIDs = [game]
        return .init(buttons: buttons, scrolling: scrolling, area: area)
    }

    func testBothTabsListTheSameApps() {
        for area in [MouseProfileSettings.Area.buttons, .scrolling] {
            XCTAssertEqual(shared(area).listedApplications, [editor, game])
            XCTAssertNotNil(shared(area).profiles[editor])
            XCTAssertNil(shared(area).profiles[game], "switched off, without a profile")
        }
        XCTAssertTrue(shared(.buttons).appEnabled(in: game), "only its scrolling is left alone")
        XCTAssertFalse(shared(.scrolling).appEnabled(in: game))
    }

    func testAnAppsSwitchChangesOnlyItsTab() {
        var settings = shared(.scrolling)
        XCTAssertTrue(settings.setAppEnabled(true, in: game))
        XCTAssertTrue(settings.setAppEnabled(false, in: editor))
        XCTAssertEqual(settings.scrolling.excludedBundleIDs, [editor])
        XCTAssertEqual(settings.buttons, shared(.buttons).buttons)
    }

    func testAddingCopyingAndRemovingCoverBothParts() {
        var settings = shared(.scrolling)
        settings.scrolling.profiles[editor] = .init()
        settings.scrolling.profiles[editor]?.smooth = true
        XCTAssertEqual(settings.overriddenCount(for: editor), 2)

        XCTAssertTrue(settings.copyProfile(from: editor, to: "copy"))
        XCTAssertEqual(settings.buttons.profiles["copy"], ["3": .init(.copy)])
        XCTAssertEqual(settings.scrolling.profiles["copy"]?.smooth, true)

        settings.profiles[editor] = nil
        XCTAssertNil(settings.buttons.profiles[editor])
        XCTAssertNil(settings.scrolling.profiles[editor])

        XCTAssertTrue(settings.addProfile(for: "new"))
        XCTAssertEqual(settings.overriddenCount(for: "new"), 0)
        XCTAssertEqual(settings.governingApplication(for: "new"), "new")
        XCTAssertTrue(settings.listedApplications.contains("new"))
    }
}
