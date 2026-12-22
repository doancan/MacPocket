import Dispatch
import Foundation
import MacPocketCore

/// Watching a process end, as the things that wait for one need it ("Notify When Finished", "Keep Awake Until It
/// Ends"). A seam so the waiters can be tested without a real process.
@MainActor
package protocol ProcessExitObserving: AnyObject {
    func isRunning(_ identity: ProcessIdentity) -> Bool
    func isObserving(_ identity: ProcessIdentity) -> Bool
    /// Calls `onExit` once, on the main actor, when the process ends. False when it is already gone or its PID now
    /// belongs to another process: nothing is armed then and `onExit` never runs. Observing the same process again
    /// replaces the earlier callback.
    func observe(_ identity: ProcessIdentity, onExit: @escaping @MainActor () -> Void) -> Bool
    func cancel(_ identity: ProcessIdentity)
}

/// A kernel process-exit event per process, so waiting costs nothing.
@MainActor
package final class ProcessExitObserver: ProcessExitObserving {
    private var sources: [ProcessIdentity: DispatchSourceProcess] = [:]
    private let running: (ProcessIdentity) -> Bool

    package init(isRunning: @escaping (ProcessIdentity) -> Bool = ProcessMonitor.isRunning) {
        running = isRunning
    }

    package func isRunning(_ identity: ProcessIdentity) -> Bool { running(identity) }

    package func isObserving(_ identity: ProcessIdentity) -> Bool { sources[identity] != nil }

    package func observe(_ identity: ProcessIdentity, onExit: @escaping @MainActor () -> Void) -> Bool {
        cancel(identity)
        let source = DispatchSource.makeProcessSource(identifier: identity.pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.sources.removeValue(forKey: identity) != nil else { return }
                source.cancel()
                onExit()
            }
        }
        sources[identity] = source
        source.resume()
        // Checked after arming, so an exit in between is not missed, and a PID that changed hands is not watched.
        guard running(identity) else {
            cancel(identity)
            return false
        }
        return true
    }

    package func cancel(_ identity: ProcessIdentity) {
        sources.removeValue(forKey: identity)?.cancel()
    }
}
