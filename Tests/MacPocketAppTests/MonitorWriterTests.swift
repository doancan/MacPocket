import MacPocketCore
import XCTest
@testable import MacPocketApp

/// A pause or a send that lasts until the test ends it, in place of the clock and the monitor.
@MainActor
private final class Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var count: Int { waiting.count }
    func wait() async { await withCheckedContinuation { waiting.append($0) } }
    func open() {
        let resumed = waiting
        waiting = []
        resumed.forEach { $0.resume() }
    }
}

private struct Sent: Equatable {
    let code: VCPCode
    let value: UInt16
    init(_ code: VCPCode, _ value: UInt16) { self.code = code; self.value = value }
}

/// Writes to a monitor while a slider is dragged. Nothing here reaches a real monitor.
@MainActor
final class MonitorWriterTests: XCTestCase {
    private let monitor: UInt64 = 1
    private var interval = Gate()
    private var sent: [Sent] = []
    private var awake = false

    override func setUp() async throws {
        interval = Gate()
        sent = []
    }

    override func tearDown() async throws {
        // A writer left in its pause would leak its continuation.
        for _ in 0..<5 { interval.open(); await settle() }
    }

    private func makeWriter() -> MonitorWriter { MonitorWriter(pause: { [interval] in await interval.wait() }) }

    private func write(_ writer: MonitorWriter, _ code: VCPCode, _ value: UInt16, to target: UInt64? = nil) {
        writer.write(code, value: value, to: target ?? monitor) { [weak self] code, value in
            self?.sent.append(Sent(code, value))
            return true
        }
    }

    /// Lets every task that can run on the main actor run.
    private func settle() async { for _ in 0..<20 { await Task.yield() } }

    private func pass(_ intervals: Int = 1) async {
        for _ in 0..<intervals { interval.open(); await settle() }
    }

    func testValuesAreSentWhileTheDragGoesOnAndTheLastOneIsSentLast() async {
        let writer = makeWriter()
        for value in UInt16(1)...4 { write(writer, .brightness, value); await settle() }
        XCTAssertEqual(sent, [Sent(.brightness, 1)], "the first value goes out at once, the others wait for the interval")
        await pass()
        for value in UInt16(5)...9 { write(writer, .brightness, value); await settle() }
        XCTAssertEqual(sent, [Sent(.brightness, 1), Sent(.brightness, 4)], "the drag sent nothing until it paused")
        await pass(3)
        XCTAssertEqual(sent, [Sent(.brightness, 1), Sent(.brightness, 4), Sent(.brightness, 9)])
        XCTAssertEqual(writer.pendingCount, 0)
        XCTAssertEqual(interval.count, 0, "an idle writer keeps no pause running")
    }

    func testAnotherControlOfTheMonitorDoesNotReplaceAWaitingValue() async {
        let writer = makeWriter()
        write(writer, .brightness, 40)
        write(writer, .contrast, 70)
        await settle()
        await pass(3)
        XCTAssertEqual(sent, [Sent(.brightness, 40), Sent(.contrast, 70)])
    }

    func testTwoWritesToOneMonitorNeverOverlapWhileAnotherMonitorGoesOn() async {
        let writer = makeWriter()
        let display = Gate()
        writer.write(.brightness, value: 10, to: monitor) { [weak self] code, value in
            await display.wait()
            self?.sent.append(Sent(code, value))
            return true
        }
        await settle()
        write(writer, .brightness, 20)
        write(writer, .contrast, 30)
        write(writer, .brightness, 50, to: 2)
        await settle()
        await pass()
        XCTAssertEqual(sent, [Sent(.brightness, 50)], "a slow monitor got a second write before the first ended")
        display.open()
        await settle()
        await pass(3)
        XCTAssertEqual(sent, [Sent(.brightness, 50), Sent(.brightness, 10), Sent(.brightness, 20), Sent(.contrast, 30)])
    }

    func testACancelledMonitorGetsNothingMoreAndCanBeWrittenAgain() async {
        let writer = makeWriter()
        write(writer, .brightness, 1)
        await settle()
        write(writer, .brightness, 2)
        write(writer, .contrast, 3)
        writer.cancel(monitor)
        XCTAssertEqual(writer.pendingCount, 0)
        await pass(3)
        XCTAssertEqual(sent, [Sent(.brightness, 1)])
        write(writer, .brightness, 4)
        await settle()
        XCTAssertEqual(sent, [Sent(.brightness, 1), Sent(.brightness, 4)])
    }

    func testCancellingOneControlKeepsTheOther() async {
        let writer = makeWriter()
        write(writer, .brightness, 1)
        write(writer, .contrast, 2)
        writer.cancel(monitor, .brightness)
        await settle()
        await pass(2)
        XCTAssertEqual(sent, [Sent(.contrast, 2)])
    }

    // MARK: A monitor that refuses

    /// A writer whose monitor takes nothing until `awake`; `retry` holds the wait before a failed write goes out again.
    private func makeRefusingWriter(retry: Gate, delays: @escaping @MainActor (Duration) -> Void = { _ in }) -> MonitorWriter {
        MonitorWriter(pause: {}, waitToRetry: { delays($0); await retry.wait() })
    }

    func testAWriteAWakingMonitorRefusesIsSentAgain() async {
        let retry = Gate(), writer = makeRefusingWriter(retry: retry)
        writer.write(.brightness, value: 80, to: monitor) { [self] code, value in
            if awake { sent.append(Sent(code, value)) }
            return awake
        }
        await settle()
        XCTAssertEqual(sent, [])
        awake = true
        retry.open()
        await settle()
        XCTAssertEqual(sent, [Sent(.brightness, 80)], "the monitor keeps its old level although the app shows the new one")
        XCTAssertEqual(retry.count, 0)
    }

    func testAMonitorThatNeverAnswersIsGivenUp() async {
        let retry = Gate()
        var delays: [Duration] = [], tries = 0
        let writer = makeRefusingWriter(retry: retry) { delays.append($0) }
        writer.write(.brightness, value: 80, to: monitor) { _, _ in tries += 1; return false }
        for _ in 0..<6 { await settle(); retry.open() }
        await settle()
        XCTAssertEqual(tries, 4)
        XCTAssertEqual(delays, MonitorWriter.retryDelays)
    }

    func testANewerValueOrACancelEndsTheRetries() async {
        for cancels in [true, false] {
            let retry = Gate(), writer = makeRefusingWriter(retry: retry)
            var tried: [UInt16] = []
            writer.write(.brightness, value: 30, to: monitor) { _, value in tried.append(value); return false }
            await settle()
            if cancels { writer.cancel(monitor, .brightness) } else {
                writer.write(.brightness, value: 80, to: monitor) { _, value in tried.append(value); return true }
            }
            await settle()
            retry.open()
            await settle()
            XCTAssertEqual(tried, cancels ? [30] : [30, 80])
            XCTAssertEqual(writer.pendingCount, 0)
        }
    }

    // MARK: Monitor volume

    private func makeVolumeService(muted: Bool, nativeMute: Bool) -> MonitorVolumeService {
        let service = MonitorVolumeService(defaults: temporaryDefaults(), writer: makeWriter())
        service.diagnosticConnect(.init(display: 1, name: "Test", state: MonitorVolumeState(level: 0.2, muted: muted), nativeMute: nativeMute),
                                  serviceID: monitor) { [weak self] code, value in
            self?.sent.append(Sent(code, value))
            return true
        }
        return service
    }

    func testDraggingAMutedMonitorsVolumeAlsoUnmutesIt() async {
        let service = makeVolumeService(muted: true, nativeMute: true)
        service.setLevel(0.4)
        service.setLevel(0.6)
        await settle()
        await pass(3)
        XCTAssertEqual(sent, [Sent(.audioMute, 2), Sent(.volume, 60)])
        XCTAssertEqual(service.moduleDiagnosticResources["write"], 0)
    }

    func testStoppingTheModuleDropsWaitingVolumeWrites() async {
        let service = makeVolumeService(muted: false, nativeMute: true)
        service.setLevel(0.4)
        await settle()
        service.setLevel(0.6)
        service.stopForModule()
        XCTAssertEqual(service.moduleDiagnosticResources["write"], 0)
        await pass(3)
        XCTAssertEqual(sent, [Sent(.volume, 40)])
    }
}
