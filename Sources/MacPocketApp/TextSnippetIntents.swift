import AppIntents
import MacPocketCore

/// Turns snippet expansion on or off without opening the app, as the page's switch does (for example off while
/// screen sharing). Works while the module is off too: the switch is stored and applies when the module starts.
struct SetTextSnippetsIntent: AppIntent {
    static let title: LocalizedStringResource = "Metin Kısayollarını Aç / Kapat"
    static let description = IntentDescription("Yazdığın tetikleyicilerin metne dönüşmesini açar ya da kapatır.")
    static let openAppWhenRun = false

    @Parameter(title: "Açık", default: true)
    var enabled: Bool

    static var parameterSummary: some ParameterSummary { Summary("Metin kısayolları: \(\.$enabled)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        TextSnippetService.shared.settings.enabled = enabled
        let dialog = enabled ? String(localized: "Metin kısayolları açıldı.") : String(localized: "Metin kısayolları kapatıldı.")
        return .result(value: enabled, dialog: IntentDialog(stringLiteral: dialog))
    }
}
