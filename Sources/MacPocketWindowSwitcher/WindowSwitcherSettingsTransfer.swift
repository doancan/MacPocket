import Foundation
import MacPocketCore

/// The switcher's part of settings transfer: an imported shortcut list, action bindings or exception list must load
/// as the switcher would load it, or the import changes nothing.
package enum WindowSwitcherSettingsTransfer {
    package static let validators: [String: @Sendable (Any) -> Bool] = [
        SwitcherShortcutStore.key: validShortcuts,
        SwitcherActionBindings.key: validActionBindings,
        SwitcherExceptionStore.key: validExceptions,
    ]

    private struct ImportedShortcutIdentity: Decodable { let id: UUID }

    private static func validShortcuts(_ value: Any) -> Bool {
        guard let data = value as? Data,let identities = try? JSONDecoder().decode([ImportedShortcutIdentity].self,from: data),
              let list = try? JSONDecoder().decode([SwitcherShortcut].self,from: data),identities.count == list.count else { return false }
        return SwitcherShortcutValidation.problems(list).isEmpty && Set(list.map(\.id)).count == list.count
    }

    private static func validActionBindings(_ value: Any) -> Bool {
        guard let data = value as? Data,let list = try? JSONDecoder().decode([SwitcherActionBinding].self,from: data) else { return false }
        let merged = SwitcherActionBinding.defaults.map { original in list.first { $0.action == original.action } ?? original }
        return SwitcherActionBindings.problems(list).isEmpty && SwitcherActionBindings.problems(merged).isEmpty
    }

    private static func validExceptions(_ value: Any) -> Bool {
        guard let data = value as? Data,let list = try? JSONDecoder().decode([SwitcherExceptionRule].self,from: data) else { return false }
        return list.count <= SwitcherExceptionStore.maximumCount && Set(list.map(\.id)).count == list.count && list.allSatisfy { $0.validationMessage == nil }
    }
}
