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
            try PageRenderHarness.render(MouseButtonsView(application: .constant(application)),
                                         name: "mouse-buttons-profiles-\(name)", into: directory, variants: variants)
        }
    }

    /// Fare › Kaydırma with the same app list as Tuşlar: Safari has a button and three scroll settings of its own,
    /// Notes only a button, and scrolling in Terminal is left alone.
    func testMouseScrollProfilesRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let buttons = MouseButtonService.shared, scroll = MouseScrollService.shared
        let saved = (buttons.settings, scroll.settings)
        addTeardownBlock { @MainActor in
            buttons.settings = saved.0
            scroll.settings = saved.1
            LastUsedApplication.shared.showForRendering(nil)
        }
        let back = try XCTUnwrap(MouseButtonInput(rawValue: 3))
        var buttonSettings = MouseButtonSettings()
        buttonSettings.enabled = true
        buttonSettings.set(.init(.nextTab), for: back, application: "com.apple.Safari")
        buttonSettings.set(.init(.copy), for: back, application: "com.apple.Notes")
        buttons.settings = buttonSettings
        var scrolling = MouseScrollSettings()
        scrolling.enabled = true
        scrolling.verticalSpeed = 1.5
        scrolling.excludedBundleIDs = ["com.apple.Terminal"]
        scrolling.profiles["com.apple.Safari"] = .init()
        scrolling.profiles["com.apple.Safari"]?.mouseDirection = .standard
        scrolling.profiles["com.apple.Safari"]?.verticalSpeed = 2.5
        scrolling.profiles["com.apple.Safari"]?.smooth = true
        scroll.settings = scrolling
        LastUsedApplication.shared.showForRendering("com.apple.Safari")
        let variants = [PageRenderHarness.Variant(name: "light", width: 900, height: 1_350, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 900, height: 1_350, dark: true),
                        PageRenderHarness.Variant(name: "narrow", width: 640, height: 1_450, dark: false)]
        for (name, application) in [("all", nil), ("safari", "com.apple.Safari"), ("terminal", "com.apple.Terminal")] as [(String, String?)] {
            try PageRenderHarness.render(MouseScrollView(application: .constant(application)),
                                         name: "mouse-scroll-profiles-\(name)", into: directory, variants: variants)
        }
        try PageRenderHarness.render(MouseButtonsView(application: .constant("com.apple.Safari")),
                                     name: "mouse-scroll-profiles-buttons-tab", into: directory, variants: variants)
        // An app that is not installed shows its identifier: a name longer than the cards are wide.
        let long = "com.example.professional.photography.editing.suite.with.extended.color.management.and.printing.edition"
        scroll.settings.profiles[long] = .init()
        scroll.settings.profiles[long]?.smooth = true
        let narrow = [PageRenderHarness.Variant(name: "light", width: 640, height: 1_450, dark: false),
                      PageRenderHarness.Variant(name: "dark", width: 640, height: 1_450, dark: true)]
        try PageRenderHarness.render(MouseScrollView(application: .constant(long)), name: "mouse-scroll-long-name", into: directory, variants: narrow)
        try PageRenderHarness.render(MouseButtonsView(application: .constant(long)), name: "mouse-buttons-long-name", into: directory, variants: narrow)
    }

    /// Fare › Tuşlar with a Logitech mouse and keyboard: the mouse's extra buttons join the assignments, the card lists
    /// both, and Options+ runs beside MacPocket. Then the missing permission, and the device information.
    func testLogitechDevicesRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let buttons = MouseButtonService.shared
        let saved = buttons.settings
        addTeardownBlock { @MainActor in
            buttons.settings = saved
            buttons.logitech.showForRendering(.init())
        }
        let mouse = LogitechDeviceState(id: "mouse", profile: .init(
            name: "MX Master 4", productID: 0xB042, transport: .bluetooth, deviceIndex: 0xFF, kind: .mouse, protocolVersion: "4.5",
            features: [.init(id: 0x0001, index: 1, version: 2), .init(id: 0x1B04, index: 9, version: 6), .init(id: 0x2150, index: 10, version: 0)],
            controls: [.init(cid: 0x53, taskID: 0x3C, flags: 0x31), .init(cid: 0xC3, taskID: 0xA9, flags: 0x31, extendedFlags: 1),
                       .init(cid: 0xC4, taskID: 0x9D, flags: 0x31), .init(cid: 0x1A0, taskID: 0x10B, flags: 0x20, extendedFlags: 1)],
            thumbWheel: .init(nativeResolution: 20, divertedResolution: 120, positiveIsLeft: true, reportsTap: true)), heldByOthers: .init())
        let keyboard = LogitechDeviceState(id: "keyboard", profile: .init(
            name: "MX Keys", productID: 0xB35B, transport: .bluetooth, deviceIndex: 0xFF, kind: .keyboard, protocolVersion: "4.5",
            features: [], controls: []), heldByOthers: .init())
        var settings = MouseButtonSettings()
        settings.enabled = true
        settings.set(.init(.missionControl), for: try XCTUnwrap(MouseButtonInput(logitechControl: 0xC3)), application: nil)
        buttons.settings = settings
        let variants = [PageRenderHarness.Variant(name: "light", width: 900, height: 1_500, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 900, height: 1_500, dark: true),
                        PageRenderHarness.Variant(name: "narrow", width: 640, height: 1_600, dark: false)]
        buttons.logitech.showForRendering(.init(
            devices: [keyboard, mouse], unread: [.init(hid: .init(id: 9, productID: 0xC548, productName: "USB Receiver", transport: .usb),
                                                       reason: "a receiver without a paired device that answers")]), vendorSoftwareName: "Logi Options+")
        try PageRenderHarness.render(MouseButtonsView(), name: "mouse-buttons-logitech", into: directory, variants: variants)
        buttons.logitech.showForRendering(.init(needsAccess: true))
        try PageRenderHarness.render(MouseButtonsView(), name: "mouse-buttons-logitech-access", into: directory, variants: variants)
        try PageRenderHarness.render(LogitechDeviceInformation(deviceText: mouse.profile.diagnosticText), name: "mouse-logitech-information", into: directory,
                                     variants: [.init(name: "light", width: 560, height: 520, dark: false),
                                                .init(name: "dark", width: 560, height: 520, dark: true)])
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
