import Foundation
import Testing
@testable import MacPocketCore

struct DevServerKindTests {
    @Test(arguments: [
        ("node", "node /Users/me/web/node_modules/.bin/vite --port 5173", DevServerKind.vite),
        ("node", "/opt/homebrew/bin/node /Users/me/web/node_modules/vite/bin/vite.js", .vite),
        ("node", "next-server (v14.2.3)", .next),
        ("node", "node /Users/me/site/node_modules/next/dist/server/lib/start-server.js", .next),
        ("node", "node /Users/me/site/node_modules/.bin/next dev -p 3001", .next),
        ("node", "node /Users/me/ui/node_modules/.bin/storybook dev -p 6006", .storybook),
        ("node", "node /Users/me/app/node_modules/.bin/react-native start", .metro),
        ("node", "node /Users/me/app/node_modules/.bin/expo start --dev-client", .metro),
        ("node", "node /Users/me/site/node_modules/.bin/astro dev --port 4321", .astro),
        ("node", "node /Users/me/site/node_modules/astro/astro.mjs preview", .astro),
        ("node", "node /Users/me/app/node_modules/.bin/nuxt dev", .nuxt),
        ("node", "node /Users/me/app/node_modules/nuxi/bin/nuxi.mjs dev --port 3001", .nuxt),
        ("node", "node /Users/me/shop/node_modules/.bin/remix vite:dev", .remix),
        ("node", "node /Users/me/shop/node_modules/.bin/remix-serve ./build/index.js", .remix),
        ("node", "node /Users/me/ng/node_modules/@angular/cli/bin/ng.js serve --port 4300", .angular),
        ("node", "node /Users/me/ng/node_modules/.bin/ng s", .angular),
        ("node", "node /Users/me/kit/node_modules/.bin/svelte-kit dev", .svelteKit),
        ("node", "node /Users/me/old/node_modules/.bin/webpack serve --mode development", .webpack),
        ("node", "node /Users/me/old/node_modules/webpack-dev-server/bin/webpack-dev-server.js", .webpack),
        ("node", "node /Users/me/old/node_modules/.bin/parcel src/index.html", .parcel),
        ("bun", "bun run dev", .bun),
        ("node", "node /Users/me/old/node_modules/.bin/parcel src/index.html --dist-dir build", .parcel),
        ("bun", "/Users/me/.bun/bin/bun --hot server.ts", .bun),
        ("bun", "bun --watch index.ts", .bun),
        ("node", "bun --bun /Users/me/web/node_modules/.bin/vite", .vite),
        ("ruby", "ruby bin/rails server -p 3000", .rails),
        ("ruby", "puma 6.4.2 (tcp://127.0.0.1:3000) [storefront]", .rails),
        ("Python", "/usr/bin/python3 manage.py runserver 0.0.0.0:8000", .django),
        ("Python", "/Users/me/.venv/bin/python /Users/me/.venv/bin/flask run --debug", .flask),
        ("ollama", "/Applications/Ollama.app/Contents/Resources/ollama serve", .ollama),
        ("LM Studio", "/Applications/LM Studio.app/Contents/MacOS/LM Studio", .lmStudio),
    ])
    func detectsTheServer(command: String, commandLine: String, kind: DevServerKind) {
        #expect(DevServerKind.detect(command: command, commandLine: commandLine) == kind)
    }

    @Test(arguments: [
        ("node", "node /Users/me/tools/server.js"),
        ("postgres", "/opt/homebrew/opt/postgresql@16/bin/postgres -D /opt/homebrew/var/postgresql@16"),
        ("Python", "python3 -m http.server 8000"),
        ("ruby", "ruby /Users/me/scripts/rails_helper_check.rb"),
        ("rapportd", ""),
        ("bun", "bun install"),
        ("bun", "bun test --watch"),
        ("node", "node /Users/me/old/node_modules/.bin/webpack --config server.js"),
        ("bun", "bun run build"),
        ("node", "node /Users/me/old/node_modules/.bin/parcel build src/index.html"),
        ("node", "node /Users/me/tools/ng-helper.js serve-docs"),
    ])
    func leavesOtherProcessesUnnamed(command: String, commandLine: String) {
        #expect(DevServerKind.detect(command: command, commandLine: commandLine) == nil)
    }

    @Test func modelServersAreNotOpenedAsPages() {
        #expect(DevServerKind.vite.servesPages)
        #expect(!DevServerKind.ollama.servesPages)
        #expect(!DevServerKind.lmStudio.servesPages)
    }

    @Test func metroHasNoPageButKeepsItsNetworkAddress() {
        #expect(!DevServerKind.metro.servesPages)
        #expect(DevServerKind.metro.isReachableFromNetwork)
        #expect(!DevServerKind.metro.hasBrowserPage)
        #expect(DevServerKind.ollama.hasBrowserPage, "a model server's root can still be opened by hand")
        #expect(!DevServerKind.ollama.isReachableFromNetwork)
    }
}

struct LocalServersTests {
    private func socket(_ address: String, _ port: Int, _ transport: ListeningSocket.Transport = .tcp) -> ListeningSocket {
        ListeningSocket(transport: transport, address: address, port: port, isIPv6: address.contains(":"))
    }

    @Test func localAndNetworkAddresses() {
        #expect(socket("127.0.0.1", 5173).localURL?.absoluteString == "http://localhost:5173")
        #expect(socket("*", 5353, .udp).localURL == nil)
        #expect(socket("127.0.0.1", 5173).networkURL(lanAddress: "192.168.1.20") == nil, "loopback is not reachable from the network")
        #expect(socket("*", 3000).networkURL(lanAddress: "192.168.1.20")?.absoluteString == "http://192.168.1.20:3000")
        #expect(socket("0.0.0.0", 8000).networkURL(lanAddress: nil) == nil, "no network, no address to show")
        #expect(socket("192.168.1.20", 8000).networkURL(lanAddress: "10.0.0.2")?.absoluteString == "http://192.168.1.20:8000")
        #expect(socket("fd00::5", 8000).networkURL(lanAddress: nil)?.absoluteString == "http://[fd00::5]:8000")
        #expect(socket("fe80::1%en0", 8000).networkURL(lanAddress: nil) == nil)
        #expect(socket("fe80:4::1", 8000).networkURL(lanAddress: nil) == nil, "lsof folds the zone into the address")
        #expect(socket("*", 5353, .udp).networkURL(lanAddress: "192.168.1.20") == nil)
    }

    @Test(arguments: [
        ("/", false), ("/tmp", false), ("/tmp/build-1", false), ("/private/tmp/x", false),
        ("/private/var/folders/ab/cd_ef/T/vite", false), ("/var/folders/ab/T", false),
        ("/Users/me/Library/Containers/com.app/Data", false), ("/Users/me/Library/Group Containers/g", false),
        ("/Users/me/Library/Application Support/Code/x", false), ("/Users/me/Library/Caches/pip", false),
        ("/Users/me/Projects/nextpress", true), ("/Users/me/Library", true), ("/Users/me/tmp/site", true),
        ("/Users/me/Library/ApplicationSupport", true), ("/tmpfiles/app", true), ("/opt/web", true),
    ])
    func projectFolderCandidates(directory: String, isProject: Bool) {
        #expect(LocalServers.isProjectFolderCandidate(directory, home: "/Users/me") == isProject)
    }

    @Test func serverInTemporaryFolderHasNoProject() {
        let owner = PortOwner(pid: 1, command: "node", sockets: [socket("*", 3000)])
        #expect(LocalServer(owner: owner, workingDirectory: "/private/tmp/scratch", kind: nil).workingDirectory == nil)
        #expect(LocalServer(owner: owner, workingDirectory: "/Users/me/Projects/web", kind: nil).workingDirectory == "/Users/me/Projects/web")
    }

    @Test func stoppingNeedsTheSameProcessThatWasListed() {
        let stamp = ProcessStamp(pid: 7, startSeconds: 100, startMicroseconds: 5)
        #expect(LocalServers.isSameProcess(listed: stamp, startSeconds: 100, startMicroseconds: 5))
        #expect(!LocalServers.isSameProcess(listed: stamp, startSeconds: 101, startMicroseconds: 5), "the PID was reused")
        #expect(!LocalServers.isSameProcess(listed: nil, startSeconds: 100, startMicroseconds: 5), "unknown is never the same")
    }

    @Test func commandLinesAreReadFromPs() {
        let output = "  412 /usr/bin/node /Users/me/web/node_modules/.bin/vite\n 9031 ruby bin/rails server\nnot a line\n"
        #expect(LocalServers.parseCommandLines(output) == [412: "/usr/bin/node /Users/me/web/node_modules/.bin/vite",
                                                          9031: "ruby bin/rails server"])
    }

    @Test func developmentServersAreKnownKindsOrRunInsideAProject() {
        let owners = [
            PortOwner(pid: 1, command: "node", sockets: [socket("127.0.0.1", 5173)]),
            PortOwner(pid: 2, command: "postgres", sockets: [socket("127.0.0.1", 5432)]),
            PortOwner(pid: 3, command: "node", sockets: [socket("*", 3000)]),
            PortOwner(pid: 4, command: "rapportd", sockets: [socket("*", 5353, .udp)]),
            PortOwner(pid: 5, command: "ollama", sockets: [socket("127.0.0.1", 11434)]),
        ]
        let servers = LocalServers.inspect(owners, commandLines: [1: "node node_modules/.bin/vite", 5: "ollama serve"]) { pid in
            [1: "/Users/me/Projects/web", 2: "/", 3: "/Users/me/Projects/api/src", 4: "/Users/me/Projects/api"][pid]
        }
        #expect(servers.first { $0.id == 2 }?.workingDirectory == nil, "the root folder says nothing about a project")
        let projects = ["/Users/me/Projects/api", "/Users/me/Projects/web", "/Users/me/Projects/web-old"]
        let listed = LocalServers.developmentServers(servers, projects: projects)
        #expect(listed.map(\.id) == [3, 1, 5], "UDP and unrelated listeners are left out, the rest by port")
        #expect(LocalServers.project(of: listed[0], among: projects) == "/Users/me/Projects/api")
        #expect(LocalServers.project(of: listed[1], among: projects) == "/Users/me/Projects/web", "web-old is a different folder")
        #expect(LocalServers.project(of: listed[2], among: projects) == nil)
    }

    @Test func onlyARecognizedPageServerOffersABrowserAddress() {
        let owners = [
            PortOwner(pid: 1, command: "node", sockets: [socket("127.0.0.1", 5173)]),
            PortOwner(pid: 2, command: "claude", sockets: [socket("127.0.0.1", 43210)]),
            PortOwner(pid: 3, command: "ollama", sockets: [socket("127.0.0.1", 11434)]),
        ]
        let servers = LocalServers.inspect(owners, commandLines: [1: "node node_modules/.bin/vite", 2: "claude", 3: "ollama serve"]) { _ in nil }
        #expect(servers.map(\.servesPages) == [true, false, false], "an unknown process is not assumed to answer HTTP; a model server answers an API")
    }
}

struct LocalServerStopNoticeTests {
    private func server(_ command: String, directory: String? = nil, kind: DevServerKind? = nil) -> LocalServer {
        let socket = ListeningSocket(transport: .tcp, address: "*", port: 3000, isIPv6: false)
        return LocalServer(owner: PortOwner(pid: 1, command: command, sockets: [socket]), workingDirectory: directory, kind: kind)
    }

    @Test(arguments: [
        ("com.docker.backend", ContainerHost.dockerDesktop), ("com.docker.back", .dockerDesktop),
        ("Docker\\x20Desktop", .dockerDesktop), ("Docker Desktop Helper", .dockerDesktop),
        ("OrbStack Helper", .orbStack), ("vmgr", .orbStack),
    ])
    func detectsTheContainerHost(command: String, host: ContainerHost) {
        #expect(ContainerHost.detect(command: command) == host)
    }

    @Test(arguments: ["node", "docker", "orb", "postgres", "dockerd-helper"])
    func otherProcessesAreNoContainerHost(command: String) {
        #expect(ContainerHost.detect(command: command) == nil)
    }

    @Test func containerNamesAreOnePerLine() {
        #expect(LocalServerStopNotice.parseContainerNames("web\n db \n\n  \ncache\n") == ["web", "db", "cache"])
        #expect(LocalServerStopNotice.parseContainerNames("").isEmpty)
    }

    @Test func consequenceNamesTheRunningContainers() {
        #expect(LocalServerStopNotice.consequence(of: .dockerDesktop, containers: ["web", "db"])
            == "Docker Desktop durur; 2 çalışan konteyner kapanır: web, db.")
        #expect(LocalServerStopNotice.consequence(of: .orbStack, containers: [])
            == "OrbStack durur; çalışan konteyner yok.")
        #expect(LocalServerStopNotice.consequence(of: .dockerDesktop, containers: ["a", "b", "c", "d", "e", "f", "g"])
            == "Docker Desktop durur; 7 çalışan konteyner kapanır: a, b, c, d, e ve 2 tane daha.")
    }

    @Test func unknownContainersGetASpecificDockerWarning() {
        let text = LocalServerStopNotice.consequence(of: .dockerDesktop, containers: nil)
        #expect(text.hasPrefix("Docker Desktop durur;"))
        #expect(text.contains("konteynerler kapanır"))
    }

    @Test func stopSubjectJoinsKindAndProject() {
        #expect(server("node", directory: "/Users/me/Projects/nextpress", kind: .next).stopSubject == "Next.js · nextpress")
        #expect(server("node", kind: .vite).stopSubject == "Vite")
        #expect(server("node", directory: "/Users/me/Projects/api").stopSubject == "api")
        #expect(server("node").stopSubject == nil)
    }
}
