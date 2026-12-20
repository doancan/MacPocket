import AppIntents
import MacPocketClipboard
import MacPocketCore

/// What the Shortcuts action does. A separate enum so saved shortcuts keep their identifiers.
enum ClipboardPauseIntentValue: String, AppEnum {
    case fifteenMinutes, oneHour, nextCopy, resume

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Pano Geçmişi"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .fifteenMinutes: DisplayRepresentation(title: "15 dakika duraklat", image: .init(systemName: "pause.circle")),
        .oneHour: DisplayRepresentation(title: "1 saat duraklat", image: .init(systemName: "pause.circle")),
        .nextCopy: DisplayRepresentation(title: "Sonraki kopyayı kaydetme", image: .init(systemName: "pause.circle")),
        .resume: DisplayRepresentation(title: "Sürdür", image: .init(systemName: "play.circle")),
    ]

    var choice: ClipboardPauseChoice? {
        switch self {
        case .fifteenMinutes: .fifteenMinutes
        case .oneHour: .oneHour
        case .nextCopy: .nextCopy
        case .resume: nil
        }
    }
}

/// Pauses or resumes clipboard history without opening the app, as the history's "Duraklat" does. Refuses while
/// history is off: there is nothing to pause, and a stored pause would outlive the reason for it.
struct PauseClipboardHistoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Pano Geçmişini Duraklat / Sürdür"
    static let description = IntentDescription("Kopyaladıklarını bir süre ya da yalnız sonraki kopya için geçmişe kaydetmez, ya da kaydetmeyi sürdürür.")
    static let openAppWhenRun = false

    @Parameter(title: "İşlem", default: .fifteenMinutes)
    var action: ClipboardPauseIntentValue

    static var parameterSummary: some ParameterSummary { Summary("Pano geçmişi: \(\.$action)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let service = ClipboardService.shared
        guard service.moduleRunning, service.settings.enabled else {
            return .result(value: false, dialog: "Pano geçmişi kapalı; duraklatılacak bir şey yok.")
        }
        if let choice = action.choice { service.pauseHistory(choice.pause(from: Date())) } else { service.resumeHistory() }
        let dialog = service.pause == nil ? String(localized: "Pano geçmişi kaydediyor.") : ClipboardPauseMenu.status(of: service.pause)
        return .result(value: service.pause != nil, dialog: IntentDialog(stringLiteral: dialog))
    }
}
