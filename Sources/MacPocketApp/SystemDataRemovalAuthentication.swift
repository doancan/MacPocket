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
}
