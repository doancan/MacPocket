import MacPocketCore
import SwiftUI
import XCTest
@testable import MacPocketApp

private final class RenderStubPath: MixerAudioPath, Sendable {
    let gain: AudioRenderGain
    var needsRebuild: Bool { false }
    var progress: (capture: UInt64, output: UInt64)? { (1, 1) }
    init(_ gain: AudioRenderGain) { self.gain = gain }
    func invalidate() {}
}

/// Writes images of Ses Mikseri with changed apps (two of them not in the list) and without a change, light and
/// dark. Opt-in (`MACPOCKET_RENDER_DIR`). The apps and devices are made up; no sound is touched.
@MainActor
final class VolumeMixerRenderTests: XCTestCase {
    func testVolumeMixerRender() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let variants = [PageRenderHarness.Variant(name: "light", width: 900, height: 620, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 900, height: 620, dark: true),
                        PageRenderHarness.Variant(name: "narrow", width: 640, height: 620, dark: false)]
        let changed: [String: VolumeMixerSettings.Entry] = ["com.apple.Music": .init(volume: 0.65), "com.example.quit": .init(muted: true),
                                                            "com.example.quiet": .init(volume: 0.2)]
        for (name, entries) in [("volume-mixer-changed", changed), ("volume-mixer-unchanged", [:])] {
            let service = try await loadedService(entries: entries)
            try PageRenderHarness.render(VolumeMixerView(service: service, showsMonitor: false), name: name, into: directory, variants: variants)
        }
    }

    private func loadedService(entries: [String: VolumeMixerSettings.Entry]) async throws -> VolumeMixerService {
        let speakers = MixerDeviceState(device: AudioOutputDevice(objectID: 10, uid: "render.speakers", name: "Hoparlör", kind: .builtIn),
                                        sampleRate: 48_000, channels: 2, formats: [])
        // Real bundle IDs only for their icons.
        let apps = [AudioApp(bundleID: "com.apple.Music", name: "Müzik", processes: [.init(object: 100, pid: 9_001)], launchTime: 1,
                             playing: true, sourceDevices: [10]),
                    AudioApp(bundleID: "com.apple.podcasts", name: "Podcast’ler", processes: [.init(object: 101, pid: 9_002)], launchTime: 2,
                             playing: false, sourceDevices: [])]
        let inventory = MixerInventory(apps: apps, devices: [speakers], defaultUID: speakers.device.uid)
        let defaults = temporaryDefaults()
        var settings = VolumeMixerSettings()
        settings.entries = entries
        settings.save(to: defaults)
        let service = VolumeMixerService(defaults: defaults, observesHardware: false, readInventory: { _ in inventory },
                                         buildPath: { _, gain, _ in RenderStubPath(gain) })
        addTeardownBlock { @MainActor in service.stopForModule() }
        service.start()
        // A render has no window on screen, so the page itself asks for nothing.
        service.setViewVisible(true)
        for _ in 0..<200 where service.apps.isEmpty || service.refreshing { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(service.apps.count, 2)
        return service
    }
}
