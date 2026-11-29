import MacPocketCore
import CCoreMark
import Foundation

/// What a CoreMark run printed, parsed. CoreMark validates itself against known CRCs; `validated` is its
/// verdict, not ours.
public struct CoreMarkReport: Equatable, Sendable {
    public let iterationsPerSecond: Double
    public let totalSeconds: Double
    public let iterations: Int
    public let contexts: Int
    /// "Correct operation validated" was printed and no CRC error was reported.
    public let validated: Bool
    /// CRC mismatches CoreMark reported ("[0]ERROR! list crc …").
    public let crcErrors: [String]
    /// The official result line, printed only for valid performance runs of at least 10 seconds.
    public let standardLine: String?

    /// Parses the text CoreMark prints. Nil when the run produced no throughput at all.
    public static func parse(_ text: String) -> CoreMarkReport? {
        var values: [String: String] = [:]
        var crcErrors: [String] = []
        var standardLine: String?
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("CoreMark 1.0 :") { standardLine = line; continue }
            if line.contains("ERROR!"), line.contains("crc") { crcErrors.append(line); continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            values[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard let rate = values["Iterations/Sec"].flatMap(Double.init), rate.isFinite, rate > 0 else { return nil }
        let contexts = values.first { $0.key.hasPrefix("Parallel") }.flatMap { Int($0.value) } ?? 1
        return CoreMarkReport(iterationsPerSecond: rate,
                              totalSeconds: values["Total time (secs)"].flatMap(Double.init) ?? 0,
                              iterations: values["Iterations"].flatMap(Int.init) ?? 0,
                              contexts: contexts,
                              validated: text.contains("Correct operation validated") && crcErrors.isEmpty,
                              crcErrors: crcErrors, standardLine: standardLine)
    }
}

/// Runs the vendored, unmodified CoreMark (EEMBC) in-process. See `Sources/CCoreMark/UPSTREAM.json`.
public enum CoreMarkRunner {
    /// Iterations for the CRC check before a measurement: enough to exercise every algorithm, short enough
    /// to finish in well under a second.
    static let validationIterations: UInt32 = 2_000
    private static let reportCapacity = 16 * 1_024

    /// Blocking; one run at a time (CoreMark keeps globals), up to ~25 s for a multi-core performance run.
    static func run(kind: macpocket_coremark_kind, contexts: Int, iterations: UInt32) throws -> String {
        let clamped = UInt32(min(max(contexts, 1), Int(MACPOCKET_COREMARK_MAX_CONTEXTS)))
        var buffer = [CChar](repeating: 0, count: reportCapacity)
        let status = buffer.withUnsafeMutableBufferPointer { pointer in
            macpocket_coremark_run(kind, clamped, iterations, pointer.baseAddress, pointer.count)
        }
        guard status == 0 else { throw BenchmarkError.validationFailed("CoreMark") }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// The CRC check with CoreMark's validation seeds. Its timing is meaningless (too short) and ignored.
    static func validate(contexts: Int) throws {
        let text = try run(kind: MACPOCKET_COREMARK_VALIDATION, contexts: contexts, iterations: validationIterations)
        guard let report = CoreMarkReport.parse(text), report.crcErrors.isEmpty,
              text.contains("validation run parameters") else {
            throw BenchmarkError.validationFailed(CoreMarkReport.parse(text)?.crcErrors.first ?? "CoreMark")
        }
    }

    /// A reportable performance run: CoreMark calibrates itself to at least 10 seconds.
    static func measure(contexts: Int) throws -> CoreMarkReport {
        try checked(run(kind: MACPOCKET_COREMARK_PERFORMANCE, contexts: contexts, iterations: 0))
    }

    /// The report of a performance run, or why it can't be reported.
    static func checked(_ text: String) throws -> CoreMarkReport {
        guard let report = CoreMarkReport.parse(text) else { throw BenchmarkError.validationFailed("CoreMark") }
        // CoreMark calibrates once; a Mac busier while calibrating than while running can end under its
        // 10-second rule. The CRCs are fine then, so say what actually went wrong.
        if report.crcErrors.isEmpty, text.contains("at least 10 secs") {
            throw BenchmarkError.validationFailed(String(localized: "CoreMark 10 saniyeden kısa sürdü; Mac o sırada meşguldü, yeniden dene"))
        }
        guard report.validated else { throw BenchmarkError.validationFailed(report.crcErrors.first ?? "CoreMark") }
        return report
    }
}
