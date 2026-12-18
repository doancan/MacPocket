import Foundation
import Network

/// What a local listener of no known kind answered to one plain `GET /`: whether a browser has a page to show.
public enum LocalPageProbe: Equatable, Sendable {
    /// An HTML page, even an error page, or a redirect a browser follows.
    case page
    /// No answer in time, not HTTP, or HTTP without a page: an API, an editor's bridge, a database.
    case noPage

    /// Long enough for a local server that is up, short enough that a list of them is not held back.
    public static let timeout: Duration = .milliseconds(300)
    /// The status line and headers fit well within this; the body is never read.
    static let maximumHeadBytes = 8_192

    /// The request: no cookies, credentials or other headers, and `Connection: close` so the server drops it. A GET,
    /// not a HEAD: some servers answer HEAD without a content type, or with an error a browser never sees; the
    /// connection is closed once the headers are in.
    static func request(port: Int) -> Data {
        Data("GET / HTTP/1.1\r\nHost: localhost:\(port)\r\nAccept: text/html\r\nConnection: close\r\n\r\n".utf8)
    }

    /// Classifies the start of an answer: the status line and headers.
    public static func classify(_ head: String) -> LocalPageProbe {
        let lines = head.components(separatedBy: "\r\n")
        let status = lines.first?.split(separator: " ")
        guard let status, status.count >= 2, status[0].hasPrefix("HTTP/"), let code = Int(status[1]) else { return .noPage }
        if (300..<400).contains(code) { return .page }
        let contentType = lines.dropFirst().first { $0.lowercased().hasPrefix("content-type:") }?
            .dropFirst("content-type:".count).trimmingCharacters(in: .whitespaces).lowercased()
        return contentType?.hasPrefix("text/html") == true ? .page : .noPage
    }

    /// Sends `GET /` to `localhost:port` and waits at most `timeout` for the headers.
    public static func probe(port: Int, timeout: Duration = timeout) async -> LocalPageProbe {
        guard let endpointPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)), port > 0 else { return .noPage }
        let connection = NWConnection(host: "localhost", port: endpointPort, using: .tcp)
        let exchange = ProbeExchange(connection: connection)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                exchange.start(request: request(port: port), timeout: timeout) { continuation.resume(returning: $0) }
            }
        } onCancel: {
            exchange.finish(.noPage)
        }
    }
}

/// Answers already given, so each listening process is asked once while it runs.
public actor LocalPageProbeMemory {
    public struct Key: Hashable, Sendable {
        let stamp: ProcessStamp
        let port: Int
    }

    public static let shared = LocalPageProbeMemory()
    /// Old processes pile up as servers restart; past this many answers they are dropped and asked again.
    static let limit = 500
    private var answers: [Key: LocalPageProbe] = [:]

    public init() {}

    func answer(for key: Key) -> LocalPageProbe? { answers[key] }

    func remember(_ answer: LocalPageProbe, for key: Key) {
        if answers.count >= Self.limit { answers.removeAll() }
        answers[key] = answer
    }
}

/// One probe's connection; whichever of the answer, a failure, the deadline or cancellation comes first ends it,
/// once.
// @unchecked Sendable: `completion` is only touched under `lock`, `received` only on `queue`, and NWConnection is
// safe to use from any thread.
private final class ProbeExchange: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "LocalPageProbe")
    private let lock = NSLock()
    private var completion: ((LocalPageProbe) -> Void)?
    private var received = Data()

    init(connection: NWConnection) { self.connection = connection }

    func start(request: Data, timeout: Duration, completion: @escaping (LocalPageProbe) -> Void) {
        lock.withLock { self.completion = completion }
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                connection.send(content: request, completion: .contentProcessed { [weak self] error in
                    if error != nil { self?.finish(.noPage) } else { self?.receive() }
                })
            case .failed, .waiting, .cancelled:
                finish(.noPage)
            default:
                break
            }
        }
        connection.start(queue: queue)
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.finish(.noPage) }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: LocalPageProbe.maximumHeadBytes) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data { received.append(data) }
            let text = String(decoding: received, as: UTF8.self)
            if let end = text.range(of: "\r\n\r\n") {
                finish(LocalPageProbe.classify(String(text[..<end.lowerBound])))
            } else if isComplete || error != nil || received.count >= LocalPageProbe.maximumHeadBytes {
                finish(received.isEmpty ? .noPage : LocalPageProbe.classify(text))
            } else {
                receive()
            }
        }
    }

    func finish(_ result: LocalPageProbe) {
        let completion = lock.withLock { () -> ((LocalPageProbe) -> Void)? in
            defer { self.completion = nil }
            return self.completion
        }
        guard let completion else { return }
        connection.cancel()
        completion(result)
    }
}
