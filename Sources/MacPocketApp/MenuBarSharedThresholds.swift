import MacPocketAIUsage
import MacPocketCore
import SwiftUI

/// Modules whose colors follow their own alert setting (AI Quotas' page, the Bluetooth module's alert), so the
/// menu bar item, its panel and the Stats Bar editor all agree. That setting is the only stored value; the Stats
/// Bar edits it.
@MainActor
enum MenuBarSharedThresholds {
    /// How far above the Bluetooth alert threshold a level still reads as a warning (the lists color it orange
    /// there too).
    static let bluetoothWarningMargin = BluetoothBatterySettings.warningMargin

    /// Replaces the stored thresholds of `module` with its page's, when it has one. The owning service is read only for
    /// its own module, so drawing another item never creates it.
    static func apply(_ module: MenuBarModule, to settings: inout MenuBarModuleSettings,
                      aiUsage: AIUsageSettings? = nil, bluetoothThreshold: Int? = nil) {
        switch module {
        case .aiUsage:
            let aiUsage = aiUsage ?? AIUsageService.shared.settings
            let defaults = AIUsageSettings()
            // Nil while the page uses its defaults, so the Stats Bar offers "Varsayılana Dön" only after a change.
            settings.warningThreshold = aiUsage.warning == defaults.warning ? nil : aiUsage.warning
            settings.criticalThreshold = aiUsage.critical == defaults.critical ? nil : aiUsage.critical
        case .bluetooth:
            let bluetoothThreshold = bluetoothThreshold ?? BluetoothBatteryService.shared.settings.threshold
            settings.criticalThreshold = Double(bluetoothThreshold)
            settings.warningThreshold = Double(bluetoothThreshold + bluetoothWarningMargin)
        default:
            break
        }
    }

    static func applied(_ module: MenuBarModule, _ settings: MenuBarModuleSettings) -> MenuBarModuleSettings {
        var copy = settings
        apply(module, to: &copy)
        return copy
    }

    /// The AI usage thresholds as the Stats Bar edits them: reads and writes the AI Quotas setting, keeps the
    /// rest of the module's settings in the Stats Bar store.
    static func aiUsageBinding(_ stored: Binding<MenuBarModuleSettings>) -> Binding<MenuBarModuleSettings> {
        Binding(get: { applied(.aiUsage, stored.wrappedValue) }, set: { edited in
            let defaults = AIUsageSettings()
            var ai = AIUsageService.shared.settings
            ai.warning = edited.warningThreshold ?? defaults.warning
            ai.critical = edited.criticalThreshold ?? defaults.critical
            AIUsageService.shared.setSettings(ai)
            var rest = edited
            rest.warningThreshold = nil
            rest.criticalThreshold = nil
            stored.wrappedValue = rest
        })
    }
}
