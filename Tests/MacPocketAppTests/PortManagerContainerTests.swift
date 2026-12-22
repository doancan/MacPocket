import Foundation
import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Port Yöneticisi names the container behind a port the container engine holds, and stops only that container.
@MainActor
final class PortManagerContainerTests: XCTestCase {
    private static let engine = LocalServer(
        owner: PortOwner(pid: 9085, command: "com.docker.backend", sockets: [
            ListeningSocket(transport: .tcp, address: "127.0.0.1", port: 5432, isIPv6: false),
            ListeningSocket(transport: .tcp, address: "127.0.0.1", port: 6379, isIPv6: false),
        ]),
        workingDirectory: nil, kind: nil)
    private static let node = LocalServer(
        owner: PortOwner(pid: 41, command: "node", sockets: [ListeningSocket(transport: .tcp, address: "*", port: 5173, isIPv6: false)]),
        workingDirectory: nil, kind: .vite)

    private func model(_ servers: [LocalServer], docker: ScriptedDocker?) -> PortManagerModel {
        PortManagerModel(scan: { _ in LocalServerScan(servers: servers, lanAddress: nil) },
                         makeContainerClient: { docker.map { ContainerClient(runner: $0) } })
    }

    func testTheEnginesPortsAreListedUnderTheirContainers() async {
        let docker = ScriptedDocker()
        docker.reply("ps", output: ScriptedDocker.list)
        let ports = model([Self.engine], docker: docker)
        await ports.load()
        // shop-postgres-1 publishes 5432 and runs; shop-redis-1 is exited, so 6379 stays with the engine.
        XCTAssertEqual(ports.entries.count, 2)
        guard case .container(let container, let sockets, _) = ports.entries.first else { return XCTFail("no container row") }
        XCTAssertEqual(container.name, "shop-postgres-1")
        XCTAssertEqual(sockets.map(\.port), [5432])
        guard case .server(let leftover) = ports.entries.last else { return XCTFail("no engine row") }
        XCTAssertEqual(leftover.owner.ports, [6379])
        XCTAssertEqual(ports.servers, [Self.engine], "the scan itself is kept as it was")
    }

    func testDockerIsNotAskedWithoutAnEngineListener() async {
        let docker = ScriptedDocker()
        let ports = model([Self.node], docker: docker)
        await ports.load()
        XCTAssertEqual(ports.entries, [.server(Self.node)])
        XCTAssertTrue(docker.ran.isEmpty)
    }

    func testADockerThatDoesNotAnswerLeavesTodaysRow() async {
        let docker = ScriptedDocker()
        docker.fail("ps", .timedOut)
        let ports = model([Self.engine, Self.node], docker: docker)
        await ports.load()
        XCTAssertEqual(ports.entries, [.server(Self.engine), .server(Self.node)])
        let missing = model([Self.engine], docker: nil)
        await missing.load()
        XCTAssertEqual(missing.entries, [.server(Self.engine)])
    }

    func testStopStopsOnlyTheContainer() async throws {
        let docker = ScriptedDocker()
        docker.reply("ps", output: ScriptedDocker.list)
        let ports = model([Self.engine], docker: docker)
        await ports.load()
        guard case .container(let container, _, _) = ports.entries.first else { return XCTFail("no container row") }
        await ports.perform(.stop, on: container)
        XCTAssertTrue(docker.ran.contains(["stop", container.id]))
        XCTAssertFalse(docker.ran.contains { $0.contains("9085") }, "the engine is not touched")
        XCTAssertEqual(ports.notice?.tone, .success)
        XCTAssertEqual(docker.ran.last, ContainerParsers.listArguments, "the ports and containers are read again")
    }
}

/// Images of the port list with a container engine split into its containers, light and dark. Opt-in
/// (`MACPOCKET_RENDER_DIR`).
@MainActor
final class PortManagerContainerRenderTests: XCTestCase {
    func testContainerRowsRender() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let docker = ScriptedDocker()
        docker.reply("ps", output: ScriptedDocker.list.replacingOccurrences(of: #""State":"exited""#, with: #""State":"running""#)
            .replacingOccurrences(of: #""Ports":"""#, with: #""Ports":"127.0.0.1:6379->6379/tcp""#))
        let engine = LocalServer(owner: PortOwner(pid: 9085, command: "com.docker.backend", sockets: [
            ListeningSocket(transport: .tcp, address: "127.0.0.1", port: 5432, isIPv6: false),
            ListeningSocket(transport: .tcp, address: "127.0.0.1", port: 6379, isIPv6: false),
            ListeningSocket(transport: .tcp, address: "*", port: 9999, isIPv6: false),
        ]), workingDirectory: nil, kind: nil)
        let node = LocalServer(owner: PortOwner(pid: 41, command: "node", sockets: [ListeningSocket(transport: .tcp, address: "127.0.0.1", port: 5173, isIPv6: false)]),
                               workingDirectory: "/Users/dev/Projects/shop", kind: .vite)
        let ports = PortManagerModel(scan: { _ in LocalServerScan(servers: [node, engine], lanAddress: nil) },
                                     makeContainerClient: { ContainerClient(runner: docker) })
        await ports.load()
        XCTAssertEqual(ports.entries.count, 4)
        try PageRenderHarness.render(VStack(spacing: 0) {
            ForEach(Array(ports.entries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 { Divider() }
                switch entry {
                case .server(let server): PortOwnerRow(server: server, lanAddress: nil, stop: {}, share: { _ in })
                case .container(let container, let sockets, let engine):
                    ContainerPortRow(container: container, sockets: sockets, engine: engine, change: { _ in }, stopEngine: {}, showInContainers: {})
                }
            }
        }
        .padding(.horizontal, PocketSpacing.l)
        .pocketCard(padding: 0)
        .padding(PocketSpacing.xl)
        .environment(\.pocketTint, PocketPage.network.tint)
        .buttonStyle(.pocketSecondary), name: "port-manager-containers", into: directory,
        variants: [PageRenderHarness.Variant(name: "light", width: 1_000, height: 420, dark: false),
                   PageRenderHarness.Variant(name: "dark", width: 1_000, height: 420, dark: true),
                   PageRenderHarness.Variant(name: "narrow", width: 720, height: 420, dark: false)])
    }
}
