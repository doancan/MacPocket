import AppKit
import MacPocketCore
import MacPocketUI
import Observation

/// State of Geliştirici › Konteynerler: the containers the docker command line tool lists, their usage, and the
/// start, stop and restart actions on one container or a whole compose project.
@MainActor
@Observable
final class ContainersModel {
    enum Phase: Equatable {
        case idle, loading, loaded, dockerMissing
        /// docker answered that no engine runs; the engine its context points at, when known.
        case engineStopped(ContainerHost?)
        case failed(String)
    }

    struct Notice: Equatable {
        let text: String
        let tone: PocketTone
        /// Two notices with the same text are still two events (each starts its own timer and announcement).
        let id = UUID()
    }

    /// What a Stop or Restart click asks to confirm; Start runs at once.
    struct PendingChange: Identifiable {
        let action: ContainerAction
        let containers: [DockerContainer]
        /// The container's name, or the compose project's for a project-wide change.
        let subject: String
        let isProject: Bool
        var id: String { action.rawValue + "/" + containers.map(\.id).joined(separator: ",") }
    }

    /// How long an engine app gets to answer after MacPocket opened it.
    static let engineStartLimit: Duration = .seconds(90)
    static let engineStartPoll: Duration = .seconds(3)

    private(set) var phase = Phase.idle
    /// A load is running, the first one or a refresh of a list already on screen.
    private(set) var refreshing = false
    private(set) var groups: [ContainerGroup] = []
    /// CPU and memory by container ID; read after the list, so it can be empty for a moment.
    private(set) var usage: [String: ContainerUsage] = [:]
    /// Containers with an action in flight; their buttons are disabled so nothing is sent twice.
    private(set) var busy: Set<String> = []
    /// The engine MacPocket opened and is waiting for.
    private(set) var startingEngine: ContainerHost?
    var notice: Notice?

    private let makeClient: @Sendable () -> ContainerClient?
    private let applicationURL: @MainActor (ContainerHost) -> URL?
    private let openApplication: @MainActor (URL) async -> Bool
    /// Each load takes a number; a slower, older load that finishes later does not overwrite a newer one.
    private var loadGeneration = 0

    init(makeClient: @escaping @Sendable () -> ContainerClient? = { DockerProcessRunner.located().map { ContainerClient(runner: $0) } },
         applicationURL: @escaping @MainActor (ContainerHost) -> URL? = ContainersModel.installedApplication,
         openApplication: @escaping @MainActor (URL) async -> Bool = ContainersModel.open) {
        self.makeClient = makeClient
        self.applicationURL = applicationURL
        self.openApplication = openApplication
    }

    var containers: [DockerContainer] { groups.flatMap(\.containers) }
    var isLoading: Bool { phase == .loading }

    /// The engine app the "not running" state offers to open: the one docker's context names, or else the first
    /// one installed. Colima has no app.
    var engineToOpen: ContainerHost? {
        guard case .engineStopped(let host) = phase else { return nil }
        if let host { return applicationURL(host) == nil ? nil : host }
        return [ContainerHost.dockerDesktop, .orbStack].first { applicationURL($0) != nil }
    }

    func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        guard let client = makeClient() else {
            phase = .dockerMissing
            groups = []
            return
        }
        // Only the first read replaces the page with a progress row; a retry keeps its state and shows the spinner.
        if phase == .idle { phase = .loading }
        refreshing = true
        defer { if generation == loadGeneration { refreshing = false } }
        do {
            let containers = try await client.containers()
            guard generation == loadGeneration else { return }
            groups = ContainerGroup.grouping(containers)
            phase = .loaded
            // Usage is a two-second sample; the list is on screen before it arrives, and a failure only leaves it out.
            let usage = containers.contains(where: \.canStop) ? (try? await client.usage()) ?? [:] : [:]
            guard generation == loadGeneration else { return }
            self.usage = usage
        } catch .cancelled {
            if phase == .loading { phase = .idle }
        } catch .engineNotRunning {
            let engine = await client.currentEngine()
            guard generation == loadGeneration else { return }
            groups = []
            usage = [:]
            phase = .engineStopped(engine)
        } catch {
            guard generation == loadGeneration else { return }
            // A refresh that fails keeps the list on screen and says why.
            if phase == .loaded {
                notice = Notice(text: error.localizedDescription, tone: .warning)
            } else {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Opens the engine's app, then reads the list every few seconds until the engine answers or the limit passes.
    func startEngine(_ host: ContainerHost) async {
        guard startingEngine == nil, let url = applicationURL(host) else { return }
        startingEngine = host
        defer { startingEngine = nil }
        guard await openApplication(url) else {
            notice = Notice(text: String(localized: "\(host.displayName) açılamadı."), tone: .warning)
            return
        }
        let clock = ContinuousClock()
        let deadline = clock.now + Self.engineStartLimit
        while clock.now < deadline {
            do { try await Task.sleep(for: Self.engineStartPoll) } catch { return }
            guard let client = makeClient() else { return }
            if (try? await client.containers()) != nil {
                await load()
                return
            }
        }
        notice = Notice(text: String(localized: "\(host.displayName) açıldı ama motor henüz yanıt vermiyor. Biraz sonra Yenile’ye bas."),
                        tone: .warning)
    }

    /// Runs one action on `containers`; the list is read again afterwards whatever happened, so the rows show the
    /// state docker reports rather than the one that was asked for.
    func perform(_ action: ContainerAction, on containers: [DockerContainer], subject: String, isProject: Bool) async {
        let ids = Set(containers.map(\.id))
        guard !ids.isEmpty else { return }
        guard busy.isDisjoint(with: ids) else {
            notice = Notice(text: String(localized: "“\(subject)” için önceki işlem sürüyor; bitince yeniden dene."), tone: .warning)
            return
        }
        guard let client = makeClient() else {
            phase = .dockerMissing
            return
        }
        busy.formUnion(ids)
        defer { busy.subtract(ids) }
        do {
            try await client.perform(action, on: containers)
            notice = Notice(text: Self.success(action, subject: subject, isProject: isProject), tone: .success)
        } catch .cancelled {
            return
        } catch .timedOut {
            notice = Notice(text: String(localized: "Docker zamanında yanıt vermedi; güncel durum aşağıda."), tone: .warning)
        } catch {
            notice = Notice(text: String(localized: "“\(subject)”: \(error.localizedDescription)"), tone: .warning)
        }
        await load()
    }

    /// The last lines `container` wrote, for the log sheet.
    func logs(of container: DockerContainer) async throws(ContainerCommandError) -> [ContainerLogLine] {
        guard let client = makeClient() else { throw .dockerMissing }
        return try await client.logs(of: container)
    }

    func dismissNotice() { notice = nil }

    static func success(_ action: ContainerAction, subject: String, isProject: Bool) -> String {
        switch (action, isProject) {
        case (.start, false): String(localized: "“\(subject)” başlatıldı.")
        case (.stop, false): String(localized: "“\(subject)” durduruldu.")
        case (.restart, false): String(localized: "“\(subject)” yeniden başlatıldı.")
        case (.start, true): String(localized: "“\(subject)” projesinin konteynerleri başlatıldı.")
        case (.stop, true): String(localized: "“\(subject)” projesinin konteynerleri durduruldu.")
        case (.restart, true): String(localized: "“\(subject)” projesinin konteynerleri yeniden başlatıldı.")
        }
    }

    static func installedApplication(_ host: ContainerHost) -> URL? {
        host.bundleIdentifier.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    }

    static func open(_ url: URL) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        return (try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)) != nil
    }
}
