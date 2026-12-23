import MacPocketCore
import MacPocketUI
import SwiftUI
import XCTest
import MacPocketTestSupport
@testable import MacPocketApp

@MainActor
final class ScreenRecorderRenderTests: XCTestCase {
    func testTheRecorderPageRendersWithTheMicrophoneChoice() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let service = ScreenRecorderService(defaults: temporaryDefaults())
        for microphone in [false, true] {
            service.settings.microphone = microphone
            service.settings.microphoneID = microphone ? "unplugged-microphone" : nil
            try PageRenderHarness.render(ScreenRecorderView(service: service), name: "recorder-microphone-\(microphone ? "on" : "off")", into: directory,
                                         variants: [.init(name: "light", width: 1_000, height: 900, dark: false),
                                                    .init(name: "dark", width: 1_000, height: 900, dark: true)])
        }
    }

    func testTheRecorderPageRendersEachScope() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let service = ScreenRecorderService(defaults: temporaryDefaults())
        for scope in ScreenRecordingSettings.Scope.allCases {
            service.settings.scope = scope
            try PageRenderHarness.render(ScreenRecorderView(service: service), name: "recorder-scope-\(scope.rawValue)", into: directory,
                                         variants: [.init(name: "light", width: 1_000, height: 900, dark: false),
                                                    .init(name: "dark", width: 1_000, height: 900, dark: true)])
        }
    }

    func testTheRecorderPageRendersTheGIFChoice() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let service = ScreenRecorderService(defaults: temporaryDefaults())
        service.settings.output = .gif
        service.settings.microphone = true
        try PageRenderHarness.render(ScreenRecorderView(service: service), name: "recorder-output-gif", into: directory,
                                     variants: [.init(name: "light", width: 1_000, height: 900, dark: false),
                                                .init(name: "dark", width: 1_000, height: 900, dark: true)])
    }

    func testTheRecorderPageRendersTheLastRecording() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("recorder-render-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let video = folder.appendingPathComponent("temporary.mov")
        try await TestMovie.write(to: video, width: 64, height: 64, seconds: 1, framesPerSecond: 30)
        var edges = ScreenRecorderEdges.system
        edges.notifier = RecordingNotifier(show: { _ in }, dismiss: {})
        let service = ScreenRecorderService(defaults: temporaryDefaults(), fallbackFolder: folder, edges: edges)
        await service.makeGIF(from: video, to: folder.appendingPathComponent("Ekran Kaydı 2026-12-23 18.05.44.gif"), note: nil)
        try PageRenderHarness.render(ScreenRecorderView(service: service), name: "recorder-last-file", into: directory,
                                     variants: [.init(name: "light", width: 1_000, height: 900, dark: false),
                                                .init(name: "dark", width: 1_000, height: 900, dark: true)])
        // Its folder is gone, so the video is kept: the card then offers a GIF of it.
        try await TestMovie.write(to: video, width: 64, height: 64, seconds: 1, framesPerSecond: 30)
        await service.makeGIF(from: video, to: folder.appendingPathComponent("ejected/Ekran Kaydı 2026-12-23 18.05.44.gif"), note: nil)
        try PageRenderHarness.render(ScreenRecorderView(service: service), name: "recorder-last-video", into: directory,
                                     variants: [.init(name: "light", width: 1_000, height: 900, dark: false),
                                                .init(name: "dark", width: 1_000, height: 900, dark: true)])
    }

    func testTheHUDRenders() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        var paused = RecordingClock(startedAt: Date(timeIntervalSinceNow: -754))
        paused.pause(at: Date())
        for (name, clock) in [("recording", RecordingClock(startedAt: Date(timeIntervalSinceNow: -754))), ("paused", paused)] {
            try await PageRenderHarness.capture(RecordingHUDContent(clock: clock, togglePause: {}, stop: {}), name: "recorder-hud-\(name)", into: directory,
                                                variants: [.init(name: "light", width: 260, height: 60, dark: false, scale: 2),
                                                           .init(name: "dark", width: 260, height: 60, dark: true, scale: 2)])
        }
    }

    func testTheRecordingNoticesRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        let action = PocketToast.Action(title: String(localized: "Finder’da Göster")) {}
        let texts = ["saved": String(localized: "Kayıt kaydedildi: \("Ekran Kaydı 2026-12-23 18.05.44.mov")"),
                     "note": String(localized: "Kaydedilen pencere kapandığı için kayıt durdu. O ana kadar kaydedilen kısım dosyada.")]
        for (name, text) in texts {
            let capsule = PocketToast.Capsule(text: text, symbol: "record.circle", action: action)
            let size = PocketToast.capsuleSize(capsule)
            try PageRenderHarness.render(capsule.frame(maxWidth: .infinity, maxHeight: .infinity), name: "recorder-notice-\(name)", into: directory,
                                         variants: [.init(name: "light", width: size.width, height: size.height, dark: false),
                                                    .init(name: "dark", width: size.width, height: size.height, dark: true)])
        }
    }
}
