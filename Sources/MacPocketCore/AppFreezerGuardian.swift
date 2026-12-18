import Darwin
import Foundation

/// A child process that resumes the apps Uygulama Dondurucu stopped when MacPocket ends without thawing them (a
/// crash, a forced quit, SIGKILL). The owner writes the stopped processes as one line each time its record
/// changes, in the order they are to be resumed. When the pipe closes, the guardian resumes the last list and
/// exits: an owner that thawed everything sends an empty line first, so its clean exit resumes nothing.
///
/// It only ever sends SIGCONT, only to processes whose start time still matches (`ProcessSignaling`), and needs
/// no privileges: every process it resumes belongs to the same user.
public enum AppFreezerGuardian {
    public static let argument = "--freezer-guard"
    /// Far longer than any real record (a few apps with their helpers); input past it is not from the owner.
    static let maximumLineBytes = 64 * 1024

    /// One record line: `pid.seconds.microseconds` per process, space-separated, ending in a newline.
    public static func line(for stamps: [ProcessStamp]) -> String {
        stamps.map { "\($0.pid).\($0.startSeconds).\($0.startMicroseconds)" }.joined(separator: " ") + "\n"
    }

    /// Nil for a line the owner could not have written.
    static func stamps(in line: String) -> [ProcessStamp]? {
        var stamps: [ProcessStamp] = []
        for field in line.split(separator: " ") {
            let parts = field.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 3, let pid = pid_t(parts[0]), pid > 1,
                  let seconds = UInt64(parts[1]), let microseconds = UInt64(parts[2]) else { return nil }
            stamps.append(ProcessStamp(pid: pid, startSeconds: seconds, startMicroseconds: microseconds))
        }
        return stamps
    }

    /// The guardian's whole life: reads records from `input` until it closes, then resumes the last one. Input it
    /// cannot read also resumes what it knows, since stopped apps are worse than a resumed one.
    public static func run(input: Int32 = STDIN_FILENO, signals: any ProcessSignaling = DarwinProcessSignaler()) -> Int32 {
        var current: [ProcessStamp] = []
        var pending: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 4096)
        defer { for stamp in current { signals.send(SIGCONT, to: stamp) } }
        while true {
            let count = read(input, &buffer, buffer.count)
            if count == 0 { return 0 }
            if count < 0 {
                if errno == EINTR { continue }
                return 74
            }
            pending.append(contentsOf: buffer.prefix(count))
            while let newline = pending.firstIndex(of: 10) {
                guard let stamps = stamps(in: String(decoding: pending[..<newline], as: UTF8.self)) else { return 65 }
                current = stamps
                pending.removeSubrange(...newline)
            }
            if pending.count > maximumLineBytes { return 65 }
        }
    }
}
