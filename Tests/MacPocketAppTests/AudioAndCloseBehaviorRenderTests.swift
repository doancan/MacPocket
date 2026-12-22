import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of Ses Çıkışı (preferred devices, microphone card, the Apple Music option) and Kapatma Koruması (Kapatma davranışı with
/// two apps), light and dark. Opt-in (`MACPOCKET_RENDER_DIR`). The microphone shows this Mac's default input.
@MainActor
final class AudioAndCloseBehaviorRenderTests: XCTestCase {
    func testAudioOutputAndCloseBehaviorRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let lastWindow = LastWindowQuitService.shared
        let microphone = MicrophoneMuteService.shared
        let music = MusicLaunchGuardService.shared
        let output = AudioOutputService.shared
        let saved = (lastWindow.settings, microphone.settings, music.enabled)
        let savedOutput = output.settings
        addTeardownBlock { @MainActor in
            output.settings = savedOutput
            lastWindow.settings = saved.0
            microphone.settings = saved.1
            music.enabled = saved.2
        }
        var settings = LastWindowQuitSettings()
        settings.enabled = true
        settings.apps = ["com.apple.TextEdit", "com.apple.Preview"]
        lastWindow.settings = settings
        var mic = MicrophoneMuteSettings()
        mic.shortcut = KeyCombo(keyCode: 46, modifiers: [.control, .option]) // ⌃⌥M
        mic.showsMenuBarIndicator = true
        microphone.settings = mic
        music.enabled = true
        // Devices that are not connected here, so the lists look the same on every Mac.
        var preferred = savedOutput
        preferred.followsPreferredDevices = true
        preferred.preferredOutputs = [PreferredAudioDevice(uid: "render-studio", name: "Stüdyo Monitörleri"),
                                      PreferredAudioDevice(uid: "render-airpods", name: "AirPods Pro")]
        preferred.preferredInputs = [PreferredAudioDevice(uid: "render-usb-mic", name: "USB Mikrofon")]
        preferred.excludedInputs = [PreferredAudioDevice(uid: "render-airpods-mic", name: "AirPods Pro")]
        output.settings = preferred
        let variants = [PageRenderHarness.Variant(name: "light", width: 900, height: 1_900, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 900, height: 1_900, dark: true)]
        try PageRenderHarness.render(AudioOutputView(), name: "audio-output", into: directory, variants: variants)
        try PageRenderHarness.render(QuitGuardView(), name: "close-protection", into: directory,
                                     variants: variants.map { .init(name: $0.name, width: $0.width, height: 1_500, dark: $0.dark) })
    }
}
