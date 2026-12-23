import XCTest
@testable import MacPocketCore

/// Compilers and test runners start and exit between two samples, so no row ever shows them. What they used
/// arrives in the child time of the process that reaps them; these tests pin how much of it belongs to the interval.
final class ShortLivedCPUTests: XCTestCase {
    private func record(_ name: String = "p", parent: Int32 = 1, start: UInt64 = 1, cpu: Double = 0, reaped: Double? = 0,
                        at: Double = 0) -> ProcessCPURecord {
        ProcessCPURecord(name: name, parentPID: parent, startSeconds: start, startMicroseconds: 0, cpuSeconds: cpu,
                         reapedSeconds: reaped ?? 0, reapedIsMeasured: reaped != nil, sampledAt: at)
    }

    private func settle(_ previous: [Int32: ProcessCPURecord], _ current: [Int32: ProcessCPURecord], started: Set<Int32> = [],
                        owed: [Int32: Double] = [:], capacity: Double = 100) -> ShortLivedCPU.Settlement {
        ShortLivedCPU.settle(previous: previous, current: current, startedSince: started, owed: owed, capacitySeconds: capacity)
    }

    func testAChildThatStartedAndExitedBetweenSamplesCountsForItsParent() {
        let result = settle([10: record("zsh", reaped: 5)], [10: record("zsh", reaped: 9)])
        XCTAssertEqual(result.secondsByParent, [10: 4])
    }

    func testWhatAChildHadUsedAtTheLastSampleIsNotCountedAgain() {
        // tsc was listed with 6 s; it used 1.5 s more and exited. Its parent received all 7.5 s.
        let result = settle([10: record("zsh"), 11: record("tsc", parent: 10, cpu: 6)], [10: record("zsh", reaped: 7.5)])
        XCTAssertEqual(result.secondsByParent, [10: 1.5])
        XCTAssertEqual(result.namesByParent, [10: ["tsc"]], "the program seen at the last sample is named")
    }

    func testAShellThatClosesDoesNotHandOverItsHistory() {
        // The shell reaped two hours of builds before it exited; its own child time comes along with it.
        let result = settle([10: record("Terminal"), 11: record("zsh", parent: 10, cpu: 3, reaped: 7_200)],
                            [10: record("Terminal", reaped: 7_203.25)])
        XCTAssertEqual(result.secondsByParent, [10: 0.25])
    }

    func testAWholeFamilyThatExitsIsSettledWithTheAncestorThatStays() {
        let previous: [Int32: ProcessCPURecord] = [10: record("make"), 11: record("sh", parent: 10, cpu: 1), 12: record("clang", parent: 11, cpu: 4)]
        let result = settle(previous, [10: record("make", reaped: 6)])
        XCTAssertEqual(result.secondsByParent, [10: 1])
        XCTAssertEqual(result.namesByParent, [10: ["clang", "sh"]], "the biggest first")
    }

    func testAReusedPIDIsTheOldProcessGone() {
        let result = settle([10: record("zsh"), 11: record("tsc", parent: 10, start: 1, cpu: 2)],
                            [10: record("zsh", reaped: 3), 11: record("ls", parent: 10, start: 9)], started: [11])
        XCTAssertEqual(result.secondsByParent, [10: 1])
    }

    func testAChildReparentedToLaunchdTakesNothingFromOthers() {
        // Its parent exited earlier, so launchd reaps it; launchd cannot be read and the time stays unattributed.
        let result = settle([10: record("zsh", reaped: 2), 11: record("daemon", parent: 1, cpu: 50)], [10: record("zsh", reaped: 3)])
        XCTAssertEqual(result.secondsByParent, [10: 1])
    }

    func testAChildReapedJustAfterItsParentWasReadIsSettledInTheNextSample() {
        let first = settle([10: record("zsh"), 11: record("node", parent: 10, cpu: 3_000)], [10: record("zsh")])
        XCTAssertEqual(first.secondsByParent, [:])
        XCTAssertEqual(first.owed, [10: 3_000])
        let second = settle(first.records, [10: record("zsh", reaped: 3_000.5)], owed: first.owed)
        XCTAssertEqual(second.secondsByParent, [10: 0.5])
        XCTAssertEqual(second.owed, [:])
    }

    func testADebtThatNeverArrivesIsForgottenAfterOneSample() {
        let first = settle([10: record("zsh"), 11: record("node", parent: 10, cpu: 3_000)], [10: record("zsh")])
        let second = settle(first.records, [10: record("zsh")], owed: first.owed)
        XCTAssertEqual(second.owed, [:])
        let third = settle(second.records, [10: record("zsh", reaped: 2)], owed: second.owed)
        XCTAssertEqual(third.secondsByParent, [10: 2], "a child someone else reaped must not swallow later work")
    }

    func testAnUnreadableParentRemembersWhatItReaped() {
        // login belongs to root: its child time cannot be read, but the shell it reaped was seen.
        let first = settle([10: record("Terminal"), 11: record("login", parent: 10, cpu: 0.1, reaped: nil),
                            12: record("zsh", parent: 11, cpu: 500)],
                           [10: record("Terminal"), 11: record("login", parent: 10, cpu: 0.1, reaped: nil)])
        XCTAssertEqual(first.secondsByParent, [:])
        let second = settle(first.records, [10: record("Terminal", reaped: 500.3)], owed: first.owed)
        XCTAssertEqual(second.secondsByParent[10] ?? 0, 0.2, accuracy: 0.0001)
    }

    func testMoreThanTheMacCanDoInTheIntervalIsOlderWork() {
        // A process nobody had seen handed over an hour: it is not this interval's use.
        XCTAssertEqual(settle([10: record()], [10: record(reaped: 3_600)], capacity: 20).secondsByParent, [:])
    }

    func testAParentThatStartedInTheIntervalCountsFromZero() {
        XCTAssertEqual(settle([:], [10: record("make", reaped: 2)], started: [10]).secondsByParent, [10: 2])
        XCTAssertEqual(settle([:], [10: record("make", reaped: 2)]).secondsByParent, [:], "without a baseline nothing is known")
    }

    func testACounterThatWentBackCountsNothing() {
        XCTAssertEqual(settle([10: record(reaped: 5)], [10: record(reaped: 1)]).secondsByParent, [:])
    }

    func testNamesStayWhileTheParentKeepsStartingPrograms() {
        func settle(_ previous: [Int32: ProcessCPURecord], reaped: Double, names: [Int32: [String]]) -> [Int32: [String]] {
            ShortLivedCPU.settle(previous: previous, current: [10: record("zsh", reaped: reaped)], startedSince: [], owed: [:], names: names,
                                 capacitySeconds: 100).namesByParent
        }
        let seen = settle([10: record("zsh"), 11: record("tsc", parent: 10, cpu: 1)], reaped: 2, names: [:])
        XCTAssertEqual(seen, [10: ["tsc"]])
        XCTAssertEqual(settle([10: record("zsh", reaped: 2)], reaped: 4, names: seen), [10: ["tsc"]], "none was seen this time")
        XCTAssertEqual(settle([10: record("zsh", reaped: 2), 12: record("esbuild", parent: 10, cpu: 1)], reaped: 4, names: seen),
                       [10: ["esbuild", "tsc"]], "the latest first")
        XCTAssertEqual(settle([10: record("zsh", reaped: 2)], reaped: 2, names: seen), [:], "it stopped starting programs")
    }

    // MARK: Sharing the measured gap

    func testTheAttributedSumNeverExceedsTheGap() {
        let shares = ShortLivedCPU.share([10: 300, 11: 100], within: 200)
        XCTAssertEqual(shares, [10: 150, 11: 50])
        XCTAssertEqual(ShortLivedCPU.share([10: 30], within: 200), [10: 30], "a gap it does not fill stays a gap")
        XCTAssertEqual(ShortLivedCPU.share([10: 30], within: -4), [:])
        XCTAssertEqual(ShortLivedCPU.share([:], within: 50), [:])
    }

    // MARK: One process

    func testAProcessThatStartedInTheIntervalIsMeasuredOverTheWholeInterval() throws {
        // 8 cores for a quarter of a second, seen a quarter of a second after it started, in a 2 s interval.
        let percent = ShortLivedCPU.perCorePercent(of: record(cpu: 2, at: 102), since: nil, startedSince: true, intervalStart: 100)
        XCTAssertEqual(try XCTUnwrap(percent), 100, accuracy: 0.0001, "2 s of work in 2 s, not 800 % of one")
    }

    func testAProcessWithoutABaselineThatWasAlreadyRunningIsNotMeasured() {
        XCTAssertNil(ShortLivedCPU.perCorePercent(of: record(cpu: 900, at: 102), since: nil, startedSince: false, intervalStart: 100))
    }

    func testAProcessWithABaselineIsMeasuredFromIt() throws {
        let percent = ShortLivedCPU.perCorePercent(of: record(cpu: 13, at: 104), since: record(cpu: 10, at: 102), startedSince: false,
                                                   intervalStart: 100)
        XCTAssertEqual(try XCTUnwrap(percent), 150, accuracy: 0.0001)
        XCTAssertNil(ShortLivedCPU.perCorePercent(of: record(cpu: 9, at: 104), since: record(cpu: 10, at: 102), startedSince: false,
                                                  intervalStart: 100), "a counter that went back")
        XCTAssertNil(ShortLivedCPU.perCorePercent(of: record(cpu: 13, at: 102), since: record(cpu: 10, at: 102), startedSince: false,
                                                  intervalStart: 100), "no time passed")
    }
}
