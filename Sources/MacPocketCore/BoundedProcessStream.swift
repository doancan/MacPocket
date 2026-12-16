import Darwin
import Foundation

extension BoundedProcess {
    /// How a streamed tool is asked to stop: SIGINT first, the way Ctrl-C in a terminal asks it, so a tool that
    /// started downloads or installers of its own can wind them down; SIGTERM when it has not exited after
    /// `interruptGrace`, and SIGKILL `killGrace` after that.
    public static let defaultInterruptGrace: TimeInterval = 10

    /// Runs a tool like `run`, but hands its output to `onOutput` while it runs, in whole lines, standard output
    /// and standard error together in the order the tool wrote them. The result's `output` holds the last
    /// `outputLimit` bytes of that text (the callback saw all of it); `errorOutput` is empty.
    /// Cancellation and the time limit stop the tool with SIGINT first, then SIGTERM after `interruptGrace`.
    /// - Parameter environment: replaces the inherited environment when given.
    public static func stream(_ path: String, _ arguments: [String], timeout: TimeInterval,
                              environment: [String: String]? = nil,
                              interruptGrace: TimeInterval = defaultInterruptGrace,
                              outputLimit: Int = 1_048_576,
                              onOutput: @escaping @Sendable (String) -> Void) async throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        if let environment { process.environment = environment }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        let reader = LineStreamReader(pipe.fileHandleForReading, limit: outputLimit, onText: onOutput)
        let stopper = InterruptingStop(process: process, grace: interruptGrace)
        let watchdog = Task.detached {
            try await Task.sleep(for: .seconds(timeout))
            stopper.expire()
        }
        defer { watchdog.cancel() }
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = {
                    stopper.markExited()
                    continuation.resume(returning: $0.terminationStatus)
                }
                do {
                    try process.run()
                } catch {
                    try? pipe.fileHandleForWriting.close()
                    continuation.resume(throwing: error)
                }
                // Cancelled before the process existed: the handler below ran too early to reach it.
                stopper.startedRunning()
            }
        } onCancel: {
            stopper.cancel()
        }
        let text = await reader.collect(limit: drainGrace)
        if stopper.wasCancelled { throw Failure.cancelled }
        if stopper.didExpire { throw Failure.timedOut }
        return Result(status: status, output: text, errorOutput: "")
    }

    /// SIGINT to the process and its direct children, as a terminal's Ctrl-C reaches the whole foreground job.
    static func interrupt(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        guard pid > 1 else { return }
        for child in childPIDs(of: pid) { kill(child, SIGINT) }
        kill(pid, SIGINT)
    }
}

/// Stops one streamed process once, whichever comes first: cancellation or the time limit.
private final class InterruptingStop: @unchecked Sendable {
    // Every field is guarded by `lock`; the process is only signalled, which Process allows from any thread.
    private let lock = NSLock()
    private let process: Process
    private let grace: TimeInterval
    private var exited = false
    private var started = false
    private var requested = false
    private var cancelled = false
    private var expired = false

    init(process: Process, grace: TimeInterval) {
        self.process = process
        self.grace = grace
    }

    var wasCancelled: Bool { lock.withLock { cancelled } }
    var didExpire: Bool { lock.withLock { expired } }

    func markExited() { lock.withLock { exited = true } }

    func startedRunning() {
        let stopNow = lock.withLock {
            started = true
            return requested && !exited
        }
        if stopNow { escalate() }
    }

    func cancel() {
        let stopNow = lock.withLock {
            cancelled = true
            return begin()
        }
        if stopNow { escalate() }
    }

    /// The time limit counts only for a tool still running when it passes.
    func expire() {
        let stopNow = lock.withLock {
            guard !exited, !cancelled else { return false }
            expired = true
            return begin()
        }
        if stopNow { escalate() }
    }

    /// True the first time a stop is asked for on a started process; must be called with the lock held.
    private func begin() -> Bool {
        guard !requested else { return false }
        requested = true
        return started && !exited
    }

    /// SIGINT now; SIGTERM (then SIGKILL) after the grace period if the tool is still there. A timer, not a sleep.
    private func escalate() {
        BoundedProcess.interrupt(process)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + grace) { [self] in
            guard !lock.withLock({ exited }) else { return }
            BoundedProcess.stop(process)
        }
    }
}

/// Drains a pipe on a dispatch thread and passes complete lines on as they arrive; a carriage return (a progress
/// line redrawn in place) ends a line too. Keeps the last `limit` bytes for the result.
final class LineStreamReader: @unchecked Sendable {
    /// Text without a line break is passed on once this much has gathered, so one endless line still shows.
    static let maximumPendingBytes = 16_384

    // `tail` and `pending` are guarded by `lock`.
    private let lock = NSLock()
    private var tail = Data()
    private var pending = Data()
    private let limit: Int
    private let onText: @Sendable (String) -> Void
    private let finished = DispatchSemaphore(value: 0)

    init(_ handle: FileHandle, limit: Int, onText: @escaping @Sendable (String) -> Void) {
        self.limit = max(0, limit)
        self.onText = onText
        DispatchQueue.global(qos: .utility).async { [self] in
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                receive(chunk)
            }
            flush()
            finished.signal()
        }
    }

    private func receive(_ chunk: Data) {
        let ready: Data? = lock.withLock {
            tail.append(chunk)
            if tail.count > limit { tail.removeFirst(tail.count - limit) }
            pending.append(chunk)
            let breakIndex = pending.lastIndex { $0 == 0x0A || $0 == 0x0D }
            if let breakIndex {
                let lines = pending.prefix(through: breakIndex)
                pending = Data(pending.suffix(from: breakIndex + 1))
                return Data(lines)
            }
            guard pending.count >= Self.maximumPendingBytes else { return nil }
            defer { pending = Data() }
            return pending
        }
        if let ready { onText(String(decoding: ready, as: UTF8.self)) }
    }

    private func flush() {
        let rest: Data = lock.withLock {
            defer { pending = Data() }
            return pending
        }
        if !rest.isEmpty { onText(String(decoding: rest, as: UTF8.self)) }
    }

    /// Waits for end of file, but at most `limit` seconds; returns the kept tail as text.
    func collect(limit seconds: TimeInterval) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { [self] in
                _ = finished.wait(timeout: .now() + seconds)
                let data = lock.withLock { tail }
                continuation.resume(returning: String(decoding: data, as: UTF8.self))
            }
        }
    }
}
