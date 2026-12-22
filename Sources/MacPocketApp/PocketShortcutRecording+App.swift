import AppKit
import MacPocketCore
import MacPocketUI

extension PocketShortcutRecording {
    /// The app's recording support, set on every window's root by `pocketAppearanceRoot`.
    static let shared: PocketShortcutRecording = {
        let recording = PocketShortcutRecording(registry: .shared, suspendHotKeys: PocketGlobalHotKey.suspendAll,
                                                resumeHotKeys: PocketGlobalHotKey.resumeAll,
                                                systemShortcuts: { SystemShortcuts.enabled(in: SystemShortcuts.readStored()) })
        // Each recorder stops itself too; this is the backstop that never leaves every shortcut off.
        _ = NotificationCenter.default.addObserver(forName: NSApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { recording.endAll() }
        }
        return recording
    }()

    static let support = KeyComboRecordingSupport(clash: { shared.clash(for: $0) }, toolUsing: { shared.toolUsing($0) },
                                           began: { shared.began($0) }, ended: { shared.ended($0) })
}
