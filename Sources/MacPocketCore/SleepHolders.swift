import Darwin
import Foundation
import IOKit.pwr_mgt

/// An app or tool that is keeping the Mac from sleeping (a `caffeinate` run, a video call, a download manager).
public struct SleepHolder: Equatable, Sendable, Identifiable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let name: String
    /// True when it also keeps the display on.
    public let preventsDisplaySleep: Bool
    /// What the process says it is doing, when it says anything.
    public let reason: String?

    public init(pid: Int32, name: String, preventsDisplaySleep: Bool, reason: String?) {
        self.pid = pid
        self.name = name
        self.preventsDisplaySleep = preventsDisplaySleep
        self.reason = reason
    }
}

/// Who else is holding the Mac awake. `pmset -g` lists every holder, Apple's own services included
/// ("sleep prevented by bluetoothd, useractivityd, powerd, caffeinate, Claude, sharingd"); people can only act on
/// the apps they chose to run, so the services under Apple's system paths are left out.
public enum SleepHolders {
    /// Assertion types that stop the Mac from sleeping when idle (the old `NoIdleSleepAssertion` is the same thing).
    static let systemSleepTypes: Set<String> = ["PreventUserIdleSystemSleep", "NoIdleSleepAssertion", "PreventSystemSleep"]
    static let displaySleepTypes: Set<String> = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]
    /// Executables under these belong to the system. `/usr/bin` is not here: `caffeinate` lives there.
    static let appleSystemPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"]

    /// The holders in `assertionsByProcess`, without MacPocket itself and without Apple's system services, by name.
    public static func holders(from assertionsByProcess: [Int32: [[String: Any]]], ownPID: Int32,
                               name: (Int32) -> String, path: (Int32) -> String?) -> [SleepHolder] {
        var found: [SleepHolder] = []
        for (pid, assertions) in assertionsByProcess where pid != ownPID {
            let types = assertions.compactMap { $0["AssertType"] as? String }
            let preventsSystem = types.contains { systemSleepTypes.contains($0) }
            let preventsDisplay = types.contains { displaySleepTypes.contains($0) }
            guard preventsSystem || preventsDisplay else { continue }
            if let path = path(pid), appleSystemPrefixes.contains(where: path.hasPrefix) { continue }
            let reason = assertions.compactMap { $0["HumanReadableReason"] as? String }.first
            found.append(SleepHolder(pid: pid, name: name(pid), preventsDisplaySleep: preventsDisplay, reason: reason))
        }
        return found.sorted { ($0.name.lowercased(), $0.pid) < ($1.name.lowercased(), $1.pid) }
    }

    /// Reads the live assertions from the power management daemon (a cheap call).
    public static func current(ownPID: Int32 = getpid()) -> [SleepHolder] {
        var raw: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess, let dictionary = raw?.takeRetainedValue() as? [Int: [[String: Any]]] else {
            return []
        }
        let byPID = Dictionary(uniqueKeysWithValues: dictionary.compactMap { key, value in Int32(exactly: key).map { ($0, value) } })
        return holders(from: byPID, ownPID: ownPID, name: processName, path: processPath)
    }

    /// The text of a NUL-terminated C buffer.
    private static func text(_ buffer: [CChar]) -> String {
        String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func processName(_ pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        return proc_name(pid, &buffer, UInt32(buffer.count)) > 0 ? text(buffer) : "PID \(pid)"
    }

    private static func processPath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? text(buffer) : nil
    }
}
