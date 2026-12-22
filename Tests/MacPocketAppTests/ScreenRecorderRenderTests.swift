import MacPocketCore
import SwiftUI
import XCTest
@testable import MacPocketApp

@MainActor
final class ScreenRecorderRenderTests: XCTestCase {
    /// The shared service saves to the standard defaults; put back what was stored there, byte for byte.
    private func keepStoredSettings(of service: ScreenRecorderService) {
        let previous = service.settings
        let stored = UserDefaults.standard.data(forKey: ScreenRecordingSettings.storageKey)
        addTeardownBlock { @MainActor in
            service.settings = previous
            UserDefaults.standard.set(stored, forKey: ScreenRecordingSettings.storageKey)
        }
    }

    func testTheRecorderPageRendersWithTheMicrophoneChoice() throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let service = ScreenRecorderService.shared
        keepStoredSettings(of: service)
        for microphone in [false, true] {
            service.settings.microphone = microphone
            service.settings.microphoneID = microphone ? "unplugged-microphone" : nil
            try PageRenderHarness.render(ScreenRecorderView(), name: "recorder-microphone-\(microphone ? "on" : "off")", into: directory,
                                         variants: [.init(name: "light", width: 1_000, height: 900, dark: false),
                                                    .init(name: "dark", width: 1_000, height: 900, dark: true)])
        }
    }

    func testTheRecorderPageRendersEachScope() throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let service = ScreenRecorderService.shared
        keepStoredSettings(of: service)
        for scope in ScreenRecordingSettings.Scope.allCases {
            service.settings.scope = scope
            try PageRenderHarness.render(ScreenRecorderView(), name: "recorder-scope-\(scope.rawValue)", into: directory,
                                         variants: [.init(name: "light", width: 1_000, height: 900, dark: false),
                                                    .init(name: "dark", width: 1_000, height: 900, dark: true)])
        }
    }
}
