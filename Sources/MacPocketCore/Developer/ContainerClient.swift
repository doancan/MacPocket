import Foundation

/// Why a docker command did not do what was asked.
public enum ContainerCommandError: Error, Equatable, Sendable, LocalizedError {
    /// No `docker` command line tool was found.
    case dockerMissing
    /// The tool is there, but no engine answers on its socket.
    case engineNotRunning
    case timedOut
    case cancelled
    /// The list came back in a form MacPocket cannot read.
    case malformed
    /// Docker's own last line.
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .dockerMissing: String(localized: "docker komut satırı aracı bulunamadı.")
        case .engineNotRunning: String(localized: "Konteyner motoru çalışmıyor.")
        case .timedOut: String(localized: "Docker zamanında yanıt vermedi.")
        case .cancelled: String(localized: "İşlem durduruldu.")
        case .malformed: String(localized: "Docker’ın yanıtı okunamadı.")
        case .failed(let detail): detail.isEmpty ? String(localized: "Docker işlemi tamamlayamadı.")
            : String(localized: "Docker işlemi tamamlayamadı: \(detail)")
        }
    }

    /// What the docker CLI prints when its context points at an engine that is not running.
    static let engineDownSignals = ["cannot connect to the docker daemon", "failed to connect to the docker api",
                                    "is the docker daemon running", "error during connect"]

    /// A finished command's error, or nil when it succeeded.
    public static func classify(status: Int32, errorOutput: String) -> ContainerCommandError? {
        guard status != 0 else { return nil }
        let lowered = errorOutput.lowercased()
        if engineDownSignals.contains(where: lowered.contains) { return .engineNotRunning }
        let last = errorOutput.split(whereSeparator: \.isNewline).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return .failed(last.count > 300 ? String(last.prefix(300)) + "…" : last)
    }
}

/// What the tab asks docker to do to one or more containers. Nothing removes a container, an image or a volume:
/// cleanup belongs to Disk Temizleyici (ADR 0016).
public enum ContainerAction: String, Sendable, CaseIterable {
    case start, stop, restart

    /// `docker stop` waits up to ten seconds for each container before killing it; docker handles several in
    /// parallel, but a slow engine still needs room.
    public func timeout(count: Int) -> TimeInterval {
        let perContainer: TimeInterval = self == .start ? 5 : 12
        return min(300, 30 + perContainer * TimeInterval(max(1, count)))
    }
}

/// Runs the docker command line tool. Separate from `ContainerClient` so tests answer from fixtures.
public protocol DockerRunning: Sendable {
    func run(_ arguments: [String], timeout: TimeInterval) async throws(ContainerCommandError) -> BoundedProcess.Result
    /// Standard output and error together, in the order the tool wrote them.
    func runMerged(_ arguments: [String], timeout: TimeInterval) async throws(ContainerCommandError) -> BoundedProcess.Result
}

/// The `docker` tool through `BoundedProcess`, with the inherited environment: the CLI finds its context (Docker
/// Desktop, OrbStack, Colima) through `HOME` and `DOCKER_HOST`.
public struct DockerProcessRunner: DockerRunning {
    public let executable: String

    public init(executable: String) { self.executable = executable }

    /// The same search Disk Temizleyici uses for docker: Homebrew, `/usr/local/bin`, `~/.docker/bin`, `~/.orbstack/bin`.
    public static func located(home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> DockerProcessRunner? {
        SystemDataCatalog.executable(named: "docker", in: SystemDataCatalog.defaultToolSearchPaths(home: home)).map(DockerProcessRunner.init)
    }

    public func run(_ arguments: [String], timeout: TimeInterval) async throws(ContainerCommandError) -> BoundedProcess.Result {
        do {
            return try await BoundedProcess.run(executable, arguments, timeout: timeout)
        } catch {
            throw Self.mapped(error)
        }
    }

    public func runMerged(_ arguments: [String], timeout: TimeInterval) async throws(ContainerCommandError) -> BoundedProcess.Result {
        do {
            return try await BoundedProcess.stream(executable, arguments, timeout: timeout, interruptGrace: 2,
                                                   outputLimit: 512 * 1_024, onOutput: { _ in })
        } catch {
            throw Self.mapped(error)
        }
    }

    private static func mapped(_ error: any Error) -> ContainerCommandError {
        switch error {
        case BoundedProcess.Failure.timedOut: .timedOut
        case BoundedProcess.Failure.cancelled, is CancellationError: .cancelled
        default: .failed(error.localizedDescription)
        }
    }
}

/// Reads containers and changes their state through the docker command line tool.
public struct ContainerClient: Sendable {
    public static let listTimeout: TimeInterval = 15
    /// `docker stats --no-stream` samples for about two seconds.
    static let usageTimeout: TimeInterval = 20
    static let logsTimeout: TimeInterval = 20
    static let contextTimeout: TimeInterval = 5

    private let runner: any DockerRunning

    public init(runner: any DockerRunning) { self.runner = runner }

    /// Every container, running or not. Port Yöneticisi passes a short `timeout`: it reads the list on every refresh.
    public func containers(timeout: TimeInterval = listTimeout) async throws(ContainerCommandError) -> [DockerContainer] {
        let result = try await runner.run(ContainerParsers.listArguments, timeout: timeout)
        if let error = ContainerCommandError.classify(status: result.status, errorOutput: result.errorOutput) { throw error }
        guard let containers = ContainerParsers.containers(result.output) else { throw .malformed }
        return containers
    }

    /// CPU and memory of the running containers, keyed by full ID.
    public func usage() async throws(ContainerCommandError) -> [String: ContainerUsage] {
        let result = try await runner.run(ContainerParsers.usageArguments, timeout: Self.usageTimeout)
        if let error = ContainerCommandError.classify(status: result.status, errorOutput: result.errorOutput) { throw error }
        return ContainerParsers.usage(result.output)
    }

    /// Starts, stops or restarts `containers`, by ID, in one docker call.
    public func perform(_ action: ContainerAction, on containers: [DockerContainer]) async throws(ContainerCommandError) {
        let ids = containers.map(\.id)
        guard !ids.isEmpty else { return }
        // IDs come from docker's own list; anything else is never passed as an argument.
        guard ids.allSatisfy(Self.isContainerID) else { throw .malformed }
        let result = try await runner.run([action.rawValue] + ids, timeout: action.timeout(count: ids.count))
        if let error = ContainerCommandError.classify(status: result.status, errorOutput: result.errorOutput) { throw error }
    }

    /// The last lines a container wrote, standard output and error together.
    public func logs(of container: DockerContainer, tail: Int = ContainerParsers.logTail) async throws(ContainerCommandError) -> [ContainerLogLine] {
        guard Self.isContainerID(container.id) else { throw .malformed }
        let result = try await runner.runMerged(ContainerParsers.logArguments(id: container.id, tail: tail), timeout: Self.logsTimeout)
        if result.status != 0 {
            // Merged output: the error is in `output`.
            throw ContainerCommandError.classify(status: result.status, errorOutput: result.output) ?? .failed("")
        }
        return ContainerParsers.logLines(result.output, limit: tail)
    }

    /// The engine the CLI's current context points at, for the "not running" state; nil when docker cannot say.
    public func currentEngine() async -> ContainerHost? {
        guard let result = try? await runner.run(["context", "show"], timeout: Self.contextTimeout), result.status == 0 else { return nil }
        return ContainerHost(context: result.output.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// A full or short container ID: lowercase hexadecimal, 12 to 64 characters.
    static func isContainerID(_ text: String) -> Bool {
        (12...64).contains(text.count) && text.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}
