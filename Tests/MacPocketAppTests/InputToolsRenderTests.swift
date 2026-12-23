import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
import MacPocketTestSupport

/// Writes images of the Fare tabs and the Trackpad page, with their switches off and on. Opt-in
/// (`MACPOCKET_RENDER_DIR`). Nothing is started: no event tap, no contact stream, no pointer write.
@MainActor
final class InputToolsRenderTests: XCTestCase {
    func testMouseTabsAndTrackpadPageRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let buttons = MouseButtonService.shared, scroll = MouseScrollService.shared
        let pointer = MousePointerService.shared, trackpad = TrackpadGestureService.shared
        let filter = MouseClickFilterService.shared
        let saved = (buttons.settings, scroll.settings, pointer.settings, trackpad.settings)
        let savedFilter = filter.settings
        addTeardownBlock { @MainActor in
            filter.settings = savedFilter
            buttons.settings = saved.0
            scroll.settings = saved.1
            pointer.settings = saved.2
            trackpad.settings = saved.3
        }
        let variants = [PageRenderHarness.Variant(name: "light", width: 900, height: 1_100, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 900, height: 1_100, dark: true)]
        for enabled in [false, true] {
            buttons.settings.enabled = enabled
            filter.settings.enabled = enabled
            scroll.settings.enabled = enabled
            scroll.settings.trackpadDirection = enabled ? .natural : nil
            scroll.settings.mouseDirection = enabled ? .standard : nil
            pointer.settings.enabled = enabled
            trackpad.settings.enabled = enabled
            let state = enabled ? "on" : "off"
            for tab in MouseTab.allCases {
                try PageRenderHarness.render(MouseView(tab: .constant(tab)), name: "mouse-\(tab.rawValue)-\(state)", into: directory, variants: variants)
            }
            try PageRenderHarness.render(TrackpadView(), name: "trackpad-\(state)", into: directory, variants: variants)
        }
        try renderWithModulesOff(into: directory, variants: variants)
    }

    /// Fare › Tuşlar with app profiles: Safari changes one button and inherits the rest, Notes has an empty
    /// profile, Terminal is switched off, and Safari was used last, so its row carries "Şu an".
    func testMouseButtonProfilesRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let buttons = MouseButtonService.shared
        let saved = buttons.settings
        addTeardownBlock { @MainActor in
            buttons.settings = saved
            LastUsedApplication.shared.showForRendering(nil)
        }
        var settings = MouseButtonSettings()
        settings.enabled = true
        let back = try XCTUnwrap(MouseButtonInput(rawValue: 3)), forward = try XCTUnwrap(MouseButtonInput(rawValue: 4))
        settings.set(.init(.back), for: back, application: nil)
        settings.set(.init(.missionControl), for: forward, application: nil)
        settings.set(.init(.nextTab), for: forward, application: "com.apple.Safari")
        settings.addProfile(for: "com.apple.Notes")
        settings.setAppEnabled(false, in: "com.apple.Terminal")
        buttons.settings = settings
        LastUsedApplication.shared.showForRendering("com.apple.Safari")
        let variants = [PageRenderHarness.Variant(name: "light", width: 900, height: 1_400, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 900, height: 1_400, dark: true),
                        PageRenderHarness.Variant(name: "narrow", width: 640, height: 1_600, dark: false)]
        for (name, application) in [("all", nil), ("safari", "com.apple.Safari"), ("terminal", "com.apple.Terminal")] as [(String, String?)] {
            try PageRenderHarness.render(MouseButtonsView(service: buttons, initialApplication: application),
                                         name: "mouse-buttons-profiles-\(name)", into: directory, variants: variants)
        }
    }

    /// The whole Trackpad page (tall enough that nothing scrolls away) with every gesture on, reversed, in a profile
    /// and with half taps, so every row, option and conflict note is seen. The service is not started and reads
    /// made-up system settings in which every conflicting gesture is on, and the Window Switcher on four fingers.
    func testTrackpadPageStatesRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let defaults = temporaryDefaults()
        defaults.set(4, forKey: SwitcherGestureOptions.fingersKey)
        let everythingOn: [[String: Any]] = [[TrackpadSystemGestures.threeFingerTapKey: 1, TrackpadSystemGestures.pinchKey: 1,
                                              TrackpadSystemGestures.rotateKey: 1, TrackpadSystemGestures.threeFingerDragKey: 1,
                                              TrackpadSystemGestures.fourFingerHorizontalSwipeKey: 2], [:]]
        let service = TrackpadGestureService(defaults: defaults, usesHardware: false, systemPreferences: { everythingOn })
        let variants = [PageRenderHarness.Variant(name: "narrow", width: 720, height: 2_800, dark: false),
                        PageRenderHarness.Variant(name: "light", width: 1_000, height: 2_800, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 1_000, height: 2_800, dark: true),
                        PageRenderHarness.Variant(name: "wide", width: 1_400, height: 2_800, dark: false)]
        func render(_ name: String, application: String? = nil) throws {
            service.refreshEnvironment()
            try PageRenderHarness.render(TrackpadView(service: service, initialApplication: application), name: name, into: directory, variants: variants)
        }
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        service.settings = settings
        try render("trackpad-default-on")
        let typical: [TrackpadGesture: MouseButtonAction] = [.threeFingerTap: .middleClick, .threeFingerClick: .middleClick, .fourFingerTap: .missionControl, .rotateClockwise: .nextTab, .rotateCounterClockwise: .previousTab,
                       .pinchClose: .closeTab, .pinchOpen: .reopenTab, .swipeRight: .leftSidebar, .swipeLeft: .rightSidebar,
                       .fourFingerTapLeftHalf: .leftSidebar, .fourFingerTapRightHalf: .rightSidebar]
        for (gesture, action) in typical { settings.set(.init(action), for: gesture, application: nil) }
        settings.set(.init(.shortcut), for: .fourFingerTap, application: nil)
        let profile = "com.apple.Safari"
        settings.set(.init(.newTab), for: .pinchOpen, application: profile)
        settings.set(.init(.native), for: .rotateClockwise, application: profile)
        service.settings = settings
        try render("trackpad-all-on")
        try render("trackpad-profile", application: profile)
        settings.invertSwipe = true
        service.settings = settings
        try render("trackpad-inverted")
        settings.blockSystemZoom = true
        settings.blockSystemSpacesSwipe = true
        service.settings = settings
        try render("trackpad-system-blocked")
        settings.sideGesture = .halfTaps
        settings.pinchFingers = 3
        settings.excludedBundleIDs = ["com.apple.Terminal"]
        service.settings = settings
        try render("trackpad-half-taps")
    }

    /// The runtime is not started here, so availability is only read back from the preference.
    private func renderWithModulesOff(into directory: URL, variants: [PageRenderHarness.Variant]) throws {
        let runtime = PocketModuleRuntime.shared
        for module in [PocketModule.mouseScroll, .trackpad] {
            let saved = UserDefaults.standard.object(forKey: module.availabilityKey)
            addTeardownBlock { @MainActor in
                if let saved { UserDefaults.standard.set(saved, forKey: module.availabilityKey) } else { UserDefaults.standard.removeObject(forKey: module.availabilityKey) }
                runtime.setAvailable(module, module.isAvailable())
            }
            UserDefaults.standard.set(false, forKey: module.availabilityKey)
            runtime.setAvailable(module, false)
        }
        try PageRenderHarness.render(MouseView(tab: .constant(.pointer)), name: "mouse-pointer-module-off", into: directory, variants: variants)
        try PageRenderHarness.render(TrackpadView(), name: "trackpad-module-off", into: directory, variants: variants)
    }
}
