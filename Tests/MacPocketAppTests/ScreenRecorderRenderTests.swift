import MacPocketCore
import SwiftUI
import XCTest
@testable import MacPocketApp

@MainActor
final class ScreenRecorderRenderTests: XCTestCase {
    func testTheRecorderPageRendersWithTheMicrophoneChoice() throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let service = ScreenRecorderService.shared
        let previous = service.settings
        addTeardownBlock { @MainActor in service.settings = previous }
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
        let previous = service.settings
        addTeardownBlock { @MainActor in service.settings = previous }
        for scope in ScreenRecordingSettings.Scope.allCases {
            service.settings.scope = scope
            try PageRenderHarness.render(ScreenRecorderView(), name: "recorder-scope-\(scope.rawValue)", into: directory,
                                         variants: [.init(name: "light", width: 1_000, height: 900, dark: false),
                                                    .init(name: "dark", width: 1_000, height: 900, dark: true)])
        }
    }
}
