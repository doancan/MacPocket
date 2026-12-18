import Foundation
import Testing
@testable import MacPocketCore

/// The listeners `lsof` reported on the Mac the docker fixtures come from: Docker Desktop's backend (PID 9085) held
/// 5432 and 6379 for the two compose containers; 9999 and a node server are added around them.
struct ContainerPortAttributionTests {
    private static func socket(_ port: Int, _ transport: ListeningSocket.Transport = .tcp, address: String = "127.0.0.1") -> ListeningSocket {
        ListeningSocket(transport: transport, address: address, port: port, isIPv6: false)
    }

    private static let engine = LocalServer(owner: PortOwner(pid: 9085, command: "com.docker.backend",
                                                             sockets: [socket(5432), socket(6379), socket(9999)]),
                                            workingDirectory: nil, kind: nil)
    private static let node = LocalServer(owner: PortOwner(pid: 41, command: "node", sockets: [socket(5173, address: "*")]),
                                          workingDirectory: "/Users/dev/Projects/shop", kind: .vite)

    private static func containers() throws -> [DockerContainer] {
        try #require(ContainerParsers.containers(DockerFixtures.text("ps-captured.jsonl")))
    }

    @Test func splitsTheEngineIntoItsContainersAndKeepsTheRest() throws {
        let entries = ContainerPortAttribution.entries([Self.node, Self.engine], containers: try Self.containers())
        #expect(entries.count == 4)
        guard case .server(let node) = entries[0], case .container(let postgres, let postgresSockets, let engine) = entries[1],
              case .container(let redis, let redisSockets, _) = entries[2], case .server(let leftover) = entries[3] else {
            Issue.record("unexpected entries: \(entries.map(\.id))")
            return
        }
        #expect(node == Self.node)
        #expect(postgres.name == "shop-postgres-1" && postgresSockets.map(\.port) == [5432])
        #expect(redis.name == "shop-redis-1" && redisSockets.map(\.port) == [6379])
        #expect(engine == Self.engine, "the container keeps the whole engine for the engine's own stop")
        #expect(leftover.owner.pid == 9085 && leftover.owner.ports == [9999])
        #expect(Set(entries.map(\.id)).count == entries.count, "every row has its own identity")
    }

    @Test func anEngineWhoseEveryPortIsAContainersHasNoRowOfItsOwn() throws {
        let engine = LocalServer(owner: PortOwner(pid: 9085, command: "com.docker.backend", sockets: [Self.socket(5432)]),
                                 workingDirectory: nil, kind: nil)
        let entries = ContainerPortAttribution.entries([engine], containers: try Self.containers())
        #expect(entries.map(\.id) == ["pid:9085/8da0764e251d29e6352530add868afb61e66fc57e4eef3d8e5908fd5c67f2a03"])
    }

    @Test func withoutAContainerListEveryServerKeepsItsRow() {
        let entries = ContainerPortAttribution.entries([Self.node, Self.engine], containers: nil)
        #expect(entries == [.server(Self.node), .server(Self.engine)])
    }

    @Test func onlyARunningContainerOfTheSameTransportClaimsAPort() {
        let stopped = DockerContainer(id: String(repeating: "a", count: 64), name: "old", image: "x", state: .exited, status: "",
                                      ports: [ContainerPort(hostAddress: "0.0.0.0", hostPort: 9999, containerPort: 80, transport: .tcp)])
        let udp = DockerContainer(id: String(repeating: "b", count: 64), name: "dns", image: "x", state: .running, status: "",
                                  ports: [ContainerPort(hostAddress: "0.0.0.0", hostPort: 5432, containerPort: 53, transport: .udp)])
        let entries = ContainerPortAttribution.entries([Self.engine], containers: [stopped, udp])
        #expect(entries == [.server(Self.engine)])
    }

    @Test func aProcessThatIsNotAnEngineIsNeverSplit() throws {
        // A container publishing 5173 does not take a node server's port: only an engine's backend listens for containers.
        let web = DockerContainer(id: String(repeating: "c", count: 64), name: "web", image: "x", state: .running, status: "",
                                  ports: [ContainerPort(hostAddress: "0.0.0.0", hostPort: 5173, containerPort: 80, transport: .tcp)])
        #expect(ContainerPortAttribution.entries([Self.node], containers: [web]) == [.server(Self.node)])
    }

    @Test func anExposedContainerPortIsExposed() {
        let web = DockerContainer(id: String(repeating: "d", count: 64), name: "web", image: "x", state: .running, status: "",
                                  ports: [ContainerPort(hostAddress: "0.0.0.0", hostPort: 8080, containerPort: 80, transport: .tcp)])
        let engine = LocalServer(owner: PortOwner(pid: 7, command: "com.docker.backend", sockets: [Self.socket(8080, address: "*")]),
                                 workingDirectory: nil, kind: nil)
        let entries = ContainerPortAttribution.entries([engine], containers: [web])
        #expect(entries.first?.isExposed == true)
    }
}
