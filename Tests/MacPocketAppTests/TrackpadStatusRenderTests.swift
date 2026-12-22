import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp
import MacPocketCore
import MacPocketTestSupport

/// Writes images of the Trackpad page's app list and of the gestures' status where it shows outside the page: the
/// Tools hub tile's line and the menu bar panel's row, every state, light and dark. Opt-in (`MACPOCKET_RENDER_DIR`);
/// nothing is started, tapped or read.
@MainActor
final class TrackpadStatusRenderTests: XCTestCase {
    func testAppListRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let defaults = temporaryDefaults()
        let service = TrackpadGestureService(defaults: defaults, usesHardware: false, systemPreferences: { [] })
        let variants = [PageRenderHarness.Variant(name: "narrow", width: 720, height: 2_000, dark: false),
                        PageRenderHarness.Variant(name: "light", width: 1_000, height: 2_000, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 1_000, height: 2_000, dark: true)]
        var settings = TrackpadGestureSettings()
        settings.applyRecommended(systemSpacesSwipe: false)
        settings.set(.init(.newTab), for: .pinchOpen, application: "com.apple.Safari")
        settings.set(.init(.missionControl), for: .threeFingerTap, application: "com.apple.Terminal")
        settings.profiles["com.apple.Notes"] = [:]
        settings.setGesturesEnabled(false, in: "com.apple.Terminal")
        settings.setGesturesEnabled(false, in: "com.apple.Maps")
        service.settings = settings
        try PageRenderHarness.render(TrackpadView(service: service), name: "trackpad-apps-global", into: directory, variants: variants)
        try PageRenderHarness.render(TrackpadView(service: service, initialApplication: "com.apple.Terminal"),
                                     name: "trackpad-apps-switched-off", into: directory, variants: variants)
        var few = TrackpadGestureSettings()
        few.enabled = true
        few.profiles["com.apple.Safari"] = [:]
        service.settings = few
        try PageRenderHarness.render(TrackpadView(service: service), name: "trackpad-apps-few", into: directory, variants: variants)
        service.settings = TrackpadGestureSettings()
        try PageRenderHarness.render(TrackpadView(service: service), name: "trackpad-apps-empty", into: directory, variants: variants)
    }

    func testStatusSurfacesRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let end = Date.now.addingTimeInterval(12 * 60)
        let states: [TrackpadGestureStatus] = [.active, .paused(end: end), .paused(end: nil), .waitingForAccessibility, .noTrackpad]
        let surfaces = VStack(alignment: .leading, spacing: PocketSpacing.l) {
            Text(verbatim: "Tools hub tile").font(.headline)
            HStack(alignment: .top, spacing: PocketSpacing.s) {
                ForEach(Array(states.enumerated()), id: \.offset) { _, status in
                    VStack(alignment: .leading, spacing: PocketSpacing.s) {
                        PocketIconTile(symbol: "rectangle.and.hand.point.up.left", tint: HubCategory.input.tint, size: PocketIconSize.item)
                        Text("Trackpad").font(.headline).lineLimit(2, reservesSpace: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .bottomLeading) { TrackpadStatusLabel(status: status) }
                        Text(verbatim: "Dokunma, döndürme, kıstırma ve kaydırmaya eylem ata: sekmeler, kenar çubukları, orta tıklama ya da kendi kısayolun.")
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(3, reservesSpace: true)
                    }
                    .padding(PocketSpacing.m)
                    .frame(width: 220, alignment: .topLeading)
                    .background(PocketTheme.raised, in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
                }
            }
            Text(verbatim: "Menu bar panel").font(.headline)
            VStack(spacing: PocketSpacing.s) {
                ForEach(Array(states.filter(\.needsAttention).enumerated()), id: \.offset) { _, status in
                    TrackpadPanelStatusContent(status: status, openPage: {})
                }
            }
            .padding(PocketSpacing.s)
            .frame(width: PocketMenuBarView.width)
            .background(Color(nsColor: .controlBackgroundColor))
        }
        .padding(PocketSpacing.l)
        try PageRenderHarness.render(surfaces, name: "trackpad-status", into: directory,
                                     variants: [.init(name: "light", width: 1_260, height: 560, dark: false),
                                                .init(name: "dark", width: 1_260, height: 560, dark: true)])
    }
}
