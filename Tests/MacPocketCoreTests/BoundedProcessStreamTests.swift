import Foundation
import XCTest
@testable import MacPocketCore

/// Collects what a streamed tool printed, from the reader's dispatch thread.
private final class StreamedText: @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var parts: [String] = []
    func append(_ text: String) { lock.withLock { parts.append(text) } }
    var all: String { lock.withLock { parts.joined() } }
    var count: Int { lock.withLock { parts.count } }
}

final class BoundedProcessStreamTests: XCTestCase {
    func testStreamsWholeLinesInOrderWithBothOutputsTogether() async throws {
        let seen = StreamedText()
        let result = try await BoundedProcess.stream("/bin/zsh", ["-c", "echo bir; echo iki >&2; sleep 0.2; printf 'üç'"], timeout: 5,
                                                     onOutput: seen.append)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(seen.all, "bir\niki\nüç")
        XCTAssertEqual(result.output, "bir\niki\nüç")
        XCTAssertGreaterThanOrEqual(seen.count, 2, "the first lines arrived before the tool finished")
    }

    func testKeepsOnlyTheTailOfLongOutputButStreamsAllOfIt() async throws {
        let seen = StreamedText()
        let result = try await BoundedProcess.stream("/bin/zsh", ["-c", "for i in {1..2000}; do echo line$i; done"], timeout: 10,
                                                     outputLimit: 100, onOutput: seen.append)
        XCTAssertEqual(result.output.utf8.count, 100)
        XCTAssertTrue(result.output.hasSuffix("line2000\n"))
        XCTAssertTrue(seen.all.hasPrefix("line1\nline2\n"))
        XCTAssertTrue(seen.all.hasSuffix("line2000\n"))
    }

    /// Cancelling asks with SIGINT first, so a tool that cleans up on Ctrl-C gets to.
    func testCancellationInterruptsFirst() async throws {
        let seen = StreamedText()
        let task = Task {
            try await BoundedProcess.stream("/bin/zsh", ["-c", "trap 'echo cleaned up; exit 130' INT; echo ready; while true; do sleep 0.05; done"],
                                            timeout: 30, interruptGrace: 5, onOutput: seen.append)
        }
        try await waitFor { seen.all.contains("ready") }
        task.cancel()
        switch await task.result {
        case .success: XCTFail("expected cancellation")
        case let .failure(error): XCTAssertEqual(error as? BoundedProcess.Failure, .cancelled)
        }
        XCTAssertTrue(seen.all.contains("cleaned up"), seen.all)
    }

    /// A tool that ignores SIGINT is terminated once the grace period has passed.
    func testAToolIgnoringTheInterruptIsTerminatedAfterTheGrace() async throws {
        let seen = StreamedText()
        let task = Task {
            try await BoundedProcess.stream("/bin/zsh", ["-c", "trap '' INT; echo ready; while true; do sleep 0.05; done"],
                                            timeout: 30, interruptGrace: 0.5, onOutput: seen.append)
        }
        try await waitFor { seen.all.contains("ready") }
        let start = Date()
        task.cancel()
        switch await task.result {
        case .success: XCTFail("expected cancellation")
        case let .failure(error): XCTAssertEqual(error as? BoundedProcess.Failure, .cancelled)
        }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThanOrEqual(elapsed, 0.4, "waited for the grace period before SIGTERM")
        XCTAssertLessThan(elapsed, 0.5 + BoundedProcess.killGrace + 2)
    }

    func testTheTimeLimitStopsTheToolTheSameWay() async throws {
        let start = Date()
        do {
            _ = try await BoundedProcess.stream("/bin/zsh", ["-c", "trap '' INT; sleep 30"], timeout: 0.5, interruptGrace: 0.5,
                                                onOutput: { _ in })
            XCTFail("expected a timeout")
        } catch {
            XCTAssertEqual(error as? BoundedProcess.Failure, .timedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 1 + BoundedProcess.killGrace + 2)
    }

    func testAFailingToolIsAResult() async throws {
        let result = try await BoundedProcess.stream("/bin/zsh", ["-c", "echo Error: nope; exit 1"], timeout: 5, onOutput: { _ in })
        XCTAssertEqual(result.status, 1)
        XCTAssertEqual(result.output, "Error: nope\n")
    }

    /// Text without a line break is passed on in pieces; a piece never ends inside a letter.
    func testALetterAtTheEndOfAPieceStaysWhole() {
        for letter in ["ı", "€", "🙂"] {
            for cut in 1..<letter.utf8.count {
                let seen = StreamedText()
                let splitter = LineSplitter(limit: 1_048_576, onText: seen.append)
                let start = String(repeating: "x", count: LineSplitter.maximumPendingBytes - cut)
                let bytes = Data((start + letter + "y").utf8)
                splitter.receive(bytes.prefix(LineSplitter.maximumPendingBytes))
                XCTAssertEqual(seen.all, start, "the text before the letter is not held back")
                splitter.receive(bytes.dropFirst(LineSplitter.maximumPendingBytes))
                splitter.flush()
                XCTAssertEqual(seen.all, start + letter + "y")
            }
        }
    }

    /// Bytes that are no text are passed on too, not held for ever.
    func testBytesThatAreNoTextAreNotHeldBack() {
        let seen = StreamedText()
        let splitter = LineSplitter(limit: 1_048_576, onText: seen.append)
        splitter.receive(Data(repeating: 0xBF, count: LineSplitter.maximumPendingBytes))
        XCTAssertEqual(seen.all.count, LineSplitter.maximumPendingBytes)
    }

    private func waitFor(_ condition: @escaping () -> Bool, seconds: TimeInterval = 5) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { return XCTFail("condition not met in time") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
