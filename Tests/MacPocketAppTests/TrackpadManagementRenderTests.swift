import SwiftUI
import XCTest
@testable import MacPocketApp
import MacPocketCore
import MacPocketTestSupport

/// Fixed answers, so every kind of command preview is drawn without reading any app's menus.
@MainActor private final class FixedCommandPreviewer: TrackpadCommandPreviewing {
    func previews(for bundleID: String, commands: Set<AppCommand>) async -> [AppCommand: TrackpadCommandPreviewState] {
        guard bundleID == "com.apple.Safari" else { return Dictionary(uniqueKeysWithValues: commands.map { ($0, .notRunning) }) }
        let fixed: [AppCommand: TrackpadCommandPreviewState] = [
            .nextTab: .resolved(.menuItem(["Pencere", "Sonraki Sekmeyi Göster"])),
            .previousTab: .resolved(.keys(.init(keyCode: 48, modifiers: [.control, .shift]))),
            .leftSidebar: .resolved(.menuItem(["Görünüm", "Kenar Çubuğunu Göster"])),
            .rightSidebar: .resolved(.notFound),
        ]
        return fixed.filter { commands.contains($0.key) }
    }
}

/// Writes images of the Trackpad page's management parts: the general card, a pause, the profile overview and
/// command previews. Opt-in (`MACPOCKET_RENDER_DIR`); the service is never started, so nothing is tapped or read.
@MainActor
final class TrackpadManagementRenderTests: XCTestCase {
    func testManagementStatesRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let defaults = temporaryDefaults()
        let spacesSwipe: [[String: Any]] = [[TrackpadSystemGestures.fourFingerHorizontalSwipeKey: 2], [:]]
        let service = TrackpadGestureService(defaults: defaults, usesHardware: false, systemPreferences: { spacesSwipe },
                                             commandPreviewer: FixedCommandPreviewer())
        let variants = [PageRenderHarness.Variant(name: "narrow", width: 720, height: 2_600, dark: false),
                        PageRenderHarness.Variant(name: "narrow-dark", width: 720, height: 2_600, dark: true),
                        PageRenderHarness.Variant(name: "light", width: 1_000, height: 2_600, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 1_000, height: 2_600, dark: true),
                        PageRenderHarness.Variant(name: "wide", width: 1_400, height: 2_600, dark: false)]
        func render(_ name: String, application: String? = nil) throws {
            service.refreshEnvironment()
            try PageRenderHarness.render(TrackpadView(service: service, initialApplication: application), name: name, into: directory, variants: variants)
        }
        var settings = TrackpadGestureSettings()
        settings.applyRecommended(systemSpacesSwipe: false)
        settings.pinchDistance = .short
        settings.swipeDistance = .long
        settings.hapticFeedback = true
        settings.set(.init(.newTab), for: .pinchOpen, application: "com.apple.Safari")
        settings.set(.init(.native), for: .rotateClockwise, application: "com.apple.Safari")
        settings.set(.init(.previousTab), for: .rotateCounterClockwise, application: "com.apple.Safari")
        settings.set(.init(.missionControl), for: .threeFingerTap, application: "com.apple.Terminal")
        settings.profiles["com.apple.Notes"] = [:]
        service.settings = settings
        try render("trackpad-manage-global")
        try render("trackpad-manage-profile", application: "com.apple.Safari")
        try render("trackpad-manage-profile-closed", application: "com.apple.Terminal")
        service.pause(for: .fifteenMinutes)
        try render("trackpad-manage-paused")
        service.pause(for: .untilResumed)
        try render("trackpad-manage-paused-indefinitely")
        service.resume()
        service.settings = TrackpadGestureSettings()
        try render("trackpad-manage-defaults")
    }
}
