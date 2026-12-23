import MacPocketCore

/// Sends DDC values to monitors at the pace a monitor can follow while a slider is dragged or a key is held.
///
/// Each control of a monitor keeps only its latest value, so a drag is followed on the way and always ends on its
/// last value, and one control never replaces another's. One write to a monitor ends before the next starts, with a
/// pause in between. A monitor that is waking up refuses writes for some seconds, so a failed one is tried again a few
/// times, unless a newer value came or it was cancelled.
@MainActor
final class MonitorWriter {
    /// Whether the monitor took the value.
    typealias Send = @MainActor (VCPCode, UInt16) async -> Bool

    private struct Write {
        let code: VCPCode
        let value: UInt16
        let send: Send
        let id: Int
        var failures = 0
    }

    private static let interval = Duration.milliseconds(40)
    /// The waits before a failed write is tried again.
    static let retryDelays = [Duration.seconds(1), .seconds(3), .seconds(9)]

    /// Values not sent yet, in sending order, by the monitor's registry entry: a display ID can be reused by another
    /// monitor, a registry entry cannot.
    private var pending: [UInt64: [Write]] = [:]
    /// Monitors with a running `drain`.
    private var draining: Set<UInt64> = []
    /// The newest write of each control that is neither done, given up nor cancelled.
    private var newest: [UInt64: [VCPCode: Int]] = [:]
    private var lastID = 0
    private let pause: @MainActor () async -> Void
    private let waitToRetry: @MainActor (Duration) async -> Void

    /// `pause` is the wait after each write, `waitToRetry` the one before a failed write is tried again; tests pass
    /// their own.
    init(pause: @escaping @MainActor () async -> Void = { try? await Task.sleep(for: MonitorWriter.interval) },
         waitToRetry: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.pause = pause
        self.waitToRetry = waitToRetry
    }

    /// Values that wait to be sent.
    var pendingCount: Int { pending.values.reduce(0) { $0 + $1.count } }

    func write(_ code: VCPCode, value: UInt16, to monitor: UInt64, send: @escaping Send) {
        lastID += 1
        newest[monitor, default: [:]][code] = lastID
        enqueue(Write(code: code, value: value, send: send, id: lastID), to: monitor)
    }

    private func enqueue(_ write: Write, to monitor: UInt64) {
        var writes = pending[monitor] ?? []
        if let index = writes.firstIndex(where: { $0.code == write.code }) { writes[index] = write } else { writes.append(write) }
        pending[monitor] = writes
        guard draining.insert(monitor).inserted else { return }
        Task { await drain(monitor) }
    }

    /// Drops the values that wait for `monitor`, or only the one of `code`. A write already on its way still ends.
    func cancel(_ monitor: UInt64, _ code: VCPCode? = nil) {
        guard let code else {
            pending[monitor] = nil
            newest[monitor] = nil
            return
        }
        newest[monitor]?[code] = nil
        pending[monitor]?.removeAll { $0.code == code }
    }

    private func drain(_ monitor: UInt64) async {
        while let write = takeNext(monitor) {
            if await write.send(write.code, write.value) { forget(write, to: monitor) } else { retry(write, to: monitor) }
            await pause()
        }
        draining.remove(monitor)
    }

    private func forget(_ write: Write, to monitor: UInt64) {
        if newest[monitor]?[write.code] == write.id { newest[monitor]?[write.code] = nil }
    }

    private func retry(_ write: Write, to monitor: UInt64) {
        guard write.failures < Self.retryDelays.count else { return forget(write, to: monitor) }
        guard newest[monitor]?[write.code] == write.id else { return }
        var next = write
        next.failures += 1
        let delay = Self.retryDelays[write.failures]
        Task {
            await waitToRetry(delay)
            guard newest[monitor]?[write.code] == write.id else { return }
            enqueue(next, to: monitor)
        }
    }

    private func takeNext(_ monitor: UInt64) -> Write? {
        guard var writes = pending[monitor], !writes.isEmpty else { pending[monitor] = nil; return nil }
        let next = writes.removeFirst()
        pending[monitor] = writes
        return next
    }
}
