import Darwin
import Foundation

/// One measured hop: round trip and packet loss. Unreachable when nothing came back.
public struct ConnectionProbe: Sendable, Equatable {
    /// Average round trip; nil when no reply arrived.
    public var milliseconds: Double?
    /// 0…1.
    public var loss: Double

    public var reachable: Bool { milliseconds != nil }

    public init(milliseconds: Double?, loss: Double) {
        self.milliseconds = milliseconds
        self.loss = min(1, max(0, loss))
    }

    public static let unreachable = ConnectionProbe(milliseconds: nil, loss: 1)

    /// Reads `ping -q` statistics: "3 packets transmitted, 2 packets received, 33.3% packet loss" and
    /// "round-trip min/avg/max/stddev = 14.1/15.6/17.1/1.5 ms".
    public static func parsePing(_ output: String) -> ConnectionProbe {
        var loss = 1.0
        if let range = output.range(of: #"([0-9]+(?:\.[0-9]+)?)% packet loss"#, options: .regularExpression) {
            let percent = output[range].prefix { $0.isNumber || $0 == "." }
            loss = (Double(percent) ?? 100) / 100
        }
        let values: [Double] = output.split(separator: "\n")
            .first { $0.contains("round-trip") || $0.contains("rtt") }
            .flatMap { $0.split(separator: "=").last?.trimmingCharacters(in: .whitespaces).split(separator: "/") }
            .map { $0.prefix(3).compactMap { Double($0.trimmingCharacters(in: .letters.union(.whitespaces))) } } ?? []
        guard values.count == 3, loss < 1 else { return .unreachable }
        let (minimum, average, maximum) = (values[0], values[1], values[2])
        // ping prints min/avg/max, not the median. With exactly three replies the median is what remains of
        // the sum after the extremes, which keeps one delayed echo from turning a fast link "slow".
        let received = output.range(of: #"([0-9]+) packets received"#, options: .regularExpression)
            .flatMap { Int(output[$0].prefix { $0.isNumber }) }
        let typical = received == 3 ? max(minimum, min(maximum, 3 * average - minimum - maximum)) : average
        return ConnectionProbe(milliseconds: typical, loss: loss)
    }
}

/// What fetching Apple's connectivity check page over plain HTTP showed.
public enum WebCheck: Sendable, Equatable {
    /// The page came back as published: the web is reachable without signing in.
    case open
    /// Something else answered in its place, as a hotel or airport network does until you sign in; the address it
    /// sent the request to, when it named a web one.
    case signInRequired(URL?)
    /// No usable answer; says nothing on its own.
    case noAnswer
    case notChecked

    /// Reads a response: status line, headers and the start of the body.
    public static func classify(_ response: String) -> WebCheck {
        let parts = response.components(separatedBy: "\r\n\r\n")
        let lines = parts[0].components(separatedBy: "\r\n")
        let status = lines.first?.split(separator: " ")
        guard let status, status.count >= 2, status[0].hasPrefix("HTTP/"), let code = Int(status[1]) else { return .noAnswer }
        if (300..<400).contains(code) {
            let location = lines.dropFirst().first { $0.lowercased().hasPrefix("location:") }
                .map { $0.dropFirst("location:".count).trimmingCharacters(in: .whitespaces) }
            let url = location.flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
            return .signInRequired(url)
        }
        guard code == 200 else { return .noAnswer }
        let body = parts.dropFirst().joined(separator: "\r\n\r\n")
        return body.contains("<TITLE>Success</TITLE>") ? .open : .signInRequired(nil)
    }
}

/// Everything the diagnosis looks at, measured in one pass.
public struct ConnectionMeasurement: Sendable, Equatable {
    /// macOS has an active network interface (Wi-Fi joined or a cable with a link).
    public var hasLink: Bool
    public var gateway: String?
    /// The router; nil when no default gateway is known.
    public var router: ConnectionProbe?
    /// A public resolver by IP address, so name resolution plays no part.
    public var internet: ConnectionProbe
    /// The system resolver answering a lookup.
    public var dns: ConnectionProbe
    public var wifiRSSI: Int?
    /// The web, fetched over plain HTTP the way a sign-in network intercepts it.
    public var web: WebCheck = .notChecked
    /// A second public provider answered on TCP 443; nil when it was not tried (the first one answered).
    public var secondProviderReached: Bool?
    /// The resolver returned an address for a name that does not exist.
    public var dnsAnswersMadeUpNames = false

    public init(hasLink: Bool, gateway: String?, router: ConnectionProbe?, internet: ConnectionProbe,
                dns: ConnectionProbe, wifiRSSI: Int?) {
        self.hasLink = hasLink
        self.gateway = gateway
        self.router = router
        self.internet = internet
        self.dns = dns
        self.wifiRSSI = wifiRSSI
    }
}

/// Where the problem is, from the user's point of view.
public enum ConnectionVerdict: String, Sendable, CaseIterable {
    case healthy, noLink, routerUnreachable, noInternet, dnsFailing, weakWiFi, slow, signInRequired
}

/// Worth saying about name lookups while the verdict stays healthy.
public enum DNSConcern: Sendable, Equatable {
    /// Slower than a resolver usually answers, though not slow enough for the `slow` verdict.
    case slowLookups(milliseconds: Double)
    /// A name that does not exist got an address: some providers and some unwanted software rewrite such answers.
    case answersMadeUpNames
}

/// What a hop's ping says about it.
public enum PingReply: Sendable, Equatable {
    case answered
    /// No echo, but something beyond it answered: it carries traffic and just ignores ping, as many routers and
    /// some networks do.
    case ignoresPing
    /// No echo and nothing beyond it answered either.
    case noReply
    /// There is no default gateway to ping.
    case noGateway
}

public enum ConnectionDiagnosis {
    public static func routerReply(_ measurement: ConnectionMeasurement) -> PingReply {
        guard let router = measurement.router else { return .noGateway }
        if router.reachable { return .answered }
        return measurement.internet.reachable || measurement.dns.reachable ? .ignoresPing : .noReply
    }

    /// The public address by IP: a network that blocks ping still resolves names, so silence there is not an outage.
    public static func internetReply(_ measurement: ConnectionMeasurement) -> PingReply {
        if measurement.internet.reachable { return .answered }
        return measurement.dns.reachable || measurement.secondProviderReached == true ? .ignoresPing : .noReply
    }

    /// What to mention about name lookups; nothing once the verdict already blames them.
    public static func dnsConcerns(_ measurement: ConnectionMeasurement) -> [DNSConcern] {
        guard let milliseconds = measurement.dns.milliseconds else { return [] }
        var concerns: [DNSConcern] = []
        if milliseconds > noticeableDNSMilliseconds && milliseconds <= slowDNSMilliseconds {
            concerns.append(.slowLookups(milliseconds: milliseconds))
        }
        if measurement.dnsAnswersMadeUpNames { concerns.append(.answersMadeUpNames) }
        return concerns
    }

    /// A Wi-Fi signal at or below this is weak enough to explain a slow or lossy first hop.
    /// From the Wi-Fi page's "Orta" class down, the same limit that turns the signal orange.
    static let weakSignal = Int(StatusScale.wifiRSSI.warning)
    static let slowRouterMilliseconds = 30.0
    static let slowInternetMilliseconds = 150.0
    static let slowDNSMilliseconds = 500.0
    /// From here each new site waits noticeably for its name; the verdict stays healthy and the DNS step turns amber.
    static let noticeableDNSMilliseconds = 150.0
    static let lossyThreshold = 0.25

    /// Walks the path outwards (link → router → internet → names) and stops at the first broken hop, so the
    /// verdict names the place to fix rather than every symptom downstream of it.
    public static func verdict(_ measurement: ConnectionMeasurement) -> ConnectionVerdict {
        guard measurement.hasLink else { return .noLink }
        // A sign-in page in place of the web explains every symptom after it.
        if case .signInRequired = measurement.web { return .signInRequired }
        let internetUp = measurement.internet.reachable || measurement.secondProviderReached == true
        let namesUp = measurement.dns.reachable
        if !internetUp && !namesUp {
            // Many routers ignore ping, so the router is blamed only when nothing beyond it answers either.
            if let router = measurement.router, !router.reachable { return .routerUnreachable }
            return .noInternet
        }
        // A network that blocks ICMP still resolves names; that is not an outage.
        if internetUp && !namesUp { return .dnsFailing }
        // A router that ignores ping says nothing about the first hop once traffic beyond it gets through.
        if let rssi = measurement.wifiRSSI, rssi <= weakSignal, let router = measurement.router, router.reachable,
           (router.milliseconds ?? .infinity) > slowRouterMilliseconds || router.loss >= lossyThreshold {
            return .weakWiFi
        }
        let slowInternet = internetUp
            && ((measurement.internet.milliseconds ?? 0) > slowInternetMilliseconds || measurement.internet.loss >= lossyThreshold)
        if slowInternet || (measurement.dns.milliseconds ?? 0) > slowDNSMilliseconds {
            return .slow
        }
        return .healthy
    }
}

/// When Ağ Yönetimi › Genel Durum measures on its own: once per app session on the first visit, again once the
/// result is older than `staleAfter`, and when the Mac moved to another network since (the result, its router
/// included, describes the old one). Never while the window is hidden or a run is under way, so switching tabs or
/// pressing ⌘R during a run starts no second one.
public enum ConnectionAutoDiagnosis {
    /// A result younger than this is still shown as current; the button measures again at any time.
    public static let staleAfter: TimeInterval = 5 * 60

    /// `measuredNetwork` and `currentNetwork` identify the network (`PublicIPState.networkKey`); nil is unknown, as
    /// for a run the Diagnose Connection action started, and never counts as a change.
    public static func shouldRun(lastMeasuredAt: Date?, measuredNetwork: String? = nil, currentNetwork: String? = nil,
                                 running: Bool, visible: Bool, now: Date) -> Bool {
        guard visible, !running else { return false }
        guard let lastMeasuredAt else { return true }
        if let measuredNetwork, let currentNetwork, measuredNetwork != currentNetwork { return true }
        // A clock set back makes the age negative; the old result says nothing about now.
        let age = now.timeIntervalSince(lastMeasuredAt)
        return age < 0 || age >= staleAfter
    }
}

/// Runs the measurements. Router and internet pings run side by side; the whole pass takes about three
/// seconds.
public enum ConnectionDiagnostics {
    public static let internetHost = "1.1.1.1"
    /// Asked only when `internetHost` gives no echo, so one provider blocking ping is not taken for an outage.
    public static let secondProviderHost = "8.8.8.8"
    /// The page macOS itself fetches to tell whether a network wants a sign-in; it answers "Success" over plain HTTP.
    public static let webCheckURL = URL(string: "http://captive.apple.com/hotspot-detect.html")

    public static func measure(hasLink: Bool, wifiRSSI: Int?) async -> ConnectionMeasurement {
        guard hasLink else {
            return ConnectionMeasurement(hasLink: false, gateway: nil, router: nil, internet: .unreachable, dns: .unreachable,
                                         wifiRSSI: wifiRSSI)
        }
        let gateway = await LANScanner.currentNetwork()?.gateway
        async let router = routerProbe(gateway)
        async let internet = ping(internetHost)
        async let lookups = resolveTwice()
        async let web = checkWeb()
        var measurement = await ConnectionMeasurement(hasLink: true, gateway: gateway, router: router, internet: internet,
                                                      dns: lookups.probe, wifiRSSI: wifiRSSI)
        measurement.web = await web
        measurement.dnsAnswersMadeUpNames = await lookups.answeredMadeUpName
        if !measurement.internet.reachable {
            measurement.secondProviderReached = await PlainTCP.connects(host: secondProviderHost, port: 443, timeout: 3)
        }
        return measurement
    }

    /// The first lookup can include waking the resolver; the faster of two is the resolver's real speed.
    private static func resolveTwice() async -> (probe: ConnectionProbe, answeredMadeUpName: Bool) {
        let first = await resolve()
        guard first.probe.reachable else { return first }
        let second = await resolve()
        let faster = (second.probe.milliseconds ?? .infinity) < (first.probe.milliseconds ?? .infinity) ? second.probe : first.probe
        return (faster, first.answeredMadeUpName || second.answeredMadeUpName)
    }

    /// Fetches `webCheckURL` over plain HTTP, never following a redirect: where it would lead is the answer.
    static func checkWeb(timeout: TimeInterval = 4) async -> WebCheck {
        guard let url = webCheckURL, let host = url.host else { return .noAnswer }
        let request = "GET \(url.path) HTTP/1.1\r\nHost: \(host)\r\nUser-Agent: CaptiveNetworkSupport\r\nConnection: close\r\n\r\n"
        guard let response = await PlainTCP.exchange(host: host, port: 80, request: Data(request.utf8), timeout: timeout) else {
            return .noAnswer
        }
        return WebCheck.classify(String(decoding: response, as: UTF8.self))
    }

    private static func routerProbe(_ gateway: String?) async -> ConnectionProbe? {
        guard let gateway else { return nil }
        return await ping(gateway)
    }

    private static func ping(_ host: String) async -> ConnectionProbe {
        // Three echoes, one second apart (shorter intervals need root); `-t` caps the whole run.
        guard let result = try? await BoundedProcess.run("/sbin/ping", ["-c", "3", "-t", "5", "-q", host], timeout: 7) else {
            return .unreachable
        }
        return ConnectionProbe.parsePing(result.output)
    }

    /// Times one lookup of a name that cannot exist. Any answer, "no such name" included, proves the resolver
    /// is reachable, and a never-seen name cannot come from a cache, so the time is a real round trip.
    static func resolve(timeout: TimeInterval = 4) async -> (probe: ConnectionProbe, answeredMadeUpName: Bool) {
        let name = "macpocket-\(UInt32.random(in: .min ... .max)).invalid-check.apple.com"
        let start = ContinuousClock.now
        // getaddrinfo cannot be cancelled, so the lookup and the deadline race and whichever finishes first
        // answers.
        // nil: no answer in time; true: an address came back for the made-up name; false: "no such name".
        let answer = await withCheckedContinuation { (continuation: CheckedContinuation<Bool?, Never>) in
            let once = ResumeOnce(continuation)
            DispatchQueue.global(qos: .utility).async {
                var hints = addrinfo()
                hints.ai_socktype = SOCK_STREAM
                var result: UnsafeMutablePointer<addrinfo>?
                let status = getaddrinfo(name, nil, &hints, &result)
                if let result { freeaddrinfo(result) }
                once.resume(status == 0 ? true : status == EAI_NONAME ? false : nil)
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { once.resume(nil) }
        }
        guard let answer else { return (.unreachable, false) }
        let elapsed = ContinuousClock.now - start
        let milliseconds = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        return (ConnectionProbe(milliseconds: milliseconds, loss: 0), answer)
    }
}

/// Resumes a continuation exactly once, from whichever of several racing callbacks gets there first.
/// `@unchecked Sendable`: the only mutable state, `continuation`, is read and cleared under `lock`.
final class ResumeOnce<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) { self.continuation = continuation }

    func resume(_ value: Value) {
        let pending = lock.withLock { () -> CheckedContinuation<Value, Never>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(returning: value)
    }
}

// MARK: - Outages

public struct ConnectionOutage: Codable, Sendable, Equatable, Identifiable {
    public var start: Date
    public var end: Date
    public var id: Date { start }
    public var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }

    public init(start: Date, end: Date) { self.start = start; self.end = end }
}

/// Turns a stream of online/offline readings into outages. Pure, so the rules (baseline, flap filter, cap)
/// are tested without a network; the app feeds it from `NWPathMonitor` and persists it.
public struct ConnectionOutageLog: Codable, Sendable, Equatable {
    public enum Change: Equatable, Sendable {
        case wentOffline
        case cameBack(duration: TimeInterval)
    }

    /// Shorter drops (Wi-Fi roaming between access points, a sleep/wake handover) are not kept as outages.
    public static let minimumDuration: TimeInterval = 5
    public static let limit = 50

    /// Newest first.
    public private(set) var outages: [ConnectionOutage] = []
    public private(set) var ongoingSince: Date?
    private var online: Bool?

    /// Only finished outages are saved. An offline spell that began before a quit says nothing about the time
    /// MacPocket was not running, so the state is rebuilt from the first reading after launch.
    private enum CodingKeys: String, CodingKey { case outages }

    public init() {}

    /// Returns what changed, or nil when the reading repeats the known state.
    public mutating func update(online isOnline: Bool, at date: Date) -> Change? {
        defer { online = isOnline }
        guard online != isOnline else { return nil }
        if !isOnline {
            ongoingSince = date
            return .wentOffline
        }
        // The first reading is only the baseline.
        guard let start = ongoingSince else { return nil }
        ongoingSince = nil
        let outage = ConnectionOutage(start: start, end: max(start, date))
        if outage.duration >= Self.minimumDuration {
            outages.insert(outage, at: 0)
            if outages.count > Self.limit { outages.removeLast(outages.count - Self.limit) }
        }
        return .cameBack(duration: outage.duration)
    }

    public mutating func clear() { outages = [] }

    /// Watching stopped: like a quit, an offline spell in progress says nothing about the time nobody watched, so
    /// the next reading is a new baseline. Finished outages are kept.
    public mutating func stopWatching() {
        online = nil
        ongoingSince = nil
    }
}
