import Darwin
import Foundation

/// A screen recording of one simulator, `simctl io <udid> recordVideo`, running until it is stopped. simctl writes
/// the movie's index only when it gets SIGINT (Ctrl-C in a terminal); a recording ended any other way leaves an
/// unplayable file. So stopping sends SIGINT and waits for simctl to finish the file, and only a simctl that does
/// not finish in time is terminated. Every recording also has a maximum length, so none outlives a forgotten tab.
public protocol SimulatorRecordingHandle: AnyObject, Sendable {
    var outputPath: String { get }
    var isRunning: Bool { get }
    /// Asks simctl to finish the file and waits for it; true when it exited on its own within `grace`.
    func stop(grace: TimeInterval) async -> Bool
    /// Sends the SIGINT only, without waiting: at quit every recording is told first, then all are waited for.
    func interrupt()
    /// The same as `stop`, blocking: for the moment the app quits, when nothing asynchronous runs any more. A simctl
    /// still running after `grace` is terminated, and killed if it ignores that, before this returns.
    func stopNow(grace: TimeInterval) -> Bool
}

/// Starts recordings. `Sendable`: used from the main actor, the processes run on their own.
public protocol SimulatorRecordingStarting: Sendable {
    /// `onExit` runs once simctl has exited, with its exit status, however the recording ended (stopped, maximum
    /// length, simulator closed, or a start simctl refused).
    func start(udid: String, outputPath: String, maximumDuration: TimeInterval,
               onExit: @escaping @Sendable (Int32) -> Void) throws(SimulatorControlError) -> any SimulatorRecordingHandle
}

/// Runs `simctl` itself, found once with `xcrun --find`, so the signals reach simctl and not a launcher in between.
public struct SimctlRecordingStarter: SimulatorRecordingStarting {
    private let simctl: String

    public init(simctl: String) { self.simctl = simctl }

    /// Where `simctl` is, from the selected developer tools; nil when none are installed.
    public static func locate() async -> String? {
        guard let result = try? await BoundedProcess.run("/usr/bin/xcrun", ["--find", "simctl"], timeout: 20), result.status == 0 else {
            return nil
        }
        let path = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    public func start(udid: String, outputPath: String, maximumDuration: TimeInterval,
                      onExit: @escaping @Sendable (Int32) -> Void) throws(SimulatorControlError) -> any SimulatorRecordingHandle {
        guard SimulatorInput.isUDID(udid), SimulatorRecordingFile.isValidOutputPath(outputPath) else { throw .invalidInput }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: simctl)
        process.arguments = SimulatorRecordingFile.arguments(udid: udid, outputPath: outputPath)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in onExit(process.terminationStatus) }
        do {
            try process.run()
        } catch {
            throw .failed(error.localizedDescription)
        }
        return SimctlRecording(process: process, outputPath: outputPath, maximumDuration: maximumDuration)
    }
}

/// Paths and arguments of a recording, kept pure for tests.
public enum SimulatorRecordingFile {
    /// Long enough for a demo, short enough that a forgotten recording does not fill the disk.
    public static let maximumDuration: TimeInterval = 30 * 60
    /// How long simctl gets to write the movie's index after SIGINT.
    public static let stopGrace: TimeInterval = 10

    static func arguments(udid: String, outputPath: String) -> [String] {
        ["io", udid, "recordVideo", "--codec=h264", "--force", outputPath]
    }

    /// An absolute `.mov` or `.png` path that cannot be read as an option.
    static func isValidOutputPath(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains("\0") && ["mov", "png"].contains((path as NSString).pathExtension.lowercased())
    }

    /// `Simulator iPhone 18 Pro 2026-12-15 at 17.05.12.mov` in `folder`; the name keeps only characters a file name
    /// can hold everywhere.
    public static func path(in folder: String, deviceName: String, kind: String, date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let stamp = String(format: "%04d-%02d-%02d at %02d.%02d.%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                           parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        let safeName = deviceName.map { "/:\\".contains($0) || $0.isNewline ? "-" : $0 }
        return folder + "/Simulator " + String(safeName) + " " + stamp + "." + kind
    }
}

/// One running `simctl … recordVideo`.
final class SimctlRecording: SimulatorRecordingHandle, @unchecked Sendable {
    // `process` is only signalled and polled, which Process allows from any thread; `stopped` is guarded by `lock`.
    private let process: Process
    let outputPath: String
    private let lock = NSLock()
    private var stopped = false
    private let watchdog: DispatchWorkItem

    init(process: Process, outputPath: String, maximumDuration: TimeInterval) {
        self.process = process
        self.outputPath = outputPath
        // The limit stops the recording the same way as the Stop button; this queue thread waits for it once.
        var stopAtLimit: (() -> Void)?
        let item = DispatchWorkItem { stopAtLimit?() }
        watchdog = item
        stopAtLimit = { [weak self] in _ = self?.stopNow(grace: SimulatorRecordingFile.stopGrace) }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + maximumDuration, execute: item)
    }

    var isRunning: Bool { process.isRunning }

    func interrupt() {
        let first = lock.withLock {
            guard !stopped else { return false }
            stopped = true
            return true
        }
        if first, process.isRunning { process.interrupt() }
    }

    func stop(grace: TimeInterval) async -> Bool {
        watchdog.cancel()
        interrupt()
        if await waitForExit(seconds: grace) { return true }
        process.terminate()
        if await waitForExit(seconds: BoundedProcess.killGrace) { return false }
        kill(process.processIdentifier, SIGKILL)
        return false
    }

    func stopNow(grace: TimeInterval) -> Bool {
        watchdog.cancel()
        interrupt()
        if waitForExitNow(seconds: grace) { return true }
        // A simctl that did not finish in time is ended for good; its file is likely unplayable.
        process.terminate()
        if waitForExitNow(seconds: BoundedProcess.killGrace) { return false }
        kill(process.processIdentifier, SIGKILL)
        return false
    }

    private func waitForExit(seconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while process.isRunning, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return !process.isRunning
    }

    private func waitForExitNow(seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while process.isRunning, Date() < deadline { usleep(50_000) }
        return !process.isRunning
    }
}
