import MacPocketCore

/// Sends DDC values to monitors at the pace a monitor can follow while a slider is dragged or a key is held.
///
/// Each control of a monitor keeps only its latest value, so a drag is followed on the way and always ends on its
/// last value, and one control never replaces another's. One write to a monitor ends before the next starts, with a
/// pause in between. A failed write is not repeated here: `DDCChannel` has already tried it more than once.
@MainActor
final class MonitorWriter {
    typealias Send = @MainActor (VCPCode, UInt16) async -> Void

    private struct Write {
        let code: VCPCode
        let value: UInt16
        let send: Send
    }

    private static let interval = Duration.milliseconds(40)

    /// Values not sent yet, in sending order, by the monitor's registry entry: a display ID can be reused by another
    /// monitor, a registry entry cannot.
    private var pending: [UInt64: [Write]] = [:]
    /// Monitors with a running `drain`.
    private var draining: Set<UInt64> = []
    private let pause: @MainActor () async -> Void

    /// `pause` is the wait after each write; tests pass their own.
    init(pause: @escaping @MainActor () async -> Void = { try? await Task.sleep(for: MonitorWriter.interval) }) {
        self.pause = pause
    }

    /// Values that wait to be sent.
    var pendingCount: Int { pending.values.reduce(0) { $0 + $1.count } }

    func write(_ code: VCPCode, value: UInt16, to monitor: UInt64, send: @escaping Send) {
        let write = Write(code: code, value: value, send: send)
        var writes = pending[monitor] ?? []
        if let index = writes.firstIndex(where: { $0.code == code }) { writes[index] = write } else { writes.append(write) }
        pending[monitor] = writes
        guard draining.insert(monitor).inserted else { return }
        Task { await drain(monitor) }
    }

    /// Drops the values that wait for `monitor`, or only the one of `code`. A write already on its way still ends.
    func cancel(_ monitor: UInt64, _ code: VCPCode? = nil) {
        guard let code else { pending[monitor] = nil; return }
        pending[monitor]?.removeAll { $0.code == code }
    }

    private func drain(_ monitor: UInt64) async {
        while let write = takeNext(monitor) {
            await write.send(write.code, write.value)
            await pause()
        }
        draining.remove(monitor)
    }

    private func takeNext(_ monitor: UInt64) -> Write? {
        guard var writes = pending[monitor], !writes.isEmpty else { pending[monitor] = nil; return nil }
        let next = writes.removeFirst()
        pending[monitor] = writes
        return next
    }
}
