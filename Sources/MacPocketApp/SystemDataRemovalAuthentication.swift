import Foundation
import LocalAuthentication

/// How the optional identity check before a confirmed removal ended.
enum RemovalAuthentication: Equatable, Sendable {
    case approved
    /// The person dismissed the prompt; that is a choice, not an error.
    case cancelled
    case failed
    /// This Mac has no login password, so there is nothing to check against. Deleting must not be blocked by
    /// that; any other reason the check can't run (a remote or locked session) counts as a failure.
    case unavailable

    /// Touch ID, Apple Watch or the login password. `reason` completes "MacPocket wants to …" in the system prompt.
    static func ask(reason: String) async -> RemovalAuthentication {
        let context = LAContext()
        var unavailableReason: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &unavailableReason) else {
            return unavailableReason?.code == LAError.passcodeNotSet.rawValue ? .unavailable : .failed
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) ? .approved : .failed
        } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
            return .cancelled
        } catch {
            return .failed
        }
    }

    /// The preference behind the optional identity check; Disk Temizleyici and Alan Haritası share it.
    static let requiredKey = "MacPocket.systemData.confirmDeleteWithAuthentication"

    /// What a confirmed removal does next after the optional identity check.
    enum Gate: Equatable, Sendable {
        case proceed
        /// The prompt was dismissed: nothing is removed and nothing is reported.
        case cancelled
        /// The check failed: nothing is removed, and this says so.
        case denied(String)
    }

    static func isRequired(defaults: UserDefaults) -> Bool { defaults.bool(forKey: requiredKey) }

    /// Asks only when the preference is on. A failed or dismissed check never lets the removal through; a Mac
    /// without a login password has nothing to check against and proceeds.
    @MainActor static func gate(defaults: UserDefaults, reason: String, ask: (String) async -> RemovalAuthentication) async -> Gate {
        guard isRequired(defaults: defaults) else { return .proceed }
        switch await ask(reason) {
        case .approved, .unavailable: return .proceed
        case .cancelled: return .cancelled
        case .failed: return .denied(String(localized: "Kimlik doğrulanamadı; hiçbir şey silinmedi."))
        }
    }
}
