import AppKit
import Darwin
import MacPocketCore
import Synchronization

/// Reads the system for the guard. The process table, the lineage table (to find each app's helpers) and the
/// simulators are read off the main thread; only the running-app list comes from NSWorkspace on the main thread.
@MainActor
final class ForgottenSystemSampler: ForgottenSampling {
    /// A sampler of its own: the process list's monitor keeps a 30 s baseline for its own refresh rate, and sharing
    /// it would make both sets of percentages wrong. Two intervals of slack, after which a baseline is stale.
    private let monitor = ProcessMonitor(maximumSampleGap: ForgottenGuardService.sampleInterval * 2.5)
    private let discovery: any SimulatorDiscovering = DarwinSimulatorDiscovery()
    /// The devices behind the `launchd_sim` processes last seen; read again only when those change.
    private var simulatorCache: (roots: Set<ProcessIdentity>, devices: [BootedSimulator]) = ([], [])

    static let simulatorBundleID = "com.apple.iphonesimulator"
    static let xcodeBundleID = "com.apple.dt.Xcode"

    /// MacPocket's own bundle (the development build runs from its build folder).
    static var protectedPaths: [String] { [Bundle.main.bundlePath + "/"] }

    private struct App: Sendable {
        let pid: pid_t
        let name: String
        let bundleID: String?
        let bundlePath: String?
    }

    func sample() async -> ForgottenSample? {
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> App? in
            guard app.activationPolicy == .regular, !app.isTerminated else { return nil }
            return App(pid: app.processIdentifier, name: app.localizedName ?? app.bundleIdentifier ?? "",
                       bundleID: app.bundleIdentifier, bundlePath: app.bundleURL?.resolvingSymlinksInPath().path)
        }
        let onBattery = PowerInspector.isOnBatteryPower()
        let monitor = monitor
        let clock = ContinuousClock()
        let started = clock.now
        let read: (ProcessSnapshot, [ProcessLineage])? = await Task.detached(priority: .utility) {
            guard let snapshot = try? await monitor.snapshot() else { return nil }
            return (snapshot, DarwinProcessLineageReader().lineages())
        }.value
        guard let (snapshot, lineages) = read else { return nil }
        let simulators = await simulators(in: snapshot)
        let ownPID = getpid()
        let appPIDs = Set(apps.map(\.pid))
        let families = await Task.detached(priority: .utility) {
            apps.reduce(into: appPIDs) { visible, app in
                visible.formUnion(AppProcessFamily.helpers(of: app.pid, appBundlePath: app.bundlePath, in: lineages, ownPID: ownPID,
                                                           otherApps: appPIDs.subtracting([app.pid])).map(\.pid))
            }
        }.value
        let cost = clock.now - started
        let context = ForgottenContext(
            onBattery: onBattery, visibleAppPIDs: families,
            appNames: Dictionary(apps.map { ($0.pid, $0.name) }, uniquingKeysWith: { first, _ in first }),
            protectedPaths: Self.protectedPaths,
            simulatorAppName: apps.first { $0.bundleID == Self.simulatorBundleID }?.name,
            xcodeName: apps.first { $0.bundleID == Self.xcodeBundleID }?.name,
            ownPID: ownPID, currentUserID: getuid())
        return ForgottenSample(snapshot: snapshot, simulators: simulators, context: context,
                               costSeconds: Double(cost.components.seconds) + Double(cost.components.attoseconds) / 1e18)
    }

    /// `launchctl list` runs only while a simulator is up and its devices changed since the last read.
    private func simulators(in snapshot: ProcessSnapshot) async -> [BootedSimulator] {
        let roots = Set(snapshot.processes.filter { $0.command.hasSuffix("/launchd_sim") }.map(\.identity))
        guard !roots.isEmpty else {
            simulatorCache = ([], [])
            return []
        }
        if roots == simulatorCache.roots { return simulatorCache.devices }
        let devices = await discovery.bootedSimulators()
        simulatorCache = (roots, devices)
        return devices
    }

    /// An app bundle's identifier from its folder, for bundle exemptions. Cached: bundles do not change identity.
    nonisolated static func bundleIdentifier(atPath path: String) -> String? {
        bundleIdentifiers.withLock { cache in
            if let known = cache[path] { return known }
            let identifier = Bundle(path: path)?.bundleIdentifier
            cache[path] = identifier
            return identifier
        }
    }

    private nonisolated static let bundleIdentifiers = Mutex<[String: String?]>([:])
}
