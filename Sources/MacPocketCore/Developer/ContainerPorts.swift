import Foundation

/// One row of the port list: a process with its listening sockets, or a container whose published ports a container
/// engine's backend listens on for it.
public enum PortListEntry: Identifiable, Hashable, Sendable {
    case server(LocalServer)
    /// `engine` is the backend process holding the sockets; stopping the container leaves it running.
    case container(DockerContainer, sockets: [ListeningSocket], engine: LocalServer)

    public var id: String {
        switch self {
        case .server(let server): "pid:\(server.owner.pid)"
        case .container(let container, _, let engine): "pid:\(engine.owner.pid)/\(container.id)"
        }
    }

    public var sockets: [ListeningSocket] {
        switch self {
        case .server(let server): server.owner.sockets
        case .container(_, let sockets, _): sockets
        }
    }

    public var isExposed: Bool { sockets.contains { !$0.isLocalOnly } }
}

public enum ContainerPortAttribution {
    /// The port list with each container engine's backend split into its containers: a socket goes to the running
    /// container that publishes its port and transport, and the sockets no container claims stay with the engine's
    /// own row. Without a container list (docker missing or not answering) every server keeps its row.
    public static func entries(_ servers: [LocalServer], containers: [DockerContainer]?) -> [PortListEntry] {
        guard let containers else { return servers.map(PortListEntry.server) }
        let published = publishers(containers)
        return servers.flatMap { server -> [PortListEntry] in
            guard server.containerHost != nil else { return [.server(server)] }
            var claimed: [String: [ListeningSocket]] = [:]
            var order: [DockerContainer] = []
            var unclaimed: [ListeningSocket] = []
            for socket in server.owner.sockets {
                guard let container = published[Key(port: socket.port, transport: socket.transport)] else {
                    unclaimed.append(socket)
                    continue
                }
                if claimed[container.id] == nil { order.append(container) }
                claimed[container.id, default: []].append(socket)
            }
            var entries = order.map { PortListEntry.container($0, sockets: claimed[$0.id] ?? [], engine: server) }
            if !unclaimed.isEmpty {
                let owner = PortOwner(pid: server.owner.pid, command: server.owner.command, sockets: unclaimed)
                entries.append(.server(LocalServer(owner: owner, workingDirectory: server.workingDirectory, kind: server.kind, stamp: server.stamp)))
            }
            return entries
        }
    }

    private struct Key: Hashable {
        let port: Int
        let transport: ListeningSocket.Transport
    }

    /// Which running container publishes each host port; only a running container's ports are listened on.
    private static func publishers(_ containers: [DockerContainer]) -> [Key: DockerContainer] {
        var result: [Key: DockerContainer] = [:]
        for container in containers where container.state == .running || container.state == .paused {
            for port in container.ports {
                let transport: ListeningSocket.Transport? = switch port.transport {
                case .tcp: .tcp
                case .udp: .udp
                case .sctp: nil
                }
                guard let transport else { continue }
                result[Key(port: port.hostPort, transport: transport)] = result[Key(port: port.hostPort, transport: transport)] ?? container
            }
        }
        return result
    }
}
