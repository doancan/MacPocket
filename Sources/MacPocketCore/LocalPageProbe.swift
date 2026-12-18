import Foundation
import Network

/// What a local listener of no known kind answered to one plain `GET /`: whether a browser has a page to show.
public enum LocalPageProbe: Equatable, Sendable {
    /// An HTML page, even an error page, or a redirect a browser follows.
    case page
    /// Not HTTP, or HTTP without a page: an API, an editor's bridge, a database.
    case noPage
    /// Nothing came back in time: a server may be busy with its first request, so this says nothing about it and
    /// is not remembered.
    case noAnswer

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
        return await withCheckedContinuation { continuation in
            ProbeExchange(connection: connection, once: ResumeOnce(continuation)).start(request: request(port: port), timeout: timeout)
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

/// One probe's connection; whichever of the answer, a failure or the deadline comes first ends it, once.
// @unchecked Sendable: `received` is only touched on `queue`; NWConnection and ResumeOnce are safe from any thread.
private final class ProbeExchange: @unchecked Sendable {
    private let connection: NWConnection
    private let once: ResumeOnce<LocalPageProbe>
    private let queue = DispatchQueue(label: "LocalPageProbe")
    private var received = Data()

    init(connection: NWConnection, once: ResumeOnce<LocalPageProbe>) {
        self.connection = connection
        self.once = once
    }

    func start(request: Data, timeout: Duration) {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready:
                connection.send(content: request, completion: .contentProcessed { [self] error in
                    if error != nil { finish(.noPage) } else { receive() }
                })
            // Refused or unreachable: an answer, not a reason to wait.
            case .failed, .waiting:
                finish(.noPage)
            default:
                break
            }
        }
        connection.start(queue: queue)
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        queue.asyncAfter(deadline: .now() + seconds) { [self] in finish(.noAnswer) }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: LocalPageProbe.maximumHeadBytes) { [self] data, _, isComplete, error in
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

    private func finish(_ result: LocalPageProbe) {
        connection.stateUpdateHandler = nil
        connection.cancel()
        once.resume(result)
    }
}
