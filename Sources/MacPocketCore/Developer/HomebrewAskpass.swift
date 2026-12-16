import CoreFoundation
import Foundation

/// The administrator password for a brew step the person started, asked in MacPocket.
///
/// brew runs `sudo -A` when `SUDO_ASKPASS` is set, and sudo then runs that program with its prompt as the only
/// argument and reads the password from its output. MacPocket sets it to its own executable together with a random
/// run identifier. Started that way, the executable only forwards the request to the running app and prints the
/// answer (`HomebrewAskpassEntry`); the app asks only for a run it started and still runs, so nothing else can use
/// the prompt to collect a password. Unattended updates never get these variables.
public enum HomebrewAskpass {
    /// `HOMEBREW_`: `bin/brew` passes no other variables on. No "token", "key", "auth" or "password" in the name:
    /// brew hides such variables while it evaluates formulae and casks.
    public static let runVariable = "HOMEBREW_MACPOCKET_PROMPT_RUN"
    public static let helperVariable = "SUDO_ASKPASS"
    /// How long the helper waits for the person to answer before sudo is told there is no password.
    public static let answerTimeout: TimeInterval = 10 * 60
    static let maximumMessageBytes = 16 * 1024

    /// What a user-started change adds to brew's environment.
    public static func environment(helper: String, run: String) -> [String: String] {
        [helperVariable: helper, runVariable: run]
    }

    /// A new run identifier: 32 random bytes from the system's cryptographic generator, as hex.
    public static func newRun() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<4).map { _ in String(format: "%016llx", generator.next() as UInt64) }.joined()
    }

    /// The request this process was started for, when sudo started it as the helper; nil for any other launch.
    public static func request(arguments: [String], environment: [String: String]) -> Request? {
        guard let run = environment[runVariable] else { return nil }
        return Request(run: run, prompt: arguments.dropFirst().first ?? "")
    }

    public static func portName(bundleIdentifier: String) -> String {
        "\(bundleIdentifier).homebrew-askpass.\(getuid())"
    }

    public struct Request: Codable, Equatable, Sendable {
        public let run: String
        /// What sudo passed (`Password:` by default); shown nowhere, kept for the log of a failed request.
        public let prompt: String

        public init(run: String, prompt: String) {
            self.run = run
            self.prompt = prompt
        }

        /// A run identifier MacPocket made: anything else is refused before it reaches the app.
        public var isWellFormed: Bool {
            run.count == 64 && run.allSatisfy(\.isHexDigit) && prompt.utf8.count <= 512
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        /// Nil when the person cancelled or the run is not one MacPocket is running.
        public let password: String?

        public init(password: String?) { self.password = password }
    }

    public enum TransportError: Error, Equatable { case notRunning, timedOut, unavailable, invalid }

    /// Sends a request to the running app and waits for the answer.
    public static func send(_ request: Request, portName: String, timeout: TimeInterval = answerTimeout) throws(TransportError) -> String? {
        guard request.isWellFormed, let data = try? JSONEncoder().encode(request), data.count <= maximumMessageBytes else { throw .invalid }
        guard let remote = CFMessagePortCreateRemote(nil, portName as CFString) else { throw .notRunning }
        var received: Unmanaged<CFData>?
        let result = CFMessagePortSendRequest(remote, 1, data as CFData, 5, timeout, CFRunLoopMode.defaultMode.rawValue, &received)
        let response = received?.takeRetainedValue() as Data?
        guard result == kCFMessagePortSuccess else {
            throw result == kCFMessagePortSendTimeout || result == kCFMessagePortReceiveTimeout ? .timedOut : .unavailable
        }
        guard let response, response.count <= maximumMessageBytes,
              let reply = try? JSONDecoder().decode(Reply.self, from: response) else { throw .invalid }
        return reply.password
    }
}

/// The app's end of `HomebrewAskpass.send`. The callback waits on a private queue, so the main actor stays free to
/// show the prompt.
public final class HomebrewAskpassListener {
    private var port: CFMessagePort?

    private final class Handler: @unchecked Sendable {
        let answer: @Sendable (HomebrewAskpass.Request) async -> String?
        init(_ answer: @escaping @Sendable (HomebrewAskpass.Request) async -> String?) { self.answer = answer }
    }

    /// Hands one answer from the async handler to the waiting port callback.
    private final class ReplyBox: @unchecked Sendable {
        let ready = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var value: String?
        func set(_ value: String?) { lock.withLock { self.value = value }; ready.signal() }
        /// Hands the value over once and forgets it.
        func take() -> String? { lock.withLock { defer { value = nil }; return value } }
    }

    public init(portName: String, answer: @escaping @Sendable (HomebrewAskpass.Request) async -> String?) throws(HomebrewAskpass.TransportError) {
        let handler = Handler(answer)
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
            retain: { raw in raw.map { UnsafeRawPointer(Unmanaged<Handler>.fromOpaque($0).retain().toOpaque()) } },
            release: { raw in if let raw { Unmanaged<Handler>.fromOpaque(raw).release() } }, copyDescription: nil)
        var shouldFree = DarwinBoolean(false)
        guard let local = CFMessagePortCreateLocal(nil, portName as CFString, Self.receive, &context, &shouldFree),
              !shouldFree.boolValue else { throw .unavailable }
        port = local
        CFMessagePortSetDispatchQueue(local, DispatchQueue(label: portName, qos: .userInitiated))
    }

    public func stop() {
        if let port { CFMessagePortInvalidate(port) }
        port = nil
    }

    deinit { if let port { CFMessagePortInvalidate(port) } }

    private static let receive: CFMessagePortCallBack = { _, messageID, data, context in
        var password: String?
        if messageID == 1, let data, CFDataGetLength(data) <= HomebrewAskpass.maximumMessageBytes,
           let request = try? JSONDecoder().decode(HomebrewAskpass.Request.self, from: data as Data), request.isWellFormed, let context {
            let handler = Unmanaged<Handler>.fromOpaque(context).takeUnretainedValue()
            let box = ReplyBox()
            Task { box.set(await handler.answer(request)) }
            if box.ready.wait(timeout: .now() + HomebrewAskpass.answerTimeout) == .success { password = box.take() }
        }
        guard let reply = try? JSONEncoder().encode(HomebrewAskpass.Reply(password: password)) else { return nil }
        return Unmanaged.passRetained(reply as CFData)
    }
}
