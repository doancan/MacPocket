import Darwin
import Foundation
import MacPocketCore
import os

/// Keeps an `AppFreezerGuardian` child running while any app is frozen and tells it each change of the record, so
/// a crash or SIGKILL of MacPocket never leaves apps stopped until the next launch. The child is the same
/// executable started with `AppFreezerGuardian.argument`; it lives as long as the pipe, not on a timeout, so it
/// is a plain `Process` rather than a `BoundedProcess`, as the native ⌘Tab guardian is.
@MainActor
final class AppFreezerGuardianLink {
    /// First thing at launch: started as the guardian, the executable does that and exits.
    static func runIfRequested() {
        guard Array(CommandLine.arguments.dropFirst()) == [AppFreezerGuardian.argument] else { return }
        // Only the pipe's end decides: `killall`, Ctrl-C or a closed terminal reach MacPocket too, which thaws and
        // closes the pipe, and a guardian killed first could not resume anything.
        for number in [SIGTERM, SIGINT, SIGHUP] { signal(number, SIG_IGN) }
        exit(AppFreezerGuardian.run())
    }

    private static let logger = Logger(subsystem: "com.doancan.MacPocket", category: "AppFreezerGuardian")

    private var process: Process?
    private var input: FileHandle?
    /// The last record, sent again to a guardian started after the previous one died.
    private var record: [ProcessStamp] = []
    /// Guardians started for the current record after one died; a guardian that keeps dying is not restarted
    /// forever, and the next launch's recovery still resumes the apps.
    private var restarts = 0
    private static let maximumRestarts = 3
    private let executable: URL?

    init(executable: URL? = Bundle.main.executableURL) {
        self.executable = executable
    }

    /// Hands the guardian the processes to resume. An empty record lets it exit, resuming nothing.
    func update(_ stamps: [ProcessStamp]) {
        restarts = 0
        send(stamps)
    }

    private func send(_ stamps: [ProcessStamp]) {
        record = stamps
        guard !stamps.isEmpty else {
            if input != nil { _ = write(AppFreezerGuardian.line(for: [])) }
            close()
            return
        }
        if process?.isRunning != true { launch() }
        guard input != nil else { return }
        if !write(AppFreezerGuardian.line(for: stamps)) {
            // The guardian died since the last check: start another and hand it the whole record.
            close()
            launch()
            if input != nil, !write(AppFreezerGuardian.line(for: stamps)) {
                Self.logger.error("Freezer guardian did not take the record; frozen apps resume at the next launch")
                close()
            }
        }
    }

    private func launch() {
        close()
        guard let executable else { return }
        let pipe = Pipe()
        let writer = pipe.fileHandleForWriting
        // No other child may inherit the write end, or the guardian would never see it close; a closed pipe must not
        // raise SIGPIPE in MacPocket either.
        guard fcntl(writer.fileDescriptor, F_SETFD, FD_CLOEXEC) == 0,
              fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
            Self.logger.error("Freezer guardian pipe could not be prepared: \(errno, privacy: .public)")
            return
        }
        let child = Process()
        child.executableURL = executable
        child.arguments = [AppFreezerGuardian.argument]
        child.standardInput = pipe
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        child.terminationHandler = { [weak self] ended in
            let ended = ObjectIdentifier(ended)
            // A guardian that ended while apps are still frozen is replaced with the current record.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let current = self.process, ObjectIdentifier(current) == ended, !self.record.isEmpty,
                          self.restarts < Self.maximumRestarts else { return }
                    self.restarts += 1
                    self.process = nil
                    self.send(self.record)
                }
            }
        }
        do {
            try child.run()
        } catch {
            Self.logger.error("Freezer guardian did not start: \(error.localizedDescription, privacy: .public)")
            return
        }
        try? pipe.fileHandleForReading.close()
        process = child
        input = writer
    }

    private func write(_ line: String) -> Bool {
        guard let input else { return false }
        do {
            try input.write(contentsOf: Data(line.utf8))
            return true
        } catch {
            return false
        }
    }

    /// Closing the pipe is what ends the guardian.
    private func close() {
        try? input?.close()
        input = nil
        process = nil
    }
}
