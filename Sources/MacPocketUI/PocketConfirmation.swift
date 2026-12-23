import SwiftUI

/// Confirmations the user can turn off with "Don't ask again". The user already chose the action with its button;
/// once they tick the box, that button acts at once. Settings › General shows them all again.
///
/// Stored in `UserDefaults` (one Boolean per confirmation), so the choice survives relaunches.
package enum PocketConfirmation: String, CaseIterable {
    case removeApplications, removeApplicationItems, deleteInstallers, deleteLeftovers, clearShelf, clearOutageHistory, clearClipboard
    case changeStartupItems, removeStartupItems
    case sleepMac, ejectDisks
    case stopForgottenProcess, clearForgottenHistory
    case stopLocalServer
    case changeContainers
    case resetVolumeMixer

    package var storageKey: String { "MacPocket.confirmation.skip." + rawValue }

    package var isSkipped: Bool { isSkipped(in: .standard) }

    package func isSkipped(in defaults: UserDefaults) -> Bool { defaults.bool(forKey: storageKey) }

    package func skip(in defaults: UserDefaults) { defaults.set(true, forKey: storageKey) }

    package static var anySkipped: Bool { anySkipped(in: .standard) }

    package static func anySkipped(in defaults: UserDefaults) -> Bool { allCases.contains { $0.isSkipped(in: defaults) } }

    package static func resetAll(in defaults: UserDefaults = .standard) {
        for confirmation in allCases { defaults.removeObject(forKey: confirmation.storageKey) }
    }
}

extension View {
    /// A confirmation alert with the system "Don't ask again" checkbox, remembered for `confirmation`.
    /// The alert lives on its own background view so the checkbox applies to this alert only, not to every
    /// dialog the view presents.
    package func pocketConfirmation<Actions: View, Message: View>(
        _ title: Text, isPresented: Binding<Bool>, skip confirmation: PocketConfirmation,
        @ViewBuilder actions: @escaping () -> Actions, @ViewBuilder message: @escaping () -> Message
    ) -> some View {
        background {
            PocketConfirmationHost(title: title, isPresented: isPresented, confirmation: confirmation, actions: actions, message: message)
        }
    }
}

private struct PocketConfirmationHost<Actions: View, Message: View>: View {
    let title: Text
    @Binding var isPresented: Bool
    let actions: () -> Actions
    let message: () -> Message
    @AppStorage private var skipped: Bool

    init(title: Text, isPresented: Binding<Bool>, confirmation: PocketConfirmation,
         actions: @escaping () -> Actions, message: @escaping () -> Message) {
        self.title = title
        _isPresented = isPresented
        self.actions = actions
        self.message = message
        _skipped = AppStorage(wrappedValue: false, confirmation.storageKey)
    }

    var body: some View {
        Color.clear
            .alert(title, isPresented: $isPresented, actions: actions, message: message)
            .dialogSuppressionToggle(isSuppressed: $skipped)
            .accessibilityHidden(true)
    }
}
