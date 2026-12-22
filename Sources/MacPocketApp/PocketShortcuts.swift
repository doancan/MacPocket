import MacPocketCore
import SwiftUI

/// Who owns a system-wide shortcut: what it does and where it is set. Settings › Kısayollar lists the shortcuts
/// by these.
struct PocketShortcutOwner: Equatable {
    /// Stable and unique per shortcut ("clipboard", "screenshot.area").
    let id: String
    let title: String
    /// The page or tool where the shortcut is set.
    let destination: CatalogTarget
    /// Shortcuts of one tool share a section; this orders them inside it.
    var order = 0
}

/// The system-wide shortcuts that are registered right now, filled by the registrations themselves
/// (`PocketGlobalHotKey` and the Window Switcher), so the list can never drift from what actually works.
@MainActor
@Observable
final class PocketShortcutRegistry {
    static let shared = PocketShortcutRegistry()

    struct Entry: Identifiable, Equatable {
        let owner: PocketShortcutOwner
        let combo: KeyCombo
        /// False when macOS refused the registration: the shortcut does nothing.
        let registered: Bool
        var id: String { owner.id }
    }

    private(set) var entries: [String: Entry] = [:]
    /// The changes made while held, published together when the hold ends.
    @ObservationIgnored private var pending: [String: Entry]?

    func record(_ owner: PocketShortcutOwner, combo: KeyCombo, registered: Bool) {
        let entry = Entry(owner: owner, combo: combo, registered: registered)
        update { $0[owner.id] = entry }
    }

    func remove(_ ownerID: String) {
        update { $0[ownerID] = nil }
    }

    /// Replaces every entry whose id starts with `prefix` (a tool that registers its shortcuts as one set).
    func replace(prefix: String, with new: [Entry]) {
        update { entries in
            entries = entries.filter { !$0.key.hasPrefix(prefix) }
            for entry in new { entries[entry.id] = entry }
        }
    }

    /// While a shortcut is recorded every global shortcut gives its keys back and some unregister: the list keeps
    /// showing what was there (no flicker in Settings, and the recorder can still name who uses a combination) and
    /// takes the changes made meanwhile when `release` ends the hold.
    func hold() {
        guard pending == nil else { return }
        pending = entries
    }

    func release() {
        guard let held = pending else { return }
        pending = nil
        if held != entries { entries = held }
    }

    /// The working shortcut that uses `combo`, if any; the first by id when several share it. While held, a
    /// shortcut registered since is found too, and so is one that stepped aside for the recording (the Window
    /// Switcher clears its entries while its keys are given back).
    func owner(of combo: KeyCombo) -> PocketShortcutOwner? {
        let held = pending.flatMap { Self.owner(of: combo, in: $0) }
        return held ?? Self.owner(of: combo, in: entries)
    }

    private static func owner(of combo: KeyCombo, in entries: [String: Entry]) -> PocketShortcutOwner? {
        entries.values.filter { $0.registered && $0.combo == combo }.min { $0.id < $1.id }?.owner
    }

    private func update(_ change: (inout [String: Entry]) -> Void) {
        var next = pending ?? entries
        change(&next)
        if pending != nil { pending = next }
        else if next != entries { entries = next }
    }
}

extension PocketShortcutOwner {
    static let clipboard = Self(id: "clipboard", title: String(localized: "Pano Geçmişi’ni aç"), destination: .tool(.clipboard))
    static let pasteStack = Self(id: "clipboard.paste-stack", title: String(localized: "Yapıştırma yığını: başlat, sıradakini yapıştır"),
                                 destination: .tool(.clipboard), order: 1)
    static let commandBar = Self(id: "command-bar", title: String(localized: "Komut Çubuğu’nu aç"), destination: .tool(.commandBar))
    static let shelf = Self(id: "shelf", title: String(localized: "Dosya Rafı’nı aç"), destination: .tool(.shelf))
    static let recorder = Self(id: "recorder", title: String(localized: "Ekran kaydını başlat veya durdur"), destination: .tool(.recorder))
    static let audioOutput = Self(id: "audio", title: String(localized: "Sonraki ses çıkışına geç"), destination: .tool(.audio))
    static let microphone = Self(id: "microphone", title: String(localized: "Mikrofonu sessize al veya aç"), destination: .tool(.audio), order: 1)
    static let menuBarOrganizer = Self(id: "menu-bar-organizer", title: String(localized: "Gizli menü çubuğu simgelerini göster"),
                                       destination: .tool(.menuBarOrganizer))

    static func screenshot(_ mode: ScreenshotMode) -> Self {
        Self(id: "screenshot." + String(describing: mode), title: String(localized: "Ekran görüntüsü: \(mode.localizedTitle)"),
             destination: .tool(.screenshot), order: ScreenshotMode.allCases.firstIndex(of: mode) ?? 0)
    }

    static func windowLayout(_ action: WindowLayoutAction) -> Self {
        Self(id: "window-layout." + action.rawValue, title: action.title, destination: .tool(.windowLayout),
             order: WindowLayoutAction.allCases.firstIndex(of: action) ?? 0)
    }

    /// Listed after the layout actions, in the order the presets are listed.
    static func windowSizePreset(_ preset: WindowSizePreset, index: Int) -> Self {
        Self(id: "window-layout.size." + preset.id.uuidString, title: String(localized: "Pencere boyutu: \(preset.title)"),
             destination: .tool(.windowLayout), order: WindowLayoutAction.allCases.count + index)
    }

    static func screenGrab(_ action: ScreenGrabService.Action) -> Self {
        let title = switch action {
        case .text: String(localized: "Ekrandaki metni oku")
        case .code: String(localized: "QR kodunu oku")
        case .color: String(localized: "Ekrandan renk al")
        case .ruler: String(localized: "Ekranda ölç")
        }
        return Self(id: "screen-grab." + action.rawValue, title: title, destination: .tool(.screenGrab),
                    order: ScreenGrabService.Action.allCases.firstIndex(of: action) ?? 0)
    }

    static let windowSwitcherPrefix = "window-switcher."
    static func windowSwitcher(index: Int) -> Self {
        Self(id: windowSwitcherPrefix + String(index), title: String(localized: "Pencereler arasında geç"),
             destination: .tool(.windowSwitcher), order: index)
    }

    static let sshQuickConnect = Self(id: "ssh.quick-connect", title: String(localized: "SSH Hızlı Bağlan’ı aç"), destination: .page(.ssh))
}

/// The main window's menu shortcuts. `PocketCommands` binds its items from this table and Settings › Kısayollar
/// lists it, so the two always agree.
enum PocketMenuShortcut: CaseIterable {
    case showWindow, find, sidebarSearch, commandBar, quickLook, taskManager, backToTools, refresh, pauseMonitoring

    var keyboardShortcut: KeyboardShortcut {
        switch self {
        case .showWindow: KeyboardShortcut("0", modifiers: .command)
        case .find: KeyboardShortcut("f", modifiers: .command)
        case .sidebarSearch: KeyboardShortcut("f", modifiers: [.command, .option])
        case .commandBar: KeyboardShortcut("k", modifiers: [.command, .shift])
        case .quickLook: KeyboardShortcut("m", modifiers: [.command, .shift])
        case .taskManager: KeyboardShortcut("t", modifiers: [.command, .shift])
        case .backToTools: KeyboardShortcut("[", modifiers: .command)
        case .refresh: KeyboardShortcut("r", modifiers: .command)
        case .pauseMonitoring: KeyboardShortcut("p", modifiers: [.command, .shift])
        }
    }

    var title: String {
        switch self {
        case .showWindow: String(localized: "MacPocket Penceresini Göster")
        case .find: String(localized: "Ara…")
        case .sidebarSearch: String(localized: "Sayfa veya Araç Ara…")
        case .commandBar: String(localized: "Komut Çubuğu’nu Aç")
        case .quickLook: String(localized: "Hızlı Bakışı Göster")
        case .taskManager: String(localized: "Görev Yöneticisi")
        case .backToTools: String(localized: "Araçlara Dön")
        case .refresh: String(localized: "Şimdi Yenile")
        case .pauseMonitoring: String(localized: "İzlemeyi Duraklat veya Sürdür")
        }
    }
}

extension KeyboardShortcut {
    /// The keys as menus show them: ⌃⌥⇧⌘ then the key.
    var displayName: String {
        (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "")
            + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "")
            + String(key.character).uppercased()
    }
}
