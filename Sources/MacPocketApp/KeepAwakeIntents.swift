import AppIntents
import MacPocketCore

/// Shortcuts actions for Keep Awake, so a Focus or a home automation can start and stop it. They run the same
/// path as the menu bar and the Command Bar: the display follows the app's setting and the battery floor holds.
struct KeepAwakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Mac’i Uyanık Tut"
    static let description = IntentDescription("Mac’i girilen dakika kadar uyanık tutar; süre boş kalırsa durdurana kadar. Ekranın ne yapacağı MacPocket’teki ayarına göre.")
    static let openAppWhenRun = false

    /// The range is a literal for the App Intents metadata: a week, `KeepAwakeIntentRunner.maximumMinutes`.
    @Parameter(title: "Dakika", inclusiveRange: (1, 10_080))
    var minutes: Int?

    static var parameterSummary: some ParameterSummary { Summary("Mac’i \(\.$minutes) dakika uyanık tut") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let outcome = await KeepAwakeIntentRunner.start(minutes: minutes, model: PocketApplicationState.shared.model)
        return .result(value: outcome.awake, dialog: IntentDialog(stringLiteral: outcome.message))
    }
}

struct StopKeepAwakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Uyanık Tutmayı Durdur"
    static let description = IntentDescription("Mac’i uyanık tutmayı bırakır; Mac yeniden olağan zamanında uyur.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let outcome = await KeepAwakeIntentRunner.stop(model: PocketApplicationState.shared.model)
        return .result(value: outcome.awake, dialog: IntentDialog(stringLiteral: outcome.message))
    }
}

/// What the two actions do, apart from the App Intents plumbing, so tests can run them on a model with a fake
/// sleep controller.
@MainActor enum KeepAwakeIntentRunner {
    /// A week, the longest session the sleep controller accepts.
    static let maximumMinutes = Int(SleepController.maximumDurationSeconds / 60)

    struct Outcome: Equatable {
        /// Whether the Mac is kept awake afterwards.
        let awake: Bool
        let message: String
    }

    static func start(minutes: Int?, model: PocketModel) async -> Outcome {
        let session = await model.startAwake(duration: minutes.map { Double($0) * 60 })
        guard session?.active == true else {
            return Outcome(awake: false, message: model.awakeError ?? String(localized: "Mac uyanık tutulamadı."))
        }
        let message = minutes.map { String(localized: "Mac \($0) dakika uyanık tutulacak") }
            ?? String(localized: "Mac sen durdurana kadar uyanık tutulacak.")
        return Outcome(awake: true, message: message)
    }

    static func stop(model: PocketModel) async -> Outcome {
        guard model.awakeSession?.active == true else {
            return Outcome(awake: false, message: String(localized: "Mac zaten uyanık tutulmuyor."))
        }
        await model.stopAwake()
        guard model.awakeSession?.active != true else {
            return Outcome(awake: true, message: model.awakeError ?? String(localized: "Uyanık tutma durdurulamadı."))
        }
        return Outcome(awake: false, message: String(localized: "Uyanık tutma durduruldu."))
    }
}
