import Foundation
import Network

/// Short, bounded TCP exchanges for the connection diagnosis: whether a host accepts a connection, and one plain
/// request with its answer read until the server closes or `maximumBytes` arrive.
enum PlainTCP {
    static let maximumBytes = 16_384

    /// True when a connection opens within `timeout`. No data is sent.
    static func connects(host: String, port: UInt16, timeout: TimeInterval) async -> Bool {
        await run(host: host, port: port, timeout: timeout) { connection, finish in finish(Data()) } != nil
    }

    /// Sends `request` and returns what came back; nil when nothing did within `timeout`.
    static func exchange(host: String, port: UInt16, request: Data, timeout: TimeInterval) async -> Data? {
        let response = await run(host: host, port: port, timeout: timeout) { connection, finish in
            connection.send(content: request, completion: .contentProcessed { error in
                if error != nil { finish(nil) } else { receive(on: connection, into: Data(), finish: finish) }
            })
        }
        return response?.isEmpty == false ? response : nil
    }

    private static func receive(on connection: NWConnection, into received: Data, finish: @escaping @Sendable (Data?) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: maximumBytes) { data, _, isComplete, error in
            let total = received + (data ?? Data())
            if isComplete || error != nil || total.count >= maximumBytes {
                finish(total)
            } else {
                receive(on: connection, into: total, finish: finish)
            }
        }
    }

    /// Opens a connection, hands it to `ready` once it is up, and returns what `ready` finishes with; the deadline,
    /// a failure or a refused connection finish it with nil. Whichever comes first wins.
    private static func run(host: String, port: UInt16, timeout: TimeInterval,
                            ready: @escaping @Sendable (NWConnection, @escaping @Sendable (Data?) -> Void) -> Void) async -> Data? {
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: .tcp)
        let queue = DispatchQueue(label: "MacPocket.PlainTCP", qos: .utility)
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            let once = FinishOnce(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: ready(connection) { once.finish($0) }
                // `waiting` means no route or a refused connection: an answer, not a reason to keep trying.
                case .waiting, .failed, .cancelled: once.finish(nil)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { once.finish(nil) }
        }
        connection.stateUpdateHandler = nil
        connection.cancel()
        return result
    }
}

// @unchecked Sendable: `continuation` is only touched under `lock`.
private final class FinishOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data?, Never>?

    init(_ continuation: CheckedContinuation<Data?, Never>) { self.continuation = continuation }

    func finish(_ value: Data?) {
        let pending = lock.withLock { () -> CheckedContinuation<Data?, Never>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(returning: value)
    }
}
