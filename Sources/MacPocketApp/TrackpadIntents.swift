import AppIntents
import MacPocketCore

/// What the Shortcuts action does. A separate enum so saved shortcuts keep their identifiers.
enum TrackpadPauseIntentValue: String, AppEnum {
    case fifteenMinutes, oneHour, untilResumed, resume

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Trackpad Hareketleri"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .fifteenMinutes: DisplayRepresentation(title: "15 dakika duraklat", image: .init(systemName: "pause.circle")),
        .oneHour: DisplayRepresentation(title: "1 saat duraklat", image: .init(systemName: "pause.circle")),
        .untilResumed: DisplayRepresentation(title: "Yeniden açana dek duraklat", image: .init(systemName: "pause.circle")),
        .resume: DisplayRepresentation(title: "Sürdür", image: .init(systemName: "play.circle")),
    ]

    var duration: TrackpadGesturePauseDuration? {
        switch self {
        case .fifteenMinutes: .fifteenMinutes
        case .oneHour: .oneHour
        case .untilResumed: .untilResumed
        case .resume: nil
        }
    }
}

/// Pauses or resumes every trackpad gesture without opening the app, as the page's "Duraklat" does. Works while
/// the Trackpad module is off too: the pause is stored and applies when the module starts.
struct PauseTrackpadGesturesIntent: AppIntent {
    static let title: LocalizedStringResource = "Trackpad Hareketlerini Duraklat / Sürdür"
    static let description = IntentDescription("Tüm trackpad hareketlerini belirli bir süre duraklatır ya da yeniden başlatır.")
    static let openAppWhenRun = false

    @Parameter(title: "İşlem", default: .fifteenMinutes)
    var action: TrackpadPauseIntentValue

    static var parameterSummary: some ParameterSummary { Summary("Trackpad hareketleri: \(\.$action)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let paused = TrackpadPauseIntentRunner.run(action, service: .shared)
        return .result(value: paused, dialog: IntentDialog(stringLiteral: TrackpadPauseIntentRunner.summary(action)))
    }
}

enum TrackpadPauseIntentRunner {
    /// Returns whether the gestures are paused afterwards.
    @MainActor @discardableResult
    static func run(_ action: TrackpadPauseIntentValue, service: TrackpadGestureService) -> Bool {
        if let duration = action.duration { service.pause(for: duration) } else { service.resume() }
        return service.pause != nil
    }

    static func summary(_ action: TrackpadPauseIntentValue) -> String {
        switch action {
        case .fifteenMinutes: String(localized: "Trackpad hareketleri 15 dakika duraklatıldı.")
        case .oneHour: String(localized: "Trackpad hareketleri 1 saat duraklatıldı.")
        case .untilResumed: String(localized: "Trackpad hareketleri sen sürdürene dek duraklatıldı.")
        case .resume: String(localized: "Trackpad hareketleri sürdürüldü.")
        }
    }
}
