import AppKit
import MacPocketCore
import os
import SwiftUI

@MainActor
package enum KeyComboPresentation {
    package static func displayName(_ combo: KeyCombo) -> String {
        let key: String
        if combo.keyCode == 49 { key = String(localized: "Boşluk") }
        else if combo.keyCode <= 50, ![36, 48].contains(combo.keyCode),
                let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: combo.keyCode, keyDown: true),
                let characters = NSEvent(cgEvent: event)?.charactersIgnoringModifiers, !characters.isEmpty {
            key = characters.uppercased()
        } else { key = SwitcherKeys.name(for: combo.keyCode) }
        return symbols(combo.modifiers) + key
    }

    /// The modifiers as menus show them, in the order ⌃⌥⇧⌘.
    package static func symbols(_ modifiers: KeyCombo.Modifiers) -> String {
        (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "")
            + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "")
    }
}

/// Who else uses a combination, as the app looks it up for the recorder.
package enum KeyComboClash: Equatable, Sendable {
    /// Another MacPocket shortcut, by what it does ("Pano Geçmişi’ni aç").
    case pocket(String)
    /// One of macOS's own shortcuts, switched on.
    case system
}

/// What one key press does to a recording, kept apart from the view so it can be tested.
package enum KeyComboRecording {
    package enum Outcome: Equatable {
        case cancel
        case clear
        case accept(KeyCombo)
        /// Saved, though one of macOS's own shortcuts uses the same keys.
        case acceptUsedBySystem(KeyCombo)
        case reject
        /// Another MacPocket shortcut uses the keys: nothing is saved and the recording goes on.
        case taken(by: String)
    }

    /// What the recorder says under its button.
    package enum Notice: Equatable {
        case needsModifier
        case unsupportedKey
        case taken(by: String)
        case usedBySystem
        /// Modifiers were held and let go with no key arriving: something outside the app took the press.
        case noKeyArrived
    }

    /// `current` is the shortcut being edited: pressing it again keeps it. `clash` is who else uses the pressed
    /// combination. A recorder for keys MacPocket sends (`requiresModifier` false: a mouse button or a gesture
    /// pressing ⇧⌘4) records any supported key, since sending another shortcut's keys is the point.
    package static func outcome(keyCode: UInt16, modifiers: KeyCombo.Modifiers, allowsClearing: Bool, requiresModifier: Bool,
                                current: KeyCombo? = nil, clash: KeyComboClash? = nil) -> Outcome {
        if keyCode == 53 { return .cancel }
        if allowsClearing, keyCode == 51, modifiers.isEmpty { return .clear }
        let candidate = KeyCombo(keyCode: keyCode, modifiers: modifiers)
        guard requiresModifier else { return SwitcherKeys.isSupported(keyCode) ? .accept(candidate) : .reject }
        guard candidate.isValidGlobalShortcut else { return .reject }
        if candidate == current { return .accept(candidate) }
        switch clash {
        case .pocket(let owner): return .taken(by: owner)
        case .system: return .acceptUsedBySystem(candidate)
        case nil: return .accept(candidate)
        }
    }

    /// The notice belongs to the last press only: a saved, cancelled or cleared recording leaves none behind,
    /// except the warning that macOS also uses the saved keys.
    package static func notice(after outcome: Outcome, requiresModifier: Bool) -> Notice? {
        switch outcome {
        case .reject: requiresModifier ? .needsModifier : .unsupportedKey
        case .taken(let owner): .taken(by: owner)
        case .acceptUsedBySystem: .usedBySystem
        case .cancel, .clear, .accept: nil
        }
    }
}

/// The modifiers held while recording, and whether a press went missing: held and let go with no key arriving.
package struct HeldModifiers: Equatable {
    package private(set) var current: KeyCombo.Modifiers = []
    /// Every modifier held since the first went down.
    private var pressed: KeyCombo.Modifiers = []
    private var keyCame = false

    package init() {}

    /// Returns true when the last modifier goes up after ⌘, ⌃ or ⌥ was held and no key arrived meanwhile: ⇧ alone
    /// is typing, not a shortcut.
    package mutating func change(to modifiers: KeyCombo.Modifiers) -> Bool {
        if current.isEmpty { pressed = []; keyCame = false }
        current = modifiers
        pressed.formUnion(modifiers)
        guard modifiers.isEmpty else { return false }
        return !keyCame && !pressed.intersection([.command, .control, .option]).isEmpty
    }

    package mutating func keyArrived() { keyCame = true }
}

/// How the app backs every recorder: who else uses a combination, and the start and end of each recording, so
/// MacPocket's own global shortcuts step aside meanwhile (they would take the press before the recorder sees it).
/// The app sets it once at each window's root. Recorders other than `KeyComboRecorder` (the Window Switcher's)
/// use it through `begin`, `ended` and `stopsWhenAnotherRecordingBegins` too.
package struct KeyComboRecordingSupport: Sendable {
    /// Posted with the recording's id when one begins: every other recorder stops.
    package static let recordingBegan = Notification.Name("MacPocket.keyComboRecordingBegan")

    package let clash: @MainActor @Sendable (KeyCombo) -> KeyComboClash?
    /// The MacPocket tool whose working shortcut is `combo`, by what it does; macOS's shortcuts are not read.
    package let toolUsing: @MainActor @Sendable (KeyCombo) -> String?
    package let began: @MainActor @Sendable (UUID) -> Void
    package let ended: @MainActor @Sendable (UUID) -> Void

    package init(clash: @escaping @MainActor @Sendable (KeyCombo) -> KeyComboClash?, toolUsing: @escaping @MainActor @Sendable (KeyCombo) -> String?,
                 began: @escaping @MainActor @Sendable (UUID) -> Void, ended: @escaping @MainActor @Sendable (UUID) -> Void) {
        self.clash = clash
        self.toolUsing = toolUsing
        self.began = began
        self.ended = ended
    }

    /// Starts recording `id`: the app hears of it before the other recorders stop, so global shortcuts stay
    /// suspended between them.
    @MainActor package func begin(_ id: UUID) {
        began(id)
        NotificationCenter.default.post(name: Self.recordingBegan, object: id)
    }

    /// A recorder hosted without the app's support: another tool's shortcut would take the press and the recorder
    /// would seem dead, so the omission stops a debug build and is logged in a release one.
    package static let missing = KeyComboRecordingSupport(clash: { _ in nil }, toolUsing: { _ in nil }, began: { _ in
        Logger(subsystem: "com.doancan.MacPocket", category: "Shortcuts")
            .fault("keyComboRecording is not set in this view's environment; global shortcuts stay active while recording")
        assertionFailure("keyComboRecording is not set in this view's environment")
    }, ended: { _ in })
}

extension View {
    /// Stops recording `id` when another recorder begins or MacPocket stops being the active app.
    package func stopsRecording(_ id: UUID, perform stop: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: KeyComboRecordingSupport.recordingBegan)) { notification in
            if notification.object as? UUID != id { stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in stop() }
    }
}

extension EnvironmentValues {
    @Entry package var keyComboRecording = KeyComboRecordingSupport.missing
}

/// Click, then press a combination with ⌘, ⌃ or ⌥. Esc cancels; with `allowsClearing`, ⌫ switches it off.
/// `recording` reports start and end so the owner can suspend its global shortcuts meanwhile; the app's
/// `keyComboRecording` support suspends every other one and names a combination another tool already uses.
package struct KeyComboRecorder: View {
    /// What the recorder shows: idle or listening, the modifiers held now, and the notice under the button.
    package struct Status: Equatable {
        package var isRecording = false
        package var held: KeyCombo.Modifiers = []
        package var notice: KeyComboRecording.Notice?

        package init(isRecording: Bool = false, held: KeyCombo.Modifiers = [], notice: KeyComboRecording.Notice? = nil) {
            self.isRecording = isRecording
            self.held = held
            self.notice = notice
        }
    }

    @Environment(\.keyComboRecording) private var support
    @State private var recordingID = UUID()
    @Binding var combo: KeyCombo?
    var allowsClearing = false
    /// false for macro steps, which may press plain keys such as ↩ or ⇥.
    var requiresModifier = true
    var recording: (Bool) -> Void = { _ in }
    /// What the button says while nothing is recorded: "Kapalı" where an empty shortcut switches something off.
    var placeholder: LocalizedStringKey = "Kapalı"
    /// What VoiceOver calls the recorder when the button's own text is not enough ("Sola kaydır kısayolu"); the
    /// recorded shortcut then becomes the value, as the title replaces the text that showed it.
    var accessibilityTitle: Text?
    /// Where the notice under the button lines up: trailing in a settings row, leading in a popover that reads
    /// left to right.
    var noticeAlignment: HorizontalAlignment = .trailing
    @State private var monitor: Any?
    @State private var status: Status
    @State private var heldModifiers = HeldModifiers()

    /// `initialStatus` lets previews and image tests show a state that otherwise needs key presses.
    package init(combo: Binding<KeyCombo?>, allowsClearing: Bool = false, requiresModifier: Bool = true,
                 recording: @escaping (Bool) -> Void = { _ in }, placeholder: LocalizedStringKey = "Kapalı", accessibilityTitle: Text? = nil,
                 noticeAlignment: HorizontalAlignment = .trailing, initialStatus: Status = Status()) {
        _combo = combo
        self.allowsClearing = allowsClearing
        self.requiresModifier = requiresModifier
        self.recording = recording
        self.placeholder = placeholder
        self.accessibilityTitle = accessibilityTitle
        self.noticeAlignment = noticeAlignment
        _status = State(initialValue: initialStatus)
    }

    package var body: some View {
        VStack(alignment: noticeAlignment, spacing: PocketSpacing.xs) {
            titled(Button {
                status.isRecording ? stop() : start()
            } label: {
                Group {
                    if status.isRecording {
                        if status.held.isEmpty { Text("Kısayola bas…") }
                        else { Text(verbatim: KeyComboPresentation.symbols(status.held) + "…") }
                    } else if let combo {
                        Text(verbatim: KeyComboPresentation.displayName(combo))
                    } else {
                        Text(placeholder).foregroundStyle(.secondary)
                    }
                }
                .frame(minWidth: 96)
            }
            .help(allowsClearing ? "Yeni kısayolu kaydetmek için tıkla; kapatmak için kayıt sırasında ⌫" : "Yeni kısayolu kaydetmek için tıkla"))
            if let notice = status.notice { KeyComboNoticeView(notice: notice, alignment: noticeAlignment) }
        }
        .onDisappear(perform: stop)
        .stopsRecording(recordingID, perform: stop)
    }

    /// What the button's text says, for when the title replaces it: recording, the shortcut, or none yet.
    private var accessibilityValue: Text {
        if status.isRecording { return Text("Kısayola bas…") }
        return combo.map { Text(verbatim: KeyComboPresentation.displayName($0)) } ?? Text("Kısayol yok")
    }

    @ViewBuilder private func titled(_ button: some View) -> some View {
        if let accessibilityTitle {
            button
                .accessibilityLabel(accessibilityTitle)
                .accessibilityValue(accessibilityValue)
        } else {
            button
        }
    }

    private func start() {
        support.begin(recordingID)
        status = Status(isRecording: true)
        heldModifiers = HeldModifiers()
        recording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            let isKey = event.type == .keyDown
            MainActor.assumeIsolated { isKey ? record(event) : modifiersChanged(event) }
            return isKey ? nil : event
        }
    }

    private static func modifiers(of event: NSEvent) -> KeyCombo.Modifiers {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        var modifiers: KeyCombo.Modifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        return modifiers
    }

    /// Modifier changes pass through; they only update what the button shows.
    private func modifiersChanged(_ event: NSEvent) {
        let missed = heldModifiers.change(to: Self.modifiers(of: event))
        status.held = heldModifiers.current
        if missed, requiresModifier { status.notice = .noKeyArrived }
    }

    /// Every key press is consumed while recording.
    private func record(_ event: NSEvent) {
        heldModifiers.keyArrived()
        let modifiers = Self.modifiers(of: event)
        let clash = requiresModifier ? support.clash(KeyCombo(keyCode: event.keyCode, modifiers: modifiers)) : nil
        let outcome = KeyComboRecording.outcome(keyCode: event.keyCode, modifiers: modifiers, allowsClearing: allowsClearing,
                                                requiresModifier: requiresModifier, current: combo, clash: clash)
        let notice = KeyComboRecording.notice(after: outcome, requiresModifier: requiresModifier)
        switch outcome {
        case .cancel: stop()
        case .clear: finish(with: nil)
        case .accept(let candidate), .acceptUsedBySystem(let candidate): finish(with: candidate)
        case .reject, .taken: break
        }
        status.notice = notice
    }

    /// Ends the recording before saving, so the owner registers the new keys with its shortcuts back in place.
    private func finish(with candidate: KeyCombo?) {
        stop()
        combo = candidate
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard status.isRecording else { return }
        status.isRecording = false
        status.held = []
        support.ended(recordingID)
        recording(false)
    }
}

/// The line under a recorder: why a press was not saved, or that macOS also answers the saved keys.
package struct KeyComboNoticeView: View {
    let notice: KeyComboRecording.Notice
    let alignment: HorizontalAlignment

    package init(notice: KeyComboRecording.Notice, alignment: HorizontalAlignment) {
        self.notice = notice
        self.alignment = alignment
    }

    package var body: some View {
        VStack(alignment: alignment, spacing: PocketSpacing.xs) {
            // The tone is in the symbol: orange caption text is too faint to read on a light surface.
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.xs) {
                Image(systemName: notice == .noKeyArrived ? "info.circle" : PocketTone.warning.symbol)
                    .foregroundStyle(notice == .noKeyArrived ? AnyShapeStyle(.secondary) : AnyShapeStyle(PocketTone.warning.color))
                    .accessibilityHidden(true)
                message
                    .foregroundStyle(notice == .noKeyArrived ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .multilineTextAlignment(alignment == .leading ? .leading : .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            .frame(maxWidth: 240, alignment: Alignment(horizontal: alignment, vertical: .center))
            .accessibilityElement(children: .combine)
            if notice == .usedBySystem {
                Button("Klavye Kısayolları…") { NSWorkspace.shared.open(SystemShortcuts.settingsURL) }
                    .controlSize(.small)
            }
        }
    }

    private var message: Text {
        switch notice {
        case .needsModifier: Text("⌘, ⌃ veya ⌥ içermeli")
        case .unsupportedKey: Text("Bu tuş desteklenmiyor")
        case .taken(let owner): Text("\(owner) için kullanılıyor")
        case .usedBySystem: Text("Kaydedildi; macOS da bu kısayolu kullanıyor.")
        case .noKeyArrived: Text("Tuş gelmedi: bu kısayolu macOS ya da başka bir uygulama kullanıyor olabilir.")
        }
    }
}
