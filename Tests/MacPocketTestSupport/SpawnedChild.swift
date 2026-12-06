import Darwin
import Foundation
import Synchronization

/// A child process for async tests. `Process.waitUntilExit` spins the run loop of the thread that launched the
/// child; an async test may have moved to another thread since, and then it waits forever. The termination handler
/// runs on Foundation's own queue, so the exit is taken from there and waited for with a deadline.
public final class SpawnedChild: @unchecked Sendable {   // the Process is touched only in init
    public struct Exit: Equatable, Sendable {
        public let reason: Process.TerminationReason
        public let status: Int32

        public init(reason: Process.TerminationReason, status: Int32) {
            self.reason = reason
            self.status = status
        }
    }

    public let processIdentifier: Int32
    private let process: Process
    private let recorded: Recorded

    private final class Recorded: Sendable {
        let exit = Mutex<Exit?>(nil)
    }

    /// Output goes nowhere; `input` keeps a reader such as `script` from seeing the end of its input.
    public init(_ executable: String, _ arguments: [String], input: Pipe? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let input { process.standardInput = input }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let recorded = Recorded()
        self.recorded = recorded
        process.terminationHandler = { finished in
            recorded.exit.withLock { $0 = Exit(reason: finished.terminationReason, status: finished.terminationStatus) }
        }
        try process.run()
        self.process = process
        processIdentifier = process.processIdentifier
    }

    /// Nil while it runs.
    public var exit: Exit? { recorded.exit.withLock { $0 } }

    /// The exit, or nil when it did not come within `limit`.
    public func waitForExit(within limit: Duration = .seconds(10)) async -> Exit? {
        let clock = ContinuousClock()
        let deadline = clock.now + limit
        while clock.now < deadline {
            if let exit { return exit }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return exit
    }

    /// Kills it while it is still this test's child; once it has exited its PID may belong to someone else.
    public func killIfRunning() {
        guard exit == nil else { return }
        Darwin.kill(processIdentifier, SIGKILL)
    }
}
