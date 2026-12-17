#if DEBUG
import Combine
import Foundation

/// Drives the update flow in a development build without clicking, for the end-to-end check against a local,
/// test-signed feed (docs/development/testing.md): with `MACPOCKET_UPDATE_RUNTIME_AUDIT=install` in the
/// environment, the first update the scheduled check finds is installed as if Update had been clicked.
@MainActor
enum UpdateRuntimeAudit {
    static let environmentKey = "MACPOCKET_UPDATE_RUNTIME_AUDIT"
    private static var subscription: AnyCancellable?

    static func attach(to service: UpdateService) {
        guard ProcessInfo.processInfo.environment[environmentKey] == "install" else { return }
        // After the scheduled session ends: Update starts a new check, which can't run inside it.
        subscription = service.$status.combineLatest(service.$canCheck).receive(on: RunLoop.main).sink { status, canCheck in
            MainActor.assumeIsolated {
                guard case .available = status.phase, !status.checking, canCheck else { return }
                // `canCheck` arrives a little after Sparkle's own flag; wait for the next change if it lagged.
                guard service.start(.install) else { return }
                subscription = nil
                UpdateService.logger.notice("Update runtime audit: installing \(status.phase.version ?? "", privacy: .public)")
            }
        }
    }
}
#endif
