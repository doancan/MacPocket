import MacPocketCore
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
}
