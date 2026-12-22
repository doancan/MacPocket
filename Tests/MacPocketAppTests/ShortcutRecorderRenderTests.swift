import SwiftUI
import XCTest
import MacPocketCore
import MacPocketScreenshot
import MacPocketUI
@testable import MacPocketApp
import MacPocketTestSupport

/// Images of the screenshot shortcut popover in the recorder's states (listening with ⇧⌘ held, keys another tool
/// uses, keys macOS uses, a press that never arrived) and with the way back to the default keys, plus a recorder in a
/// settings form, light and dark. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor final class ShortcutRecorderRenderTests: XCTestCase {
    @MainActor private final class IdleHotKey: ScreenshotHotKeyRegistering {
        func register(_ combo: KeyCombo) -> Bool { true }
        func unregister() {}
    }

    func testRecorderStatesRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let host = ScreenshotHost(notify: { _, _ in }, makeHotKey: { _, _ in IdleHotKey() },
                                  historyURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let service = ScreenshotService(host: host, defaults: temporaryDefaults())
        service.settings.shortcuts[.area] = KeyCombo(keyCode: 0, modifiers: [.control, .option])
        service.settings.shortcuts[.fullscreen] = KeyCombo(keyCode: 18, modifiers: [.control, .option])
        let clipboardTitle = PocketShortcutOwner.clipboard.title
        // ⇧⌘3 is free; ⇧⌘4 went to the clipboard in the meantime.
        let takenDefault = ScreenshotSettings.defaultShortcuts[.area]
        let support = KeyComboRecordingSupport(clash: { $0 == takenDefault ? .pocket(clipboardTitle) : nil },
                                               toolUsing: { $0 == takenDefault ? clipboardTitle : nil }, began: { _ in }, ended: { _ in })
        let content = HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 16) {
                ScreenshotShortcutEditor(mode: .area, service: service, recorderStatus: .init(isRecording: true, held: [.shift, .command]))
                ScreenshotShortcutEditor(mode: .fullscreen, service: service, recorderStatus: .init(notice: .usedBySystem))
            }
            VStack(alignment: .leading, spacing: 16) {
                ScreenshotShortcutEditor(mode: .window, service: service,
                                         recorderStatus: .init(isRecording: true, notice: .taken(by: clipboardTitle)))
                ScreenshotShortcutEditor(mode: .allInOne, service: service, recorderStatus: .init(isRecording: true, notice: .noKeyArrived))
            }
            Form {
                LabeledContent("Paneli aç") {
                    KeyComboRecorder(combo: .constant(KeyCombo(keyCode: 9, modifiers: [.command, .shift])),
                                     initialStatus: .init(isRecording: true, notice: .taken(by: PocketShortcutOwner.pasteStack.title)))
                }
                LabeledContent("Başlat / sıradakini yapıştır") {
                    KeyComboRecorder(combo: .constant(nil), allowsClearing: true)
                }
            }
            .formStyle(.grouped)
            .frame(width: 460)
        }
        .padding(16)
        .environment(\.keyComboRecording, support)
        try PageRenderHarness.render(content, name: "shortcut-recorder-states", into: directory,
                                     variants: [.init(name: "light", width: 1_080, height: 520, dark: false, scale: 1),
                                                .init(name: "dark", width: 1_080, height: 520, dark: true, scale: 1)])
    }
}
