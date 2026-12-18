import Foundation

/// A container engine (its backend process listens for the containers; stopping it ends every container it runs).
public enum ContainerHost: Sendable, Equatable {
    case dockerDesktop
    case orbStack
    /// Runs from the command line (`colima start`); it has no app to open.
    case colima

    public var displayName: String {
        switch self {
        case .dockerDesktop: "Docker Desktop"
        case .orbStack: "OrbStack"
        case .colima: "Colima"
        }
    }

    /// The app that starts the engine; nil for Colima.
    public var bundleIdentifier: String? {
        switch self {
        case .dockerDesktop: "com.docker.docker"
        case .orbStack: "dev.kdrag0n.MacVirt"
        case .colima: nil
        }
    }

    /// From the docker CLI's current context name (`docker context show`); nil for `default` and custom contexts.
    public init?(context: String) {
        let name = context.lowercased()
        if name == "desktop-linux" { self = .dockerDesktop }
        else if name == "orbstack" { self = .orbStack }
        else if name == "colima" || name.hasPrefix("colima-") { self = .colima }
        else { return nil }
    }

    /// Told from the process name `lsof` reports (spaces come as "\\x20"). The `docker` and `orb` command line tools
    /// are not the backend.
    public static func detect(command: String) -> ContainerHost? {
        let name = command.replacingOccurrences(of: "\\x20", with: " ").lowercased()
        if name.hasPrefix("com.docker.") || name.hasPrefix("docker desktop") { return .dockerDesktop }
        if name.hasPrefix("orbstack") || name == "vmgr" { return .orbStack }
        return nil
    }
}

extension LocalServer {
    public var containerHost: ContainerHost? { ContainerHost.detect(command: owner.command) }

    /// What the process is for the stop confirmation: its kind and project folder ("Next.js · nextpress"); nil when
    /// neither is known.
    public var stopSubject: String? {
        let project = workingDirectory.map { ($0 as NSString).lastPathComponent }
        let parts = [kind?.displayName, project].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

public enum LocalServerStopNotice {
    /// Names shown before the rest are counted.
    static let namedContainerLimit = 5

    /// One name per line, as `docker ps --format '{{.Names}}'` prints them.
    public static func parseContainerNames(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// What stopping the engine does, in one sentence. `containers` is nil when the running ones could not be read.
    public static func consequence(of host: ContainerHost, containers: [String]?) -> String {
        let name = host.displayName
        guard let containers else {
            return String(localized: "\(name) durur; içinde çalışan tüm konteynerler kapanır ve yazılmamış veriler kaybolabilir.")
        }
        guard !containers.isEmpty else { return String(localized: "\(name) durur; çalışan konteyner yok.") }
        let shown = containers.prefix(namedContainerLimit).joined(separator: ", ")
        let more = containers.count - namedContainerLimit
        let list = more > 0 ? String(localized: "\(shown) ve \(more) tane daha") : shown
        return String(localized: "\(name) durur; \(containers.count) çalışan konteyner kapanır: \(list).")
    }

    /// The running containers' names from a read-only `docker ps`, or nil when Docker is missing, does not answer
    /// within `timeout`, or fails (the engine may be the one that is stopping).
    public static func runningContainers(timeout: TimeInterval = 3) async -> [String]? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let docker = SystemDataCatalog.executable(named: "docker", in: SystemDataCatalog.defaultToolSearchPaths(home: home)),
              let result = try? await BoundedProcess.run(docker, ["ps", "--format", "{{.Names}}"], timeout: timeout),
              result.status == 0 else { return nil }
        return parseContainerNames(result.output)
    }
}
