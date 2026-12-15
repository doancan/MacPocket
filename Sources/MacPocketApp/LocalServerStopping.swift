import MacPocketCore

/// Stopping a listening server, the same way from Ağ › Portlar and from Geliştirici › Projeler.
@MainActor
enum LocalServerStopping {
    enum Outcome: Equatable {
        /// The signal was sent; `PocketModel.signalStatus` says whether the process exited.
        case signalled
        /// The process is gone or belongs to another user; the list is out of date.
        case gone
        /// The listed process carried no start time, so the PID could not be checked; nothing was sent.
        case unidentified
        /// The PID now names another process; nothing was sent.
        case reused
    }

    /// What stopping `server` ends, for the confirmation. A container engine's own list of running containers is read
    /// first (a few seconds at most) so the confirmation can name them.
    static func consequence(of server: LocalServer) async -> String {
        if let host = server.containerHost {
            let containers = await LocalServerStopNotice.runningContainers()
            return LocalServerStopNotice.consequence(of: host, containers: containers)
        }
        return server.kind?.stopConsequence ?? String(localized: "Kaydedilmemiş veriler kaybolabilir.")
    }

    /// Signals the server's process after checking that its PID still names the process that was listed: a PID can be
    /// reused after a process exits. The result is also written to `model.signalStatus`.
    static func stop(_ server: LocalServer, force: Bool, model: PocketModel) async -> Outcome {
        let owner = server.owner
        await model.refresh(includeProcesses: true)
        guard let entry = model.processes.first(where: { $0.pid == owner.pid }) else {
            model.signalStatus = String(localized: "PID \(owner.pid) artık çalışmıyor veya başka bir kullanıcıya ait.")
            return .gone
        }
        guard server.stamp != nil else {
            model.signalStatus = String(localized: "PID \(owner.pid) sürecinin kimliği okunamadı; durdurulmadı.")
            return .unidentified
        }
        guard LocalServers.isSameProcess(listed: server.stamp, startSeconds: entry.identity.startSeconds,
                                         startMicroseconds: entry.identity.startMicroseconds) else {
            model.signalStatus = String(localized: "PID \(owner.pid) artık başka bir süreç; durdurulmadı. Liste yenilendi.")
            return .reused
        }
        await model.terminate(entry, force: force)
        return .signalled
    }
}
