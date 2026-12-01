import MacPocketAIUsage
import MacPocketCore
import SwiftUI

/// Modules whose colors follow the alert setting of their own page, so the menu bar item, its panel, the page
/// and the Stats Bar editor all agree. The page's setting is the only stored value; the Stats Bar edits it.
@MainActor
enum MenuBarSharedThresholds {
    /// How far above the Bluetooth alert threshold a level still reads as a warning (the page and the panel
    /// color it orange there).
    static let bluetoothWarningMargin = 15

    /// Replaces the stored thresholds of `module` with its page's, when it has one.
    static func apply(_ module: MenuBarModule, to settings: inout MenuBarModuleSettings,
                      aiUsage: AIUsageSettings = AIUsageService.shared.settings,
                      bluetoothThreshold: Int = BluetoothBatteryService.shared.settings.threshold) {
        switch module {
        case .aiUsage:
            let defaults = AIUsageSettings()
            // Nil while the page uses its defaults, so the Stats Bar offers "Varsayılana Dön" only after a change.
            settings.warningThreshold = aiUsage.warning == defaults.warning ? nil : aiUsage.warning
            settings.criticalThreshold = aiUsage.critical == defaults.critical ? nil : aiUsage.critical
        case .bluetooth:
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

/// The Bluetooth alert threshold, edited from the Stats Bar: the same value and choices as the Bluetooth
/// Batteries page.
struct BluetoothThresholdPicker: View {
    @ObservedObject private var service = BluetoothBatteryService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Picker("Düşük pil eşiği", selection: $service.settings.threshold) {
                ForEach([10, 15, 20, 30], id: \.self) { value in Text("%\(value)").tag(value) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            Text("Eşik ve altı kırmızı, \(MenuBarSharedThresholds.bluetoothWarningMargin) puan üstüne kadarı turuncu. Bluetooth Pilleri sayfasındaki uyarı eşiğiyle aynı ayardır.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
