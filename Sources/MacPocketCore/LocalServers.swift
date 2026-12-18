import Darwin
import Foundation

/// The development server or local model server a listening process is, told from its command line.
public enum DevServerKind: String, CaseIterable, Sendable {
    case next = "Next.js"
    case vite = "Vite"
    case metro = "Metro"
    case storybook = "Storybook"
    case astro = "Astro"
    case nuxt = "Nuxt"
    case remix = "Remix"
    case angular = "Angular"
    case svelteKit = "SvelteKit"
    case webpack = "webpack"
    case parcel = "Parcel"
    case bun = "Bun"
    case rails = "Rails"
    case django = "Django"
    case flask = "Flask"
    case uvicorn = "Uvicorn"
    case gunicorn = "Gunicorn"
    case laravel = "Laravel"
    case hugo = "Hugo"
    case phoenix = "Phoenix"
    case springBoot = "Spring Boot"
    case ollama = "Ollama"
    case lmStudio = "LM Studio"

    public var displayName: String { rawValue }

    /// Serves pages a browser shows; model servers answer an API and Metro a bundle for the app, so a browser
    /// has nothing to show for them.
    public var servesPages: Bool { !isModelServer && hasBrowserPage }

    /// A browser has a page to show; false only for Metro. Model servers keep a manual "open" entry for their root.
    public var hasBrowserPage: Bool { self != .metro }

    /// Another device on the network reaches the server: a phone loads the Metro bundle, a browser opens a page.
    public var isReachableFromNetwork: Bool { !isModelServer }

    /// Holds a language model in memory; stopping it unloads the model.
    public var isModelServer: Bool { self == .ollama || self == .lmStudio }

    /// What stopping the server loses, in one sentence; nil when nothing beyond the running process is lost.
    public var stopConsequence: String? {
        isModelServer ? String(localized: "Yüklü model bellekten çıkar; yarım kalan yanıtlar kaybolur.") : nil
    }

    /// Detects the kind from the process name (`lsof` keeps 15 characters of it) and its full command line. Only
    /// the result is kept: a command line can carry tokens or passwords and is never stored or shown.
    public static func detect(command: String, commandLine: String) -> DevServerKind? {
        let words = commandLine.split(whereSeparator: \.isWhitespace).map { String($0) }
        let names = words.map { ($0 as NSString).lastPathComponent.lowercased() }
        let line = commandLine.lowercased()
        let process = command.lowercased()
        // `node_modules/.bin/ng` and `@angular/cli/bin/ng.js` are the same tool: the extension is dropped from the
        // word naming the tool only, so a script argument such as `server.js` is not taken for a subcommand.
        func toolName(_ word: String) -> String {
            [".js", ".mjs", ".cjs"].first(where: word.hasSuffix).map { String(word.dropLast($0.count)) } ?? word
        }
        func runs(_ name: String, _ subcommands: Set<String> = []) -> Bool {
            guard let index = names.firstIndex(where: { $0 == name || toolName($0) == name }) else { return false }
            return subcommands.isEmpty || names[(index + 1)...].contains(where: subcommands.contains)
        }
        if process.hasPrefix("lm studio") || line.contains("lm studio.app/") || runs("lms", ["server"]) { return .lmStudio }
        if process == "ollama" || runs("ollama", ["serve"]) { return .ollama }
        // A Next.js server renames itself "next-server (v14.2.3)", which replaces the command line `ps` reads.
        if process.hasPrefix("next-server") || line.hasPrefix("next-server") || line.contains("/next/dist/") || runs("next", ["dev", "start"]) {
            return .next
        }
        if runs("storybook") || runs("start-storybook") || line.contains("/storybook/bin/") { return .storybook }
        if runs("react-native", ["start"]) || runs("expo", ["start"]) || runs("metro") || line.contains("/metro/src/") { return .metro }
        if runs("astro", ["dev", "preview", "start"]) { return .astro }
        if runs("nuxt", ["dev", "preview"]) || runs("nuxi", ["dev", "preview"]) { return .nuxt }
        if runs("remix", ["dev", "vite:dev"]) || runs("remix-serve") { return .remix }
        if runs("ng", ["serve", "s"]) { return .angular }
        if runs("svelte-kit", ["dev", "preview"]) { return .svelteKit }
        if runs("webpack", ["serve", "server"]) || runs("webpack-dev-server") || line.contains("/webpack-dev-server/bin/") { return .webpack }
        // The subcommand is the word right after `parcel`; `build` as a later argument is a folder name.
        if let index = names.firstIndex(of: "parcel") ?? names.firstIndex(of: "parcel.js"),
           !["build", "watch"].contains(names.dropFirst(index + 1).first(where: { !$0.hasPrefix("-") }) ?? "") { return .parcel }
        if runs("vite") || line.contains("/vite/bin/") { return .vite }
        // Bun's own dev servers: `bun run dev`, `bun dev`, or a script under `bun --hot` / `bun --watch`. A tool Bun
        // runs for a framework is named above and wins.
        if process == "bun" || names.first == "bun" {
            let isTest = names.dropFirst().first == "test"
            if runs("bun", ["dev"]) || (!isTest && (names.contains("--hot") || names.contains("--watch"))) { return .bun }
        }
        // `bin/rails server` runs Puma in the same process, which retitles itself "puma 6.4.2 (tcp://…) [app]".
        if runs("rails", ["s", "server"]) || line.contains("/bin/rails server") || names.first == "puma" { return .rails }
        if runs("manage.py", ["runserver"]) || runs("django-admin", ["runserver"]) { return .django }
        if runs("flask", ["run"]) { return .flask }
        if runs("uvicorn") { return .uvicorn }
        // Gunicorn's master retitles itself "gunicorn: master [app]".
        if runs("gunicorn") || line.hasPrefix("gunicorn:") { return .gunicorn }
        // `artisan serve` hands the port to a `php -S` child running Laravel's router script.
        if runs("artisan", ["serve"]) || line.contains("/illuminate/foundation/resources/server.php") { return .laravel }
        if runs("hugo", ["server", "serve"]) { return .hugo }
        // `mix phx.server` runs inside the Erlang VM, whose command line ends with the mix task.
        if runs("mix", ["phx.server"]) { return .phoenix }
        if (process == "java" || names.first == "java") && (line.contains("/spring-boot-") || line.contains("org.springframework.boot")) {
            return .springBoot
        }
        return nil
    }
}

/// A listening process with what a developer wants to know about it: the folder it runs in and what it is.
public struct LocalServer: Identifiable, Hashable, Sendable {
    public let owner: PortOwner
    /// The process's working directory; nil when it cannot be read, is the file system root, or is a temporary or
    /// system location that is no project folder.
    public let workingDirectory: String?
    public let kind: DevServerKind?
    /// The process's start, read with the list: stopping it later checks the PID still names this same process.
    public let stamp: ProcessStamp?
    /// What a server of no known kind answered to `GET /`; nil when it was not asked.
    public internal(set) var pageProbe: LocalPageProbe?

    public var id: Int32 { owner.pid }

    public init(owner: PortOwner, workingDirectory: String?, kind: DevServerKind?, stamp: ProcessStamp? = nil) {
        self.owner = owner
        self.stamp = stamp
        self.workingDirectory = workingDirectory.flatMap { LocalServers.isProjectFolderCandidate($0) ? $0 : nil }
        self.kind = kind
    }

    /// The first TCP port: the one a browser opens.
    public var webSocket: ListeningSocket? { owner.sockets.first { $0.transport == .tcp } }

    /// Whether a browser address is offered: for a recognized server that serves pages, or one of no known kind
    /// that answered with a page. Any other process (an editor's or a CLI's local port) is not assumed to answer HTTP.
    public var servesPages: Bool { kind.map(\.servesPages) ?? (pageProbe == .page) }
}

extension ListeningSocket {
    /// `http://localhost:PORT` for a TCP listener.
    public var localURL: URL? { transport == .tcp ? URL(string: "http://localhost:\(port)") : nil }

    /// The address another device on the network opens: the listener's own address, or `lanAddress` (this Mac's
    /// address on its main network) for a listener on every interface. Nil for loopback-only and UDP sockets.
    public func networkURL(lanAddress: String?) -> URL? {
        guard transport == .tcp, !isLocalOnly else { return nil }
        let host = ["*", "0.0.0.0", "::", ""].contains(address) ? lanAddress : address
        // A link-local IPv6 address needs a zone, which another device's browser cannot use. `lsof -nP` may print it
        // with the zone folded into the address (`fe80:4::1`) rather than after a `%`.
        guard let host, !host.isEmpty, !host.contains("%"), !host.lowercased().hasPrefix("fe80:") else { return nil }
        return URL(string: "http://\(host.contains(":") ? "[\(host)]" : host):\(port)")
    }
}

/// One look at the listening processes.
public struct LocalServerScan: Sendable {
    public let servers: [LocalServer]
    /// This Mac's address on its main network; nil when it has none.
    public let lanAddress: String?
    /// `ps` could not be run, so no server kind could be told.
    public let kindsUnknown: Bool

    public init(servers: [LocalServer], lanAddress: String?, kindsUnknown: Bool = false) {
        self.servers = servers
        self.lanAddress = lanAddress
        self.kindsUnknown = kindsUnknown
    }
}

public enum LocalServerScanError: Error, Equatable, LocalizedError {
    case timedOut
    case failed(Int32)
    case couldNotRun(String)

    public var errorDescription: String? {
        switch self {
        case .timedOut: String(localized: "lsof zaman aşımına uğradı.")
        case .failed(let status): String(localized: "lsof başarısız oldu (\(status)).")
        case .couldNotRun(let detail): detail
        }
    }
}

public enum LocalServers {
    /// Lists the current user's listening processes with their folder and kind, and this Mac's network address.
    /// `lsof` can block on a stale network mount and `ps` is one call for every process, so both run bounded.
    public static func scan(includeUDP: Bool) async throws(LocalServerScanError) -> LocalServerScan {
        let result: BoundedProcess.Result
        do {
            result = try await BoundedProcess.run("/usr/sbin/lsof", ListeningPorts.arguments(includeUDP: includeUDP), timeout: 15)
        } catch BoundedProcess.Failure.timedOut {
            throw .timedOut
        } catch {
            throw .couldNotRun(error.localizedDescription)
        }
        // lsof exits 1 when nothing matches; that is an empty list, not a failure.
        guard result.status == 0 || result.status == 1 else { throw .failed(result.status) }
        let owners = ListeningPorts.parse(result.output)
        // Start stamps first, right after lsof, so a PID reused later does not lend its start to the listed process.
        let stamps = Dictionary(owners.map { ($0.pid, DarwinProcessLineageReader.stamp(of: $0.pid)) }, uniquingKeysWith: { first, _ in first })
        let commandLines = await readCommandLines(of: owners.map(\.pid))
        let servers = await probePages(inspect(owners, commandLines: commandLines ?? [:], workingDirectory: BuildActivity.workingDirectory(of:),
                                               stamp: { stamps[$0] ?? nil }))
        return LocalServerScan(servers: servers, lanAddress: LocalNetwork.ipv4Address(), kindsUnknown: commandLines == nil && !owners.isEmpty)
    }

    public static func inspect(_ owners: [PortOwner], commandLines: [Int32: String],
                               workingDirectory: (pid_t) -> String?, stamp: (pid_t) -> ProcessStamp? = { _ in nil }) -> [LocalServer] {
        owners.map { owner in
            LocalServer(owner: owner, workingDirectory: workingDirectory(owner.pid),
                        kind: DevServerKind.detect(command: owner.command, commandLine: commandLines[owner.pid] ?? ""),
                        stamp: stamp(owner.pid))
        }
    }

    /// Whether to ask a listener for a page: of no known kind, running in a project folder, and reachable on this
    /// Mac's loopback. Others are named by their command line, or are an app's or the system's own port.
    public static func shouldProbe(_ server: LocalServer) -> Bool {
        guard server.kind == nil, server.workingDirectory != nil, let socket = server.webSocket else { return false }
        return socket.isLocalOnly || ["*", "0.0.0.0", "::", ""].contains(socket.address)
    }

    /// Asks each listener `shouldProbe` picks for a page, all at once; a process is asked once per start, port and
    /// `memory`.
    public static func probePages(_ servers: [LocalServer], memory: LocalPageProbeMemory = .shared,
                                  probe: @escaping @Sendable (Int) async -> LocalPageProbe = { await LocalPageProbe.probe(port: $0) })
        async -> [LocalServer] {
        let asked = await withTaskGroup(of: (Int, LocalPageProbe).self) { group in
            for (index, server) in servers.enumerated() where shouldProbe(server) {
                guard let port = server.webSocket?.port else { continue }
                let key = server.stamp.map { LocalPageProbeMemory.Key(stamp: $0, port: port) }
                group.addTask {
                    if let key, let known = await memory.answer(for: key) { return (index, known) }
                    let answer = await probe(port)
                    if let key, answer != .noAnswer { await memory.remember(answer, for: key) }
                    return (index, answer)
                }
            }
            return await group.reduce(into: [Int: LocalPageProbe]()) { $0[$1.0] = $1.1 }
        }
        return servers.enumerated().map { index, server in
            var server = server
            server.pageProbe = asked[index]
            return server
        }
    }

    /// Development servers worth listing next to projects, ordered by port: TCP listeners of a known kind, or
    /// running inside one of `projects` unless asked and found to have no page (an editor's bridge, an API; Ports
    /// still lists them).
    public static func developmentServers(_ servers: [LocalServer], projects: [String]) -> [LocalServer] {
        servers.filter { server in
            server.webSocket != nil
                && (server.kind != nil || (project(of: server, among: projects) != nil && server.pageProbe != .noPage))
        }
        .sorted { ($0.webSocket?.port ?? 0) < ($1.webSocket?.port ?? 0) }
    }

    /// Folders a process starts in without them being its project: temporary directories and the system's and
    /// apps' own storage.
    private static let nonProjectPrefixes = ["/tmp", "/private/tmp", "/var/folders", "/private/var/folders", "/var/tmp", "/private/var/tmp"]
    private static let nonProjectHomeFolders = ["Library/Containers", "Library/Group Containers", "Library/Application Support",
                                                "Library/Caches"]

    /// Whether `directory` can be shown as a project folder: not the file system root, a temporary location, or
    /// app and system storage under the home's Library.
    public static func isProjectFolderCandidate(_ directory: String, home: String = NSHomeDirectory()) -> Bool {
        func isInside(_ folder: String) -> Bool { directory == folder || directory.hasPrefix(folder + "/") }
        guard directory != "/" else { return false }
        let homeBase = home.hasSuffix("/") ? String(home.dropLast()) : home
        return !nonProjectPrefixes.contains(where: isInside) && !nonProjectHomeFolders.contains { isInside(homeBase + "/" + $0) }
    }

    /// The innermost project folder the server runs in.
    public static func project(of server: LocalServer, among projects: [String]) -> String? {
        guard let directory = server.workingDirectory else { return nil }
        return projects.filter { directory == $0 || directory.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }.max { $0.count < $1.count }
    }

    /// `ps -o pid=,args=` lines: "  123 /usr/bin/node vite".
    public static func parseCommandLines(_ output: String) -> [Int32: String] {
        var lines: [Int32: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let trimmed = line.drop { $0 == " " }
            guard let space = trimmed.firstIndex(of: " "), let pid = Int32(trimmed[..<space]) else { continue }
            lines[pid] = trimmed[space...].trimmingCharacters(in: .whitespaces)
        }
        return lines
    }

    /// The command lines of `pids`, or nil when `ps` could not run; the list then shows without the kinds and says
    /// so. Its exit status is not checked: `ps -p` exits 1 when one of the processes has exited meanwhile.
    static func readCommandLines(of pids: [Int32]) async -> [Int32: String]? {
        guard !pids.isEmpty else { return [:] }
        let list = pids.map(String.init).joined(separator: ",")
        do {
            return parseCommandLines(try await BoundedProcess.run("/bin/ps", ["-ww", "-o", "pid=,args=", "-p", list], timeout: 5).output)
        } catch {
            return nil
        }
    }

    /// Whether `stamp`, read when the server was listed, still names the process now found at its PID. Without a
    /// stamp nothing can be confirmed, so the answer is no.
    public static func isSameProcess(listed stamp: ProcessStamp?, startSeconds: UInt64, startMicroseconds: UInt64) -> Bool {
        guard let stamp else { return false }
        return stamp.startSeconds == startSeconds && stamp.startMicroseconds == startMicroseconds
    }
}
