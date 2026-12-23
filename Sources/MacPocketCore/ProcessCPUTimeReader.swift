import Foundation
import os

/// Reads the text `ps` prints for a process's CPU time.
enum ProcessCPUTime {
    /// Seconds for `[[days-]hours:]minutes:seconds[.hundredths]`; nil for any other text. macOS keeps counting the
    /// minutes past 59 when it prints no hours.
    static func seconds(_ text: some StringProtocol) -> Double? {
        let dayParts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard dayParts.count <= 2, let clock = dayParts.last else { return nil }
        let fields = clock.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 3 || (fields.count == 2 && dayParts.count == 1) else { return nil }
        let secondParts = fields[fields.count - 1].split(omittingEmptySubsequences: false) { $0 == "." || $0 == "," }
        guard secondParts.count <= 2, let whole = number(secondParts[0]), whole < 60,
              let minutes = number(fields[fields.count - 2]) else { return nil }
        var fraction = 0.0
        if secondParts.count == 2 {
            guard let digits = number(secondParts[1]) else { return nil }
            fraction = digits / pow(10, Double(secondParts[1].count))
        }
        var hours = 0.0, days = 0.0
        if fields.count == 3 {
            guard minutes < 60, let value = number(fields[0]) else { return nil }
            hours = value
        }
        if dayParts.count == 2 {
            guard hours < 24, let value = number(dayParts[0]) else { return nil }
            days = value
        }
        return ((days * 24 + hours) * 60 + minutes) * 60 + whole + fraction
    }

    /// ASCII digits only, and few enough to be a real time.
    private static func number(_ text: some StringProtocol) -> Double? {
        guard (1...9).contains(text.utf8.count), text.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) else { return nil }
        return Double(text)
    }

    /// The lines that are exactly a PID and a time.
    static func parse(_ output: String) -> [Int32: Double] {
        var times: [Int32: Double] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: " ")
            guard fields.count == 2, let pid = Int32(fields[0]), pid > 0, let seconds = seconds(fields[1]) else { continue }
            times[pid] = seconds
        }
        return times
    }
}

/// The CPU time every process has used since it started, other users' included. macOS refuses those to an app without
/// privileges but not to its own `ps`, which runs as root (ADR 0040).
actor ProcessCPUTimeReader {
    /// `ps` answers in about 30 ms; one that takes this long is stuck.
    private static let timeout: TimeInterval = 5
    private static let logger = Logger(subsystem: "com.doancan.MacPocket", category: "ProcessCPUTimeReader")

    private let run: @Sendable () async throws -> BoundedProcess.Result
    private var running: Task<[Int32: Double]?, Never>?

    init(run: @escaping @Sendable () async throws -> BoundedProcess.Result = {
        // The C locale keeps the decimal point a point.
        try await BoundedProcess.run("/bin/ps", ["-Axo", "pid=,time="], timeout: timeout, environment: ["LC_ALL": "C"])
    }) {
        self.run = run
    }

    /// Seconds by PID, or nil when they could not be read. A call made while `ps` runs waits for that run.
    func read() async -> [Int32: Double]? {
        if let running { return await running.value }
        let task = Task { [run] () -> [Int32: Double]? in
            do {
                let result = try await run()
                guard result.status == 0 else {
                    Self.logger.error("ps exited with status \(result.status, privacy: .public)")
                    return nil
                }
                return ProcessCPUTime.parse(result.output)
            } catch {
                Self.logger.error("Reading process CPU times failed: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
        running = task
        defer { running = nil }
        return await task.value
    }
}
