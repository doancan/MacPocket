import Foundation
import Testing
@testable import MacPocketCore

/// `ps-captured.jsonl` and `stats-captured.jsonl` are real output of Docker 29.10 (Docker Desktop) with project names
/// and paths replaced. That Mac published only loopback TCP ports and had no exited, paused or restarting container,
/// so `ps-documented.jsonl` is written in Docker's documented format for those (dual-stack, ranges, UDP, unpublished
/// ports) and ends with a line that is not JSON.
enum DockerFixtures {
    static func text(_ name: String) -> String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Docker/" + name)
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
}

/// Answers docker from fixtures and records what would have run; nothing runs docker on this Mac.
final class FakeDocker: DockerRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [[String]] = []
    var replies: [String: BoundedProcess.Result] = [:]
    var failure: ContainerCommandError?

    var ran: [[String]] { lock.withLock { calls } }

    func run(_ arguments: [String], timeout: TimeInterval) async throws(ContainerCommandError) -> BoundedProcess.Result {
        try reply(arguments)
    }

    func runMerged(_ arguments: [String], timeout: TimeInterval) async throws(ContainerCommandError) -> BoundedProcess.Result {
        try reply(arguments)
    }

    private func reply(_ arguments: [String]) throws(ContainerCommandError) -> BoundedProcess.Result {
        lock.withLock { calls.append(arguments) }
        if let failure { throw failure }
        return replies[arguments.first ?? ""] ?? BoundedProcess.Result(status: 0, output: "", errorOutput: "")
    }
}

struct ContainerParserTests {
    @Test func readsTheCapturedList() throws {
        let containers = try #require(ContainerParsers.containers(DockerFixtures.text("ps-captured.jsonl")))
        #expect(containers.map(\.name) == ["blog-dev-b36cff9d3274", "shop-postgres-1", "shop-redis-1"])
        let postgres = containers[1]
        #expect(postgres.id == "8da0764e251d29e6352530add868afb61e66fc57e4eef3d8e5908fd5c67f2a03")
        #expect(postgres.shortID == "8da0764e251d")
        #expect(postgres.image == "postgres:18-alpine")
        #expect(postgres.state == .running)
        #expect(postgres.status == "Up 2 days (healthy)")
        #expect(!postgres.isUnhealthy)
        #expect(postgres.composeProject == "shop")
        #expect(postgres.composeService == "postgres")
        #expect(postgres.ports == [ContainerPort(hostAddress: "127.0.0.1", hostPort: 5432, containerPort: 5432, transport: .tcp)])
        #expect(postgres.ports.allSatisfy { $0.isLocalOnly })
        #expect(postgres.canStop && !postgres.canStart)
    }

    @Test func aContainerWithoutComposeLabelsHasNoProject() throws {
        let created = try #require(ContainerParsers.containers(DockerFixtures.text("ps-captured.jsonl"))?.first)
        #expect(created.composeProject == nil)
        #expect(created.state == .created)
        #expect(created.image == "postgres:18", "the digest is dropped")
        #expect(created.ports.isEmpty)
        #expect(created.canStart && !created.canStop)
    }

    @Test func readsTheDocumentedStatesAndPorts() throws {
        let containers = try #require(ContainerParsers.containers(DockerFixtures.text("ps-documented.jsonl")))
        #expect(containers.count == 4, "the line that is not JSON is skipped")
        let web = containers[0]
        #expect(web.isUnhealthy)
        #expect(web.ports.map(\.hostPort) == [5353, 8080, 8443, 8444])
        #expect(web.ports.first { $0.hostPort == 5353 }?.transport == .udp)
        #expect(web.ports.first { $0.hostPort == 8444 }?.containerPort == 444)
        #expect(web.ports.first { $0.hostPort == 8080 }?.isLocalOnly == false)
        #expect(containers[1].state == .exited && containers[1].canStart)
        #expect(containers[2].state == .paused && containers[2].canStop)
        #expect(containers[3].state == .restarting && containers[3].canStop)
        #expect(containers[3].composeProject == nil)
    }

    @Test func emptyOutputIsAnEmptyListAndUnreadableOutputIsNot() {
        #expect(ContainerParsers.containers("") == [])
        #expect(ContainerParsers.containers("\n") == [])
        #expect(ContainerParsers.containers("Error: something else\n") == nil)
    }

    @Test func readsPortsInEveryPublishedForm() {
        #expect(ContainerParsers.ports(":::8080->80/tcp, 0.0.0.0:8080->80/tcp").count == 1, "IPv4 and IPv6 twins are one port")
        #expect(ContainerParsers.ports("[::1]:3000->3000/tcp").first?.isLocalOnly == true)
        #expect(ContainerParsers.ports("80/tcp, 443/tcp").isEmpty, "exposed but not published")
        #expect(ContainerParsers.ports("0.0.0.0:7000-7002->7000-7002/tcp").map(\.hostPort) == [7000, 7001, 7002])
        #expect(ContainerParsers.ports("0.0.0.0:1-60000->1-60000/tcp").count == ContainerParsers.portRangeLimit)
        #expect(ContainerParsers.ports("0.0.0.0:x->80/tcp").isEmpty)
    }

    @Test func readsTheCapturedUsage() throws {
        let usage = ContainerParsers.usage(DockerFixtures.text("stats-captured.jsonl"))
        let postgres = try #require(usage["8da0764e251d29e6352530add868afb61e66fc57e4eef3d8e5908fd5c67f2a03"])
        #expect(postgres.cpuPercent == 1.24)
        #expect(postgres.memoryBytes == 405 * 1_048_576)
        #expect(postgres.memoryLimitBytes == Int64(7.748 * 1_073_741_824))
        #expect(usage.count == 2)
    }

    @Test func readsSizesAndPercentagesTheSameInEveryRegion() {
        #expect(ContainerParsers.bytes("906kB") == 906_000)
        #expect(ContainerParsers.bytes("0B") == 0)
        #expect(ContainerParsers.bytes("1.5GiB") == 1_610_612_736)
        #expect(ContainerParsers.bytes("--") == nil)
        #expect(ContainerParsers.percent("12.50%") == 12.5)
        #expect(ContainerParsers.percent("--") == nil)
    }

    @Test func groupsByComposeProjectWithStandaloneContainersLast() throws {
        let containers = try #require(ContainerParsers.containers(DockerFixtures.text("ps-captured.jsonl") + DockerFixtures.text("ps-documented.jsonl")))
        let groups = ContainerGroup.grouping(containers)
        #expect(groups.map(\.project) == ["blog", "shop", nil])
        #expect(groups[0].containers.map(\.name) == ["blog-web-1", "blog-worker-1"])
        #expect(groups[0].runningCount == 1)
        #expect(groups[0].startable.map(\.name) == ["blog-worker-1"])
        #expect(groups[2].containers.map(\.name) == ["blog-dev-b36cff9d3274", "flaky", "scratch"])
        #expect(groups[2].id == "standalone")
    }

    @Test func readsLogsWithTheirTimeAndWithoutColourCodes() throws {
        let output = """
        2026-12-18T00:07:54.391336167Z \u{1B}[32mLOG:\u{1B}[0m  checkpoint starting: time
        2026-12-18T00:07:55Z plain line\r
        2026-12-18T00:07:56.5Z 10%\r50%\r100%
        not timestamped

        """
        let lines = ContainerParsers.logLines(output)
        #expect(lines.map(\.text) == ["LOG:  checkpoint starting: time", "plain line", "100%", "not timestamped"])
        #expect(lines.map(\.id) == [0, 1, 2, 3])
        let first = try #require(lines[0].date)
        let expected = try Date("2026-12-18T00:07:54Z", strategy: .iso8601)
        #expect(first == expected)
        #expect(lines[3].date == nil)
    }

    @Test func keepsOnlyTheLastLinesAndCutsLongOnes() {
        let output = (1...250).map { "2026-12-18T00:00:00Z line \($0)" }.joined(separator: "\n")
        let lines = ContainerParsers.logLines(output)
        #expect(lines.count == 200)
        #expect(lines.first?.text == "line 51")
        let long = ContainerParsers.logLines(String(repeating: "x", count: 5_000))
        #expect(long.first?.text.count == ContainerParsers.logLineLimit + 1)
    }

    @Test func tellsTheEngineFromTheContext() {
        #expect(ContainerHost(context: "desktop-linux") == .dockerDesktop)
        #expect(ContainerHost(context: "orbstack") == .orbStack)
        #expect(ContainerHost(context: "colima-arm") == .colima)
        #expect(ContainerHost(context: "default") == nil)
        #expect(ContainerHost.colima.bundleIdentifier == nil)
    }
}

struct ContainerClientTests {
    @Test func listsContainersAndUsage() async throws {
        let docker = FakeDocker()
        docker.replies = ["ps": .init(status: 0, output: DockerFixtures.text("ps-captured.jsonl"), errorOutput: ""),
                          "stats": .init(status: 0, output: DockerFixtures.text("stats-captured.jsonl"), errorOutput: "")]
        let client = ContainerClient(runner: docker)
        #expect(try await client.containers().count == 3)
        #expect(try await client.usage().count == 2)
        #expect(docker.ran.first == ContainerParsers.listArguments)
    }

    @Test func anEngineThatIsNotRunningIsToldApart() async {
        let docker = FakeDocker()
        docker.replies["ps"] = .init(status: 1, output: "", errorOutput: """
        failed to connect to the docker API at unix:///Users/dev/.docker/run/docker.sock; check if the path is correct and if the daemon is running: dial unix /Users/dev/.docker/run/docker.sock: connect: no such file or directory
        """)
        await #expect(throws: ContainerCommandError.engineNotRunning) { try await ContainerClient(runner: docker).containers() }
        docker.replies["ps"] = .init(status: 1, output: "", errorOutput: "Cannot connect to the Docker daemon at unix:///var/run/docker.sock. Is the docker daemon running?\n")
        await #expect(throws: ContainerCommandError.engineNotRunning) { try await ContainerClient(runner: docker).containers() }
        docker.replies["ps"] = .init(status: 1, output: "", errorOutput: "permission denied\nError response from daemon: boom\n")
        await #expect(throws: ContainerCommandError.failed("Error response from daemon: boom")) { try await ContainerClient(runner: docker).containers() }
        docker.replies["ps"] = .init(status: 0, output: "unexpected\n", errorOutput: "")
        await #expect(throws: ContainerCommandError.malformed) { try await ContainerClient(runner: docker).containers() }
    }

    @Test func actsOnContainersByTheirIDsInOneCall() async throws {
        let docker = FakeDocker()
        let containers = try #require(ContainerParsers.containers(DockerFixtures.text("ps-captured.jsonl")))
        try await ContainerClient(runner: docker).perform(.stop, on: Array(containers.suffix(2)))
        #expect(docker.ran == [["stop", containers[1].id, containers[2].id]])
        try await ContainerClient(runner: docker).perform(.start, on: [])
        #expect(docker.ran.count == 1, "nothing to do runs nothing")
    }

    @Test func neverPassesSomethingThatIsNotAnID() async {
        let docker = FakeDocker()
        let odd = DockerContainer(id: "--all", name: "x", image: "", state: .running, status: "")
        await #expect(throws: ContainerCommandError.malformed) { try await ContainerClient(runner: docker).perform(.stop, on: [odd]) }
        await #expect(throws: ContainerCommandError.malformed) { try await ContainerClient(runner: docker).logs(of: odd) }
        #expect(docker.ran.isEmpty)
        #expect(ContainerClient.isContainerID("8da0764e251d"))
        #expect(!ContainerClient.isContainerID("8DA0764E251D"))
        #expect(!ContainerClient.isContainerID("abc"))
    }

    @Test func readsLogsFromTheMergedOutput() async throws {
        let docker = FakeDocker()
        let id = "9f866ae08e8bb42e668dbb14cacff60730a2f49db05258828c4029a3efb0f1f6"
        docker.replies["logs"] = .init(status: 0, output: "2026-12-15T11:00:13.175004250Z * Ready to accept connections tcp\n", errorOutput: "")
        let container = DockerContainer(id: id, name: "shop-redis-1", image: "redis:8-alpine", state: .running, status: "Up")
        let lines = try await ContainerClient(runner: docker).logs(of: container)
        #expect(lines.map(\.text) == ["* Ready to accept connections tcp"])
        #expect(docker.ran == [["logs", "--tail", "200", "--timestamps", id]])
        docker.replies["logs"] = .init(status: 1, output: "Error response from daemon: No such container: \(id)\n", errorOutput: "")
        await #expect(throws: ContainerCommandError.failed("Error response from daemon: No such container: \(id)")) {
            try await ContainerClient(runner: docker).logs(of: container)
        }
    }

    @Test func readsTheCurrentEngine() async {
        let docker = FakeDocker()
        docker.replies["context"] = .init(status: 0, output: "orbstack\n", errorOutput: "")
        #expect(await ContainerClient(runner: docker).currentEngine() == .orbStack)
        docker.failure = .timedOut
        #expect(await ContainerClient(runner: docker).currentEngine() == nil)
    }

    @Test func stoppingManyContainersGetsMoreTimeButNotForever() {
        #expect(ContainerAction.stop.timeout(count: 1) == 42)
        #expect(ContainerAction.stop.timeout(count: 100) == 300)
        #expect(ContainerAction.start.timeout(count: 2) == 40)
    }
}

/// The real docker on this Mac. Reading is opt-in (`MACPOCKET_LIVE_DOCKER=1`); the stop, start and restart cycle runs
/// only on a container named in `MACPOCKET_LIVE_DOCKER_CONTAINER`, which should be a disposable one.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MACPOCKET_LIVE_DOCKER"] == "1", "Set MACPOCKET_LIVE_DOCKER=1 to read this Mac's containers"))
struct ContainerLiveTests {
    @Test func readsThisMacsContainers() async throws {
        let runner = try #require(DockerProcessRunner.located(), "docker is not installed")
        let client = ContainerClient(runner: runner)
        let containers = try await client.containers()
        // An independent count of the same engine: docker's own list of IDs.
        let ids = try await runner.run(["ps", "--all", "--quiet", "--no-trunc"], timeout: 15).output
            .split(whereSeparator: \.isNewline).map(String.init)
        #expect(Set(containers.map(\.id)) == Set(ids))
        let usage = try await client.usage()
        #expect(Set(usage.keys) == Set(containers.filter { $0.state == .running }.map(\.id)))
    }

    @Test func stopsStartsAndRestartsTheNamedContainer() async throws {
        let name = try #require(ProcessInfo.processInfo.environment["MACPOCKET_LIVE_DOCKER_CONTAINER"], "no disposable container named")
        let runner = try #require(DockerProcessRunner.located())
        let client = ContainerClient(runner: runner)
        func current() async throws -> DockerContainer { try #require(try await client.containers().first { $0.name == name }) }
        try await client.perform(.stop, on: [current()])
        #expect(try await current().state == .exited)
        try await client.perform(.start, on: [current()])
        #expect(try await current().state == .running)
        try await client.perform(.restart, on: [current()])
        #expect(try await current().state == .running)
        #expect(!(try await client.logs(of: current())).isEmpty)
    }
}
