import AppKit
import MacPocketCore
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
        return (combo.modifiers.contains(.control) ? "⌃" : "") + (combo.modifiers.contains(.option) ? "⌥" : "")
            + (combo.modifiers.contains(.shift) ? "⇧" : "") + (combo.modifiers.contains(.command) ? "⌘" : "") + key
    }
}

/// What one key press does to a recording, kept apart from the view so it can be tested.
package enum KeyComboRecording {
    package enum Outcome: Equatable {
        case cancel
        case clear
        case accept(KeyCombo)
        case reject
    }

    package static func outcome(keyCode: UInt16, modifiers: KeyCombo.Modifiers, allowsClearing: Bool, requiresModifier: Bool) -> Outcome {
        if keyCode == 53 { return .cancel }
        if allowsClearing, keyCode == 51, modifiers.isEmpty { return .clear }
        let candidate = KeyCombo(keyCode: keyCode, modifiers: modifiers)
        return (requiresModifier ? candidate.isValidGlobalShortcut : SwitcherKeys.isSupported(keyCode)) ? .accept(candidate) : .reject
    }

    /// The warning belongs to the last press only: a saved or cancelled recording leaves none behind.
    package static func showsWarning(after outcome: Outcome) -> Bool { outcome == .reject }
}

/// Click, then press a combination with ⌘, ⌃ or ⌥. Esc cancels; with `allowsClearing`, ⌫ switches it off.
/// `recording` reports start and end so the owner can suspend its global shortcuts meanwhile.
package struct KeyComboRecorder: View {
    private static let recordingBegan = Notification.Name("MacPocket.keyComboRecordingBegan")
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
    @State private var monitor: Any?
    @State private var isRecording = false
    @State private var rejected = false

    package init(combo: Binding<KeyCombo?>, allowsClearing: Bool = false, requiresModifier: Bool = true,
                 recording: @escaping (Bool) -> Void = { _ in }, placeholder: LocalizedStringKey = "Kapalı", accessibilityTitle: Text? = nil) {
        _combo = combo
        self.allowsClearing = allowsClearing
        self.requiresModifier = requiresModifier
        self.recording = recording
        self.placeholder = placeholder
        self.accessibilityTitle = accessibilityTitle
    }

    package var body: some View {
        HStack(spacing: PocketSpacing.s) {
            titled(Button {
                isRecording ? stop() : start()
            } label: {
                Group {
                    if isRecording {
                        Text("Kısayola bas…")
                    } else if let combo {
                        Text(verbatim: KeyComboPresentation.displayName(combo))
                    } else {
                        Text(placeholder).foregroundStyle(.secondary)
                    }
                }
                .frame(minWidth: 96)
            }
            .help(allowsClearing ? "Yeni kısayolu kaydetmek için tıkla; kapatmak için kayıt sırasında ⌫" : "Yeni kısayolu kaydetmek için tıkla"))
            if rejected {
                Text(requiresModifier ? "⌘, ⌃ veya ⌥ içermeli" : "Bu tuş desteklenmiyor").font(.caption).foregroundStyle(.orange)
            }
        }
        .onDisappear(perform: stop)
        .onReceive(NotificationCenter.default.publisher(for: Self.recordingBegan)) { notification in
            if notification.object as? UUID != recordingID { stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in stop() }
    }

    /// What the button's text says, for when the title replaces it: recording, the shortcut, or none yet.
    private var accessibilityValue: Text {
        if isRecording { return Text("Kısayola bas…") }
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
        NotificationCenter.default.post(name: Self.recordingBegan, object: recordingID)
        rejected = false
        isRecording = true
        recording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { record(event) }
            return nil
        }
    }

    /// Every key press is consumed while recording.
    private func record(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        var modifiers: KeyCombo.Modifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        let outcome = KeyComboRecording.outcome(keyCode: event.keyCode, modifiers: modifiers, allowsClearing: allowsClearing, requiresModifier: requiresModifier)
        rejected = KeyComboRecording.showsWarning(after: outcome)
        switch outcome {
        case .cancel: stop()
        case .clear:
            combo = nil
            stop()
        case .accept(let candidate):
            combo = candidate
            stop()
        case .reject: break
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if isRecording {
            isRecording = false
            recording(false)
        }
    }
}
