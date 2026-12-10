import Darwin
import Foundation

/// What a terminal device's node says: macOS stamps its access time when the terminal is read (someone typed) and its
/// modification time when it is written to (the work printed something). This is what `w` shows as IDLE.
public struct ForgottenTerminalTimes: Equatable, Sendable {
    /// The device the node at the read path is now.
    public let device: UInt32
    public let lastInput: Date
    public let lastOutput: Date

    public init(device: UInt32, lastInput: Date, lastOutput: Date) {
        self.device = device
        self.lastInput = lastInput
        self.lastOutput = lastOutput
    }
}

/// Which terminal each process runs on and when someone last typed in it, for the guard: work in a terminal tab a
/// person typed in recently is attended, not forgotten.
public enum ForgottenTerminals {
    /// The last time someone typed in `device`. Output never counts: a forgotten dev server keeps printing logs. A
    /// node that is another device now (a renumbered pty) says nothing about this one.
    public static func lastInput(_ times: ForgottenTerminalTimes?, device: UInt32) -> Date? {
        guard let times, times.device == device else { return nil }
        return times.lastInput
    }

    /// The controlling terminal of each of the person's processes that has one, by PID. One `proc_pidinfo` per process
    /// (about a microsecond); a process whose PID changed hands since the snapshot is left out.
    public static func controllingTerminals(among processes: [ProcessEntry], userID: UInt32) -> [Int32: UInt32] {
        var result: [Int32: UInt32] = [:]
        for entry in processes where entry.identity.effectiveUserID == userID && entry.pid > 1 {
            guard let info = ProcessMonitor.readBSD(pid: entry.pid), info.pbi_start_tvsec == entry.identity.startSeconds,
                  info.pbi_start_tvusec == entry.identity.startMicroseconds,
                  info.pbi_flags & UInt32(PROC_FLAG_CONTROLT) != 0, info.e_tdev != UInt32.max /* NODEV */ else { continue }
            result[entry.pid] = info.e_tdev
        }
        return result
    }

    /// When someone last typed in each terminal, one `stat` per device. A device without a readable node is left out.
    public static func lastInputs(of devices: some Sequence<UInt32>,
                                  read: (UInt32) -> ForgottenTerminalTimes? = readTimes) -> [UInt32: Date] {
        var result: [UInt32: Date] = [:]
        for device in Set(devices) {
            if let input = lastInput(read(device), device: device) { result[device] = input }
        }
        return result
    }

    /// The `/dev` node of `device`, stat'ed.
    public static func readTimes(of device: UInt32) -> ForgottenTerminalTimes? {
        guard let name = devname(dev_t(bitPattern: device), S_IFCHR) else { return nil }
        var info = stat()
        guard stat("/dev/" + String(cString: name), &info) == 0, info.st_mode & S_IFMT == S_IFCHR else { return nil }
        func date(_ time: timespec) -> Date {
            Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000)
        }
        return ForgottenTerminalTimes(device: UInt32(bitPattern: info.st_rdev), lastInput: date(info.st_atimespec),
                                      lastOutput: date(info.st_mtimespec))
    }
}
