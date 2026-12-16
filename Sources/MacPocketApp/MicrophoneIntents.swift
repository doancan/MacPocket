import AppIntents
import MacPocketCore

/// Mutes or unmutes the default microphone without opening the app, as the Ses Çıkışı page's button does. Refuses
/// while the Ses Çıkışı module is off: nothing would then put the microphone back when MacPocket quits.
struct ToggleMicrophoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Mikrofonu Aç / Kapat"
    static let description = IntentDescription("Varsayılan mikrofonu sessize alır ya da yeniden açar. MacPocket kapanınca mikrofon eski haline döner.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let service = MicrophoneMuteService.shared
        guard let outcome = service.toggle() else {
            return .result(value: false, dialog: "Ses Çıkışı modülü kapalı. Ayarlar › Modüller’den açabilirsin.")
        }
        return .result(value: service.muted, dialog: IntentDialog(stringLiteral: Self.summary(outcome)))
    }

    static func summary(_ outcome: MicrophoneMuteController.Outcome) -> String {
        switch outcome {
        case .muted: String(localized: "Mikrofon sessize alındı.")
        case .unmuted: String(localized: "Mikrofon açık.")
        case .alreadyMuted: String(localized: "Mikrofon zaten sessizde; MacPocket onu açmaz.")
        case .restorePending: String(localized: "Mikrofon henüz eski haline dönmedi; MacPocket yeniden deneyecek")
        case .noInput: String(localized: "Ses girişi bulunamadı")
        case .failed: String(localized: "Mikrofon sessize alınamadı; mikrofon açık.")
        }
    }
}
