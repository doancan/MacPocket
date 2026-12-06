import Darwin
import Dispatch

/// Runs a handler on the main queue when one of the given signals arrives, in place of the default action that
/// would end the process at once. The handler decides what happens next (usually cleanup, then `endProcess`).
///
/// The signal gets a do-nothing handler rather than `SIG_IGN`: an ignored signal stays ignored in every process
/// started afterwards (exec keeps it), so tools MacPocket runs would no longer stop on SIGTERM, which is how
/// `BoundedProcess` ends them. A caught signal goes back to its default action in the new program.
/// The handler runs on the main queue, so while the main thread hangs a signal does nothing and only SIGKILL ends MacPocket.
@MainActor
public final class TerminationSignalWatch {
    private let signals: [Int32]
    private var sources: [DispatchSourceSignal] = []

    public var isActive: Bool { !sources.isEmpty }

    public init(signals: [Int32], handler: @escaping @MainActor (Int32) -> Void) {
        self.signals = signals
        sources = signals.map { number in
            // The dispatch source sees the signal through kqueue; the process-level handler only has to keep the
            // default action from running.
            signal(number, Self.doNothing)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { handler(number) } }
            source.resume()
            return source
        }
    }

    /// Stops watching and gives the signals back their default action.
    public func cancel() {
        sources.forEach { $0.cancel() }
        sources = []
        for number in signals { signal(number, SIG_DFL) }
    }

    /// Ends the process the way `number` would have: default action back, then the signal again.
    public static func endProcess(with number: Int32) {
        signal(number, SIG_DFL)
        kill(getpid(), number)
    }

    private static let doNothing: @convention(c) (Int32) -> Void = { _ in }
}
