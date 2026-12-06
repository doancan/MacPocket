import Foundation

/// Finds the booted simulators behind the `launchd_sim` processes. `Sendable`: it runs off the main thread.
public protocol SimulatorDiscovering: Sendable {
    /// Empty when nothing could be read; the simulators are then still found, but without a name or a shutdown.
    func bootedSimulators() async -> [BootedSimulator]
}

/// launchd runs every booted device as `com.apple.CoreSimulator.SimDevice.<UDID>` with its `launchd_sim` PID, in
/// every device set. `simctl list` sees only the standard set, so Xcode Previews and parallel-testing devices,
/// which keep running for days after Xcode is done with them, would be missed. The name and runtime come from the
/// device's own `device.plist` in the set folder.
public struct DarwinSimulatorDiscovery: SimulatorDiscovering {
    private let launchctl: String
    private let home: URL
    private let timeout: TimeInterval

    public init() {
        self.init(launchctl: "/bin/launchctl", home: FileManager.default.homeDirectoryForCurrentUser, timeout: 5)
    }

    init(launchctl: String, home: URL, timeout: TimeInterval) {
        self.launchctl = launchctl
        self.home = home
        self.timeout = timeout
    }

    public func bootedSimulators() async -> [BootedSimulator] {
        guard FileManager.default.isExecutableFile(atPath: launchctl),
              let result = try? await BoundedProcess.run(launchctl, ["list"], timeout: timeout), result.status == 0 else { return [] }
        let sets = SimulatorDiscovery.deviceSets(home: home)
        return SimulatorDiscovery.launchedDevices(result.output).compactMap { device in
            for (kind, folder) in sets {
                let plist = folder.appending(path: device.udid, directoryHint: .isDirectory).appending(path: "device.plist")
                guard let data = try? Data(contentsOf: plist) else { continue }
                return SimulatorDiscovery.simulator(plist: data, udid: device.udid, launchdPID: device.pid, deviceSet: kind,
                                                    deviceSetPath: folder.path)
            }
            return nil
        }
    }
}

/// The parsing behind `DarwinSimulatorDiscovery`, pure.
public enum SimulatorDiscovery {
    static let labelPrefix = "com.apple.CoreSimulator.SimDevice."

    /// The device set folders, in the order they are searched.
    static func deviceSets(home: URL) -> [(BootedSimulator.DeviceSet, URL)] {
        let developer = home.appending(path: "Library/Developer", directoryHint: .isDirectory)
        return [(.standard, developer.appending(path: "CoreSimulator/Devices", directoryHint: .isDirectory)),
                (.previews, developer.appending(path: "Xcode/UserData/Previews/Simulator Devices", directoryHint: .isDirectory)),
                (.testing, developer.appending(path: "XCTestDevices", directoryHint: .isDirectory))]
    }

    /// Running devices from `launchctl list` ("PID<TAB>Status<TAB>Label"). A device whose job has no PID is not
    /// running; lines of any other shape are skipped.
    static func launchedDevices(_ output: String) -> [(udid: String, pid: Int32)] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 3, let pid = Int32(fields[0]), pid > 1, fields[2].hasPrefix(labelPrefix) else { return nil }
            let udid = String(fields[2].dropFirst(labelPrefix.count))
            return SystemDataParsers.isUUID(udid) ? (udid, pid) : nil
        }
    }

    /// The device from its `device.plist`; nil when it is unreadable or describes another device.
    static func simulator(plist: Data, udid: String, launchdPID: Int32, deviceSet: BootedSimulator.DeviceSet,
                          deviceSetPath: String) -> BootedSimulator? {
        guard let object = try? PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any],
              let stored = object["UDID"] as? String, stored.caseInsensitiveCompare(udid) == .orderedSame else { return nil }
        let name = (object["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? udid
        return BootedSimulator(udid: udid, name: name, runtimeIdentifier: object["runtime"] as? String ?? "",
                               launchdPID: launchdPID, deviceSet: deviceSet, deviceSetPath: deviceSetPath)
    }
}
