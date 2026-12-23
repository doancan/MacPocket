import AppKit
import MacPocketCore
import MacPocketWindowSwitcher
import SwiftUI

struct SwitcherNavigationSettings: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [arrowKeys, vimKeys, numberKeys]
    private static let arrowKeys = SettingsSearchItem("switcher.arrows", section: "Davranış", title: "Ok tuşlarıyla gezin",
                                                      keywords: "arrow keys")
    private static let vimKeys = SettingsSearchItem("switcher.vim", section: "Davranış", title: "Vim tuşlarıyla gezin (h/j/k/l)",
                                                    keywords: "vim keys")
    private static let numberKeys = SettingsSearchItem("switcher.numbers", section: "Davranış", title: "1–9 tuşlarıyla pencereye geç",
                                                       keywords: "number keys rakam")

    let bindings: [SwitcherActionBinding]
    @AppStorage private var arrows: Bool
    @AppStorage private var vim: Bool
    @AppStorage private var numbers: Bool
    init(bindings: [SwitcherActionBinding], defaults: UserDefaults = .standard) {
        self.bindings = bindings
        _arrows = AppStorage(wrappedValue: true, SwitcherNavigationOptions.arrowsKey, store: defaults)
        _vim = AppStorage(wrappedValue: false, SwitcherNavigationOptions.vimKey, store: defaults)
        _numbers = AppStorage(wrappedValue: true, SwitcherNavigationOptions.numbersKey, store: defaults)
    }
    private var options: SwitcherNavigationOptions { SwitcherNavigationOptions(arrows: arrows, vim: vim, numbers: numbers) }
    private var overrides: [SwitcherActionBinding] {
        var characters: [UInt16: String] = [:], shifted: [UInt16: String] = [:]
        for code in Set(bindings.compactMap(\.keyCode)) {
            if let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState),virtualKey: code,keyDown: true) {
                characters[code] = NSEvent(cgEvent: event)?.charactersIgnoringModifiers
                event.flags = .maskShift
                shifted[code] = NSEvent(cgEvent: event)?.charactersIgnoringModifiers
            }
        }
        return options.overriddenBindings(bindings,characters: characters,shiftedCharacters: shifted)
    }
    var body: some View {
        Toggle(Self.arrowKeys.title, isOn: $arrows)
            .settingsSearchAnchor(Self.arrowKeys)
        Toggle(Self.vimKeys.title, isOn: $vim)
            .settingsSearchAnchor(Self.vimKeys)
        Toggle(Self.numberKeys.title, isOn: $numbers)
            .settingsSearchAnchor(Self.numberKeys)
        Text("h/l önceki/sonraki pencereyi, j/k alt/üst sırayı seçer. Vim açıkken / aramayı başlatır; aramada h/j/k/l normal metindir. Tab/Shift+Tab her zaman kullanılabilir. Değişiklikler sonraki panel açılışında uygulanır.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Text("1–9 tuşları o sıradaki pencereye hemen geçer; ilk dokuz kartta numarası görünür. Arama yaparken rakamlar aramaya yazılır.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        let scopeKey = WindowSwitcherHotkeyController.scopeKeyName()
        Text("Panelde \(scopeKey) yalnız seçili pencerenin uygulamasını listeler; ⇧\(scopeKey) listeyi önce görünür masaüstlerine, sonra bu ekrandakine daraltır. Panel her açılışta tüm pencerelerle başlar. Bu tuşla açılan bir kısayolun varsa, değiştirici tuşu basılıyken o kısayol çalışır.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

        let conflicts = overrides
        if !conflicts.isEmpty {
            let list = conflicts.map { "\($0.displayName): \($0.action.localizedTitle)" }.joined(separator: ", ")
            Label(String(localized: "Özel eylemler gezinmeden önce uygulanır: \(list)"), systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Shortcuts that take a key the open panel uses for itself, while another list is held open with the same
/// modifiers. Shown next to the shortcuts; the shortcuts keep working.
struct SwitcherPanelKeyConflictNote: View {
    let shortcuts: [SwitcherShortcut]
    @AppStorage private var numbers: Bool
    init(shortcuts: [SwitcherShortcut], defaults: UserDefaults = .standard) {
        self.shortcuts = shortcuts
        _numbers = AppStorage(wrappedValue: true, SwitcherNavigationOptions.numbersKey, store: defaults)
    }
    var body: some View {
        let shadowed = SwitcherNavigationOptions(numbers: numbers).shadowedShortcuts(shortcuts)
        if !shadowed.isEmpty {
            let list = shadowed.map(\.displayName).joined(separator: ", ")
            Label(String(localized: "Panel açıkken bu kısayolların rakamı pencere seçmez, kısayol çalışır: \(list)"), systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
