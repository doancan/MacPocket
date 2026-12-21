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
    private var simulatorCache = ForgottenSimulatorCache()
    /// Gradle, Kotlin and Jupyter are told apart by their arguments: read once per `java`/`python` run, only the
    /// preset is kept.
    private var argumentPresets = ForgottenArgumentPresets()

    static let simulatorBundleID = "com.apple.iphonesimulator"
    static let xcodeBundleID = "com.apple.dt.Xcode"

    /// MacPocket's own bundle (the development build runs from its build folder).
    static var protectedPaths: [String] { [Bundle.main.bundlePath + "/"] }

    private struct Terminals: Sendable {
        let byPID: [Int32: UInt32]
        let lastInput: [UInt32: Date]
    }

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
        let knownPresets = argumentPresets
        let userID = getuid()
        let read: (ProcessSnapshot, [ProcessLineage], Set<Int32>, ForgottenArgumentPresets, [Int32: ForgottenPreset],
                   Terminals)? =
            await Task.detached(priority: .utility) {
                guard let snapshot = try? await monitor.snapshot() else { return nil }
                var argumentPresets = knownPresets
                let presets = argumentPresets.presets(for: snapshot.processes, userID: userID, reader: DarwinProcessArguments()) {
                    ProcessMonitor.startTime(of: $0).map { ($0.seconds, $0.microseconds) }
                }
                // Each device is stat'ed once per pass, however many processes share it.
                let terminals = ForgottenTerminals.controllingTerminals(among: snapshot.processes, userID: userID)
                return (snapshot, DarwinProcessLineageReader().lineages(),
                        DarwinProcessTable.interactiveShells(among: snapshot.processes), argumentPresets, presets,
                        Terminals(byPID: terminals, lastInput: ForgottenTerminals.lastInputs(of: terminals.values)))
            }.value
        guard let (snapshot, lineages, interactiveShells, updatedPresets, presets, terminals) = read else { return nil }
        self.argumentPresets = updatedPresets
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
            ownPID: ownPID, currentUserID: userID, interactiveShellPIDs: interactiveShells, argumentPresets: presets,
            controllingTerminals: terminals.byPID, terminalLastInput: terminals.lastInput)
        return ForgottenSample(snapshot: snapshot, simulators: simulators, context: context,
                               costSeconds: Double(cost.components.seconds) + Double(cost.components.attoseconds) / 1e18)
    }

    /// `launchctl list` runs only while a simulator is up and its devices are not all known.
    private func simulators(in snapshot: ProcessSnapshot) async -> [BootedSimulator] {
        let roots = Set(snapshot.processes.filter { $0.command.hasSuffix("/launchd_sim") }.map(\.identity))
        if let known = simulatorCache.devices(for: roots) { return known }
        let devices = await discovery.bootedSimulators()
        simulatorCache.store(devices, for: roots)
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

/// The devices behind the `launchd_sim` processes last read. A read that left one of them without a device (`launchctl`
/// timed out, or the device's job was not registered yet) is not trusted: the next pass asks again.
struct ForgottenSimulatorCache {
    private var roots: Set<ProcessIdentity> = []
    private var devices: [BootedSimulator] = []

    /// The known devices, or nil when they must be read.
    func devices(for roots: Set<ProcessIdentity>) -> [BootedSimulator]? {
        guard !roots.isEmpty else { return [] }
        let identified = Set(devices.map(\.launchdPID))
        guard roots == self.roots, roots.allSatisfy({ identified.contains($0.pid) }) else { return nil }
        return devices
    }

    mutating func store(_ devices: [BootedSimulator], for roots: Set<ProcessIdentity>) {
        self.roots = roots
        self.devices = devices
    }
}
