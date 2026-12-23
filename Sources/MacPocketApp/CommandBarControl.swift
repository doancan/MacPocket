import MacPocketCore
import MacPocketUI

/// A Command Bar row that controls something already running, or starts a recording. The row names one action and Return
/// does only that one: the state is read again then, so a row that said stop never starts.
enum CommandBarControl: Equatable {
    case startRecording, stopRecording, pauseRecording, resumeRecording, stopKeepingAwake

    struct State {
        /// The Screen Recording module is on.
        var recorderRunning = false
        var recording = false
        var paused = false
        /// A recording is being started, or its file is being finished.
        var recorderBusy = false
        var awake: AwakeSession?
    }

    static func offered(in state: State) -> [CommandBarControl] {
        var controls: [CommandBarControl] = []
        if state.recorderRunning, !state.recorderBusy {
            controls += state.recording ? [.stopRecording, state.paused ? .resumeRecording : .pauseRecording] : [.startRecording]
        }
        if state.awake?.active == true { controls.append(.stopKeepingAwake) }
        return controls
    }

    func isOffered(in state: State) -> Bool { Self.offered(in: state).contains(self) }

    /// One per row while its title changes with the state, so a pin and the recents survive.
    var id: String {
        switch self {
        case .startRecording, .stopRecording: "command:record"
        case .pauseRecording, .resumeRecording: "command:record.pause"
        case .stopKeepingAwake: "command:awake.stop"
        }
    }

    var owners: Set<PocketModule> { self == .stopKeepingAwake ? [] : [.recorder] }

    @MainActor func entry(in state: State) -> CommandBarService.Entry {
        CommandBarService.Entry(search: .init(id: id, title: title, subtitle: subtitle(in: state), keywords: keywords, kind: .action),
                                symbol: symbol, target: .control(self))
    }

    private var title: String {
        switch self {
        case .startRecording: String(localized: "Ekran kaydını başlat")
        case .stopRecording: String(localized: "Ekran kaydını durdur")
        case .pauseRecording: String(localized: "Ekran kaydını duraklat")
        case .resumeRecording: String(localized: "Ekran kaydını sürdür")
        case .stopKeepingAwake: String(localized: "Uyanık tutmayı durdur")
        }
    }

    private func subtitle(in state: State) -> String {
        guard self == .stopKeepingAwake else { return String(localized: "Ekran Kaydı") }
        return state.awake?.endsAt.map { String(localized: "Bitiş \(pocketClockTime($0))") } ?? String(localized: "Süresiz")
    }

    private var keywords: String {
        self == .stopKeepingAwake ? "stop keep awake caffeinate sleep uyanık tut uyku" : "screen recording record video gif ekran kaydı kayıt"
    }

    private var symbol: String {
        switch self {
        case .startRecording: "record.circle"
        case .stopRecording: "stop.circle"
        case .pauseRecording: "pause.circle"
        case .resumeRecording: "play.circle"
        case .stopKeepingAwake: "cup.and.saucer"
        }
    }
}
