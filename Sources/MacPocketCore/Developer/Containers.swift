import Foundation

/// One container from `docker ps -a`, as the Konteynerler tab lists it.
public struct DockerContainer: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case running, paused, restarting, created, exited, dead, removing
        case other(String)

        init(_ text: String) {
            self = switch text.lowercased() {
            case "running": .running
            case "paused": .paused
            case "restarting": .restarting
            case "created": .created
            case "exited": .exited
            case "dead": .dead
            case "removing": .removing
            default: .other(text)
            }
        }
    }

    /// The full ID; actions name containers by it, never by name.
    public let id: String
    public let name: String
    /// Without a `@sha256:` digest.
    public let image: String
    public let state: State
    /// Docker's own sentence ("Up 2 days (healthy)", "Exited (137) 2 hours ago").
    public let status: String
    public let isUnhealthy: Bool
    public let ports: [ContainerPort]
    public let composeProject: String?
    public let composeService: String?

    public init(id: String, name: String, image: String, state: State, status: String, isUnhealthy: Bool = false,
                ports: [ContainerPort] = [], composeProject: String? = nil, composeService: String? = nil) {
        self.id = id
        self.name = name
        self.image = image
        self.state = state
        self.status = status
        self.isUnhealthy = isUnhealthy
        self.ports = ports
        self.composeProject = composeProject
        self.composeService = composeService
    }

    public var shortID: String { String(id.prefix(12)) }
    /// `docker stop` and `docker restart` apply; a paused container is stopped too.
    public var canStop: Bool { state == .running || state == .paused || state == .restarting }
    /// `docker start` applies. A dead container cannot be started again.
    public var canStart: Bool { state == .created || state == .exited }
}

/// A port a container publishes on this Mac (`0.0.0.0:8080->80/tcp`).
public struct ContainerPort: Hashable, Sendable {
    public enum Transport: String, Sendable { case tcp, udp, sctp }

    public let hostAddress: String
    public let hostPort: Int
    public let containerPort: Int
    public let transport: Transport

    public init(hostAddress: String, hostPort: Int, containerPort: Int, transport: Transport) {
        self.hostAddress = hostAddress
        self.hostPort = hostPort
        self.containerPort = containerPort
        self.transport = transport
    }

    /// Published on loopback only; anything else is reachable from the network.
    public var isLocalOnly: Bool { hostAddress.hasPrefix("127.") || hostAddress == "::1" || hostAddress == "localhost" }
}

/// What a running container uses, from `docker stats --no-stream`.
public struct ContainerUsage: Equatable, Sendable {
    public let cpuPercent: Double
    public let memoryBytes: Int64
    public let memoryLimitBytes: Int64?

    public init(cpuPercent: Double, memoryBytes: Int64, memoryLimitBytes: Int64? = nil) {
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.memoryLimitBytes = memoryLimitBytes
    }
}

/// The containers of one compose project, or the ones started on their own (`project` nil).
public struct ContainerGroup: Identifiable, Equatable, Sendable {
    public let project: String?
    public let containers: [DockerContainer]

    public var id: String { project.map { "compose:" + $0 } ?? "standalone" }
    public var runningCount: Int { containers.count { $0.canStop } }
    public var stoppable: [DockerContainer] { containers.filter(\.canStop) }
    public var startable: [DockerContainer] { containers.filter(\.canStart) }

    /// Compose projects by name, then the standalone containers; containers by name inside a group, so a row does
    /// not move when its state changes.
    public static func grouping(_ containers: [DockerContainer]) -> [ContainerGroup] {
        func byName(_ lhs: String, _ rhs: String) -> Bool { lhs.localizedStandardCompare(rhs) == .orderedAscending }
        let grouped = Dictionary(grouping: containers, by: \.composeProject)
        let projects = grouped.keys.compactMap { $0 }.sorted(by: byName)
        var groups = projects.map { project in
            ContainerGroup(project: project, containers: (grouped[project] ?? []).sorted { byName($0.name, $1.name) })
        }
        if let standalone = grouped[nil], !standalone.isEmpty {
            groups.append(ContainerGroup(project: nil, containers: standalone.sorted { byName($0.name, $1.name) }))
        }
        return groups
    }
}

/// One line of `docker logs --timestamps`.
public struct ContainerLogLine: Identifiable, Equatable, Sendable {
    public let id: Int
    public let date: Date?
    public let text: String
}

/// The docker command lines the Konteynerler tab runs, and the parsers for what they print.
public enum ContainerParsers {
    /// `docker ps -a` with the compose labels read through `.Label`: the `Labels` field joins every label with commas,
    /// and compose's own values (`depends_on`, several config files) contain commas.
    public static let listArguments = [
        "ps", "--all", "--no-trunc", "--format",
        #"{"container":{{json .}},"project":{{json (.Label "com.docker.compose.project")}},"service":{{json (.Label "com.docker.compose.service")}}}"#,
    ]
    public static let usageArguments = ["stats", "--no-stream", "--no-trunc", "--format", "{{json .}}"]
    /// The most lines a log view asks for.
    public static let logTail = 200
    /// A longer log line is cut; one enormous JSON line must not stall the text view.
    static let logLineLimit = 2_000
    /// A wider published range is listed by its first ports only.
    static let portRangeLimit = 256

    public static func logArguments(id: String, tail: Int = logTail) -> [String] {
        ["logs", "--tail", String(tail), "--timestamps", id]
    }

    private struct ListLine: Decodable {
        let container: Fields
        let project: String?
        let service: String?
    }

    /// Only what the tab shows; every field but the ID and name is optional, older engines leave some out.
    private struct Fields: Decodable {
        let ID: String
        let Names: String
        let Image: String?
        let State: String?
        let Status: String?
        let Ports: String?
        let HealthStatus: String?
    }

    private struct StatsLine: Decodable {
        let Container: String?
        let ID: String?
        let CPUPerc: String?
        let MemUsage: String?
    }

    /// One JSON object per line from `listArguments`. A line that does not decode is skipped; output with lines but
    /// none readable is `nil`, so the caller can tell a changed format from an empty list.
    public static func containers(_ output: String) -> [DockerContainer]? {
        let lines = output.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }
        let decoder = JSONDecoder()
        let containers = lines.compactMap { line -> DockerContainer? in
            guard let parsed = try? decoder.decode(ListLine.self, from: Data(line.utf8)) else { return nil }
            let fields = parsed.container
            let status = fields.Status ?? ""
            return DockerContainer(
                id: fields.ID, name: fields.Names.split(separator: ",").first.map(String.init) ?? fields.Names,
                image: imageName(fields.Image ?? ""), state: .init(fields.State ?? ""), status: status,
                isUnhealthy: fields.HealthStatus == "unhealthy" || status.contains("(unhealthy)"),
                ports: ports(fields.Ports ?? ""), composeProject: nonEmpty(parsed.project), composeService: nonEmpty(parsed.service))
        }
        return containers.isEmpty && !lines.isEmpty ? nil : containers
    }

    /// `docker stats --no-stream --format '{{json .}}'`, keyed by the full container ID.
    public static func usage(_ output: String) -> [String: ContainerUsage] {
        let decoder = JSONDecoder()
        var result: [String: ContainerUsage] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            guard let parsed = try? decoder.decode(StatsLine.self, from: Data(line.utf8)),
                  let id = parsed.Container ?? parsed.ID,
                  let cpu = parsed.CPUPerc.flatMap(percent) else { continue }
            let memory = (parsed.MemUsage ?? "").components(separatedBy: " / ")
            result[id] = ContainerUsage(cpuPercent: cpu, memoryBytes: memory.first.flatMap(bytes) ?? 0,
                                        memoryLimitBytes: memory.count > 1 ? bytes(memory[1]) : nil)
        }
        return result
    }

    /// The published ports of `Ports` ("0.0.0.0:8080->80/tcp, [::]:8080->80/tcp, 9000/tcp"): exposed but unpublished
    /// ports are left out, ranges are expanded and the IPv4/IPv6 twins of one port are one entry.
    public static func ports(_ text: String) -> [ContainerPort] {
        var seen = Set<String>()
        var result: [ContainerPort] = []
        for entry in text.components(separatedBy: ",") {
            for port in publishedPorts(entry.trimmingCharacters(in: .whitespaces))
            where seen.insert("\(port.hostPort)/\(port.transport.rawValue)/\(port.isLocalOnly)").inserted {
                result.append(port)
            }
        }
        return result.sorted { ($0.hostPort, $0.transport.rawValue) < ($1.hostPort, $1.transport.rawValue) }
    }

    private static func publishedPorts(_ entry: String) -> [ContainerPort] {
        let sides = entry.components(separatedBy: "->")
        guard sides.count == 2, let colon = sides[0].lastIndex(of: ":") else { return [] }
        var address = String(sides[0][..<colon])
        if address.hasPrefix("["), address.hasSuffix("]") { address = String(address.dropFirst().dropLast()) }
        let target = sides[1].split(separator: "/", maxSplits: 1)
        guard let hosts = range(sides[0][sides[0].index(after: colon)...]), let first = target.first,
              let containers = range(first) else { return [] }
        let transport = target.count > 1 ? ContainerPort.Transport(rawValue: String(target[1]).lowercased()) ?? .tcp : .tcp
        return zip(hosts, containers).prefix(portRangeLimit).map {
            ContainerPort(hostAddress: address, hostPort: $0, containerPort: $1, transport: transport)
        }
    }

    /// "8080" or "8443-8444".
    private static func range(_ text: Substring) -> ClosedRange<Int>? {
        let bounds = text.split(separator: "-", maxSplits: 1).map { Int($0) }
        guard let low = bounds.first ?? nil, low > 0 else { return nil }
        let high = bounds.count > 1 ? (bounds[1] ?? -1) : low
        return high >= low ? low...high : nil
    }

    /// "1.83%" → 1.83; read the same in every region.
    static func percent(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: ""))
    }

    /// "405.1MiB", "7.748GiB", "906kB", "0B" → bytes.
    static func bytes(_ text: String) -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let unitStart = trimmed.firstIndex(where: { $0.isLetter }), let value = Double(trimmed[..<unitStart]) else { return nil }
        let multiplier: Double? = switch trimmed[unitStart...].lowercased() {
        case "b": 1
        case "kb": 1_000
        case "kib": 1_024
        case "mb": 1_000_000
        case "mib": 1_048_576
        case "gb": 1_000_000_000
        case "gib": 1_073_741_824
        case "tb": 1_000_000_000_000
        case "tib": 1_099_511_627_776
        default: nil
        }
        return multiplier.map { Int64(value * $0) }
    }

    /// "postgres:18@sha256:e754…" → "postgres:18"; a bare digest stays as it is.
    static func imageName(_ image: String) -> String {
        guard let at = image.range(of: "@sha256:"), at.lowerBound > image.startIndex else { return image }
        return String(image[..<at.lowerBound])
    }

    /// `docker logs --timestamps` output, standard output and error together: the last `limit` lines, each with
    /// its time, colour codes and carriage-return progress removed.
    public static func logLines(_ output: String, limit: Int = logTail) -> [ContainerLogLine] {
        // Split on "\n" alone: Swift's newline test would also split at the carriage returns of a progress bar.
        let lines = output.components(separatedBy: "\n").filter { !$0.isEmpty }.suffix(limit)
        return lines.enumerated().map { index, line in
            var text = Substring(line)
            var date: Date?
            if let space = text.firstIndex(of: " "), let parsed = timestamp(text[..<space]) {
                date = parsed
                text = text[text.index(after: space)...]
            }
            return ContainerLogLine(id: index, date: date, text: cleaned(text))
        }
    }

    /// RFC 3339 with nanoseconds, as docker prints it ("2026-12-18T00:07:54.391336167Z").
    static func timestamp(_ text: Substring) -> Date? {
        guard text.count >= 20, text.hasSuffix("Z") else { return nil }
        let seconds = text.split(separator: ".", maxSplits: 1).first.map { $0.hasSuffix("Z") ? String($0) : $0 + "Z" } ?? ""
        return try? Date(seconds, strategy: .iso8601)
    }

    private static func cleaned(_ text: Substring) -> String {
        // A progress bar redraws with carriage returns; the last state is what a terminal would show.
        let shown = text.split(separator: "\r", omittingEmptySubsequences: true).last.map(String.init) ?? ""
        let plain = shown.replacing(/\x{1B}\[[0-9;?]*[ -\/]*[@-~]/, with: "")
            .filter { $0 == "\t" || !($0.unicodeScalars.first.map { CharacterSet.controlCharacters.contains($0) } ?? false) }
        return plain.count > logLineLimit ? String(plain.prefix(logLineLimit)) + "…" : plain
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return text
    }
}
