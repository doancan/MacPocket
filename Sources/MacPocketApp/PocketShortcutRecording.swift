import Combine
import Foundation
import MacPocketCore
import MacPocketUI

/// Backs every `KeyComboRecorder`: while any of them records, MacPocket's global shortcuts give their keys back,
/// since a registered shortcut takes the press before the recorder sees it (and runs its own tool instead). It also
/// names who else uses a pressed combination: another MacPocket tool, or macOS.
@MainActor
final class PocketShortcutRecording {
    private let registry: PocketShortcutRegistry
    private let suspendHotKeys: @MainActor () -> Void
    private let resumeHotKeys: @MainActor () -> Void
    private let systemShortcuts: @MainActor () -> [SystemShortcuts.Shortcut]
    private let switcherSubject = CurrentValueSubject<Bool, Never>(false)
    /// The recorders listening now. One starting stops the other only after it has begun, so the set never empties
    /// between them and the shortcuts are not taken back for a moment.
    private var recorders: Set<UUID> = []

    /// `suspendHotKeys` and `resumeHotKeys` act on the shortcuts of `PocketGlobalHotKey`; the Window Switcher
    /// follows `switcherSuspended`, as it is created only while its module runs.
    init(registry: PocketShortcutRegistry, suspendHotKeys: @escaping @MainActor () -> Void, resumeHotKeys: @escaping @MainActor () -> Void,
         systemShortcuts: @escaping @MainActor () -> [SystemShortcuts.Shortcut]) {
        self.registry = registry
        self.suspendHotKeys = suspendHotKeys
        self.resumeHotKeys = resumeHotKeys
        self.systemShortcuts = systemShortcuts
    }

    var isSuspended: Bool { !recorders.isEmpty }

    /// True while the Window Switcher's shortcuts must stay off; the current value comes first.
    var switcherSuspended: AnyPublisher<Bool, Never> { switcherSubject.removeDuplicates().eraseToAnyPublisher() }

    func began(_ recorder: UUID) {
        let first = recorders.isEmpty
        recorders.insert(recorder)
        guard first else { return }
        // The list is held first, so the shortcuts that step aside stay listed and can still be named.
        registry.hold()
        suspendHotKeys()
        switcherSubject.send(true)
    }

    func ended(_ recorder: UUID) {
        guard recorders.remove(recorder) != nil, recorders.isEmpty else { return }
        resume()
    }

    /// Takes every shortcut back at once: MacPocket stopped being the active app, so no recorder can be listening.
    func endAll() {
        guard !recorders.isEmpty else { return }
        recorders = []
        resume()
    }

    /// Another MacPocket shortcut that works now comes first: that one the person can change in MacPocket.
    func clash(for combo: KeyCombo) -> KeyComboClash? {
        if let title = toolUsing(combo) { return .pocket(title) }
        return systemShortcuts().contains { $0.combo == combo } ? .system : nil
    }

    /// The MacPocket tool whose working shortcut is `combo`, without reading macOS's shortcuts.
    func toolUsing(_ combo: KeyCombo) -> String? { registry.owner(of: combo)?.title }

    private func resume() {
        switcherSubject.send(false)
        resumeHotKeys()
        registry.release()
    }
}
