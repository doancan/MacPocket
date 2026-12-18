import Foundation
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Answers docker with fixed output for the Konteynerler tab; nothing runs docker on this Mac.
final class ScriptedDocker: DockerRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [[String]] = []
    private var replies: [String: Result<BoundedProcess.Result, ContainerCommandError>] = [:]

    var ran: [[String]] { lock.withLock { calls } }

    func reply(_ command: String, status: Int32 = 0, output: String = "", error: String = "") {
        lock.withLock { replies[command] = .success(.init(status: status, output: output, errorOutput: error)) }
    }

    func fail(_ command: String, _ error: ContainerCommandError) {
        lock.withLock { replies[command] = .failure(error) }
    }

    func run(_ arguments: [String], timeout: TimeInterval) async throws(ContainerCommandError) -> BoundedProcess.Result {
        try answer(arguments)
    }

    func runMerged(_ arguments: [String], timeout: TimeInterval) async throws(ContainerCommandError) -> BoundedProcess.Result {
        try answer(arguments)
    }

    private func answer(_ arguments: [String]) throws(ContainerCommandError) -> BoundedProcess.Result {
        let reply = lock.withLock {
            calls.append(arguments)
            return replies[arguments.first ?? ""]
        }
        switch reply {
        case .success(let result): return result
        case .failure(let error): throw error
        case nil: return .init(status: 0, output: "", errorOutput: "")
        }
    }

    static let list = """
    {"container":{"ID":"8da0764e251d29e6352530add868afb61e66fc57e4eef3d8e5908fd5c67f2a03","Names":"shop-postgres-1","Image":"postgres:18-alpine","State":"running","Status":"Up 2 days (healthy)","Ports":"127.0.0.1:5432->5432/tcp"},"project":"shop","service":"postgres"}
    {"container":{"ID":"9f866ae08e8bb42e668dbb14cacff60730a2f49db05258828c4029a3efb0f1f6","Names":"shop-redis-1","Image":"redis:8-alpine","State":"exited","Status":"Exited (0) 3 hours ago","Ports":""},"project":"shop","service":"redis"}
    {"container":{"ID":"aaaaaaaaaaaa1111111111111111111111111111111111111111111111111111","Names":"scratch","Image":"alpine:3.22","State":"running","Status":"Up 5 minutes","Ports":""},"project":"","service":""}
    """
    static let stats = """
    {"Container":"8da0764e251d29e6352530add868afb61e66fc57e4eef3d8e5908fd5c67f2a03","CPUPerc":"1.24%","MemUsage":"405MiB / 7.748GiB"}
    """
}

@MainActor
final class ContainersModelTests: XCTestCase {
    private func model(_ docker: ScriptedDocker?, installed: Set<String> = [], opened: @escaping @MainActor (URL) async -> Bool = { _ in true })
        -> ContainersModel {
        ContainersModel(makeClient: { docker.map { ContainerClient(runner: $0) } },
                        applicationURL: { host in
                            host.bundleIdentifier.flatMap { installed.contains($0) ? URL(fileURLWithPath: "/Applications/\($0).app") : nil }
                        },
                        openApplication: opened)
    }

    func testListsContainersByProjectWithTheirUsage() async {
        let docker = ScriptedDocker()
        docker.reply("ps", output: ScriptedDocker.list)
        docker.reply("stats", output: ScriptedDocker.stats)
        let model = model(docker)
        await model.load()
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertEqual(model.groups.map(\.project), ["shop", nil])
        XCTAssertEqual(model.usage["8da0764e251d29e6352530add868afb61e66fc57e4eef3d8e5908fd5c67f2a03"]?.cpuPercent, 1.24)
        XCTAssertFalse(model.refreshing)
    }

    func testNoDockerToolIsItsOwnState() async {
        let model = model(nil)
        await model.load()
        XCTAssertEqual(model.phase, .dockerMissing)
    }

    func testAStoppedEngineOffersTheAppItsContextNames() async {
        let docker = ScriptedDocker()
        docker.reply("ps", status: 1, error: "Cannot connect to the Docker daemon at unix:///var/run/docker.sock. Is the docker daemon running?")
        docker.reply("context", output: "orbstack\n")
        let model = model(docker, installed: ["com.docker.docker", "dev.kdrag0n.MacVirt"])
        await model.load()
        XCTAssertEqual(model.phase, .engineStopped(.orbStack))
        XCTAssertEqual(model.engineToOpen, .orbStack)
    }

    func testColimaAndMissingAppsOfferNoApp() async {
        let docker = ScriptedDocker()
        docker.reply("ps", status: 1, error: "failed to connect to the docker API at unix:///x.sock")
        docker.reply("context", output: "colima\n")
        let colima = model(docker, installed: ["com.docker.docker"])
        await colima.load()
        XCTAssertEqual(colima.phase, .engineStopped(.colima))
        XCTAssertNil(colima.engineToOpen)

        docker.reply("context", output: "default\n")
        let unknown = model(docker, installed: ["com.docker.docker"])
        await unknown.load()
        XCTAssertEqual(unknown.engineToOpen, .dockerDesktop, "an unknown context falls back to the installed app")
        let nothing = model(docker)
        await nothing.load()
        XCTAssertNil(nothing.engineToOpen)
    }

    func testAFailedRefreshKeepsTheList() async {
        let docker = ScriptedDocker()
        docker.reply("ps", output: ScriptedDocker.list)
        let model = model(docker)
        await model.load()
        docker.fail("ps", .timedOut)
        await model.load()
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertEqual(model.groups.flatMap(\.containers).count, 3)
        XCTAssertEqual(model.notice?.tone, .warning)
    }

    func testAnActionRunsOnceAndReadsTheStateAgain() async throws {
        let docker = ScriptedDocker()
        docker.reply("ps", output: ScriptedDocker.list)
        let model = model(docker)
        await model.load()
        let shop = try XCTUnwrap(model.groups.first)
        await model.perform(.stop, on: shop.stoppable, subject: "shop", isProject: true)
        XCTAssertTrue(docker.ran.contains(["stop", "8da0764e251d29e6352530add868afb61e66fc57e4eef3d8e5908fd5c67f2a03"]))
        XCTAssertEqual(docker.ran.last?.first, "stats", "the list and its usage are read again")
        XCTAssertEqual(model.notice?.tone, .success)
        XCTAssertTrue(model.busy.isEmpty)
    }

    func testAFailedActionSaysWhyAndStillRefreshes() async throws {
        let docker = ScriptedDocker()
        docker.reply("ps", output: ScriptedDocker.list)
        let model = model(docker)
        await model.load()
        docker.reply("start", status: 1, error: "Error response from daemon: driver failed programming external connectivity: port is already allocated\n")
        let redis = try XCTUnwrap(model.groups.first?.startable.first)
        let before = docker.ran.count
        await model.perform(.start, on: [redis], subject: redis.name, isProject: false)
        XCTAssertEqual(model.notice?.tone, .warning)
        XCTAssertTrue(model.notice?.text.contains("port is already allocated") == true)
        XCTAssertTrue(docker.ran[before...].contains { $0.first == "ps" })
    }

    func testOpeningTheEngineWaitsUntilItAnswers() async {
        let docker = ScriptedDocker()
        docker.reply("ps", status: 1, error: "Cannot connect to the Docker daemon. Is the docker daemon running?")
        docker.reply("context", output: "desktop-linux\n")
        var opened: [URL] = []
        let model = model(docker, installed: ["com.docker.docker"], opened: { url in
            opened.append(url)
            docker.reply("ps", output: ScriptedDocker.list)
            return true
        })
        await model.load()
        await model.startEngine(.dockerDesktop)
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertNil(model.startingEngine)
    }
}
