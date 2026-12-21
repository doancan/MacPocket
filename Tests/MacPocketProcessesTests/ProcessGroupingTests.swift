import XCTest
@testable import MacPocketCore
@testable import MacPocketProcesses

final class ProcessGroupingTests: XCTestCase {
    private func entry(_ pid: Int32, _ name: String, path: String, cpu: Double = 1, rss: UInt64 = 100, threads: Int32? = 2,
                       cpuSample: Bool = true) throws -> ProcessEntry {
        let json = #"{"canTerminate":true,"command":"\#(path)","cpuPercent":\#(cpu),"cpuSampleAvailable":\#(cpuSample),"identity":{"effectiveUserID":1,"executablePath":"\#(path)","pid":\#(pid),"realUserID":1,"startMicroseconds":1,"startSeconds":\#(pid)},"memorySampleAvailable":true,"name":"\#(name)","parentPID":1,"pid":\#(pid),"residentBytes":\#(rss),"state":"running","threadCount":\#(threads.map(String.init) ?? "null"),"user":"u"}"#
        return try JSONDecoder().decode(ProcessEntry.self, from: Data(json.utf8))
    }

    private let chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    private let chromeHelper = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"

    func testHelpersFoldIntoTheirApplicationWithTotals() throws {
        let entries = [try entry(30, "Google Chrome Helper", path: chromeHelper, cpu: 4, rss: 300, threads: 10),
                       try entry(10, "Google Chrome", path: chrome, cpu: 2, rss: 500, threads: 20),
                       try entry(31, "Google Chrome Helper", path: chromeHelper, cpu: 1, rss: 200, threads: 5)]
        let groups = ProcessGrouping.group(entries)
        XCTAssertEqual(groups.rows.count, 1)
        let row = try XCTUnwrap(groups.rows.first)
        XCTAssertEqual(row.name, "Google Chrome ×3")
        XCTAssertEqual(row.pid, 10, "the application's own process leads")
        XCTAssertEqual(row.cpuPercent, 7)
        XCTAssertEqual(row.residentBytes, 1_000)
        XCTAssertEqual(row.threadCount, 35)
        XCTAssertEqual(groups.members[10]?.map(\.pid), [30, 10, 31], "members are listed busiest first")
    }

    func testSingleProcessesAndPathlessOnesStayAsTheyAre() throws {
        let entries = [try entry(1, "launchd", path: "/sbin/launchd"),
                       try entry(2, "Notes", path: "/System/Applications/Notes.app/Contents/MacOS/Notes"),
                       try entry(3, "ghost", path: "")]
        let groups = ProcessGrouping.group(entries)
        XCTAssertEqual(Set(groups.rows.map(\.name)), ["launchd", "Notes", "ghost"])
        XCTAssertTrue(groups.members.isEmpty)
    }

    func testTwoCopiesOfAnAppInDifferentFoldersAreNotMerged() throws {
        let entries = [try entry(1, "Tool", path: "/Applications/Tool.app/Contents/MacOS/Tool"),
                       try entry(2, "Tool", path: "/Applications/Tool.app/Contents/MacOS/Helper"),
                       try entry(3, "Tool", path: "/Users/u/Downloads/Tool.app/Contents/MacOS/Tool"),
                       try entry(4, "Tool", path: "/Users/u/Downloads/Tool.app/Contents/MacOS/Helper")]
        XCTAssertEqual(ProcessGrouping.group(entries).rows.count, 2)
    }

    func testARunningApplicationLeadsEvenWhenAnotherPIDIsOlder() throws {
        let entries = [try entry(5, "Google Chrome Helper", path: chromeHelper),
                       try entry(90, "Google Chrome", path: chrome)]
        XCTAssertEqual(ProcessGrouping.group(entries, preferredLeads: [90]).rows.first?.pid, 90)
        XCTAssertEqual(ProcessGrouping.group(entries).rows.first?.pid, 90, "else the bundle's own executable leads")
    }

    // Command-line tools shipped inside an app bundle are not that app: with no app process to lead them, a group row
    // would stand for one random tool, and quitting it would stop only that tool.
    func testToolsInsideABundleWithoutItsAppStaySeparate() throws {
        let tools = "/Applications/Xcode.app/Contents/Developer/usr/bin/"
        let entries = [try entry(249, "git", path: tools + "git"),
                       try entry(250, "git", path: tools + "git"),
                       try entry(251, "swift-build", path: tools + "swift-build")]
        let groups = ProcessGrouping.group(entries)
        XCTAssertEqual(groups.rows.map(\.pid).sorted(), [249, 250, 251])
        XCTAssertTrue(groups.members.isEmpty)
    }

    func testToolsJoinTheirAppWhenTheAppRuns() throws {
        let entries = [try entry(249, "git", path: "/Applications/Xcode.app/Contents/Developer/usr/bin/git"),
                       try entry(300, "Xcode", path: "/Applications/Xcode.app/Contents/MacOS/Xcode")]
        let groups = ProcessGrouping.group(entries, preferredLeads: [300])
        XCTAssertEqual(groups.rows.map(\.pid), [300])
        XCTAssertEqual(groups.members[300]?.count, 2)
    }

    func testTotalsSaturateInsteadOfWrapping() throws {
        let entries = [try entry(1, "A", path: "/A.app/Contents/MacOS/A", rss: .max),
                       try entry(2, "A", path: "/A.app/Contents/MacOS/H", rss: 10)]
        XCTAssertEqual(ProcessGrouping.group(entries).rows.first?.residentBytes, .max)
    }

    func testAGroupHasACPUSampleWhenAnyMemberDoes() throws {
        let entries = [try entry(1, "A", path: "/A.app/Contents/MacOS/A", cpuSample: false),
                       try entry(2, "A", path: "/A.app/Contents/MacOS/H", cpuSample: true)]
        XCTAssertEqual(ProcessGrouping.group(entries).rows.first?.cpuSampleAvailable, true)
    }

    func testSummaryCountsEveryProcessButNamesTheBusiestRow() throws {
        let all = [try entry(1, "A", path: "/A.app/Contents/MacOS/A", cpu: 3, rss: 10, threads: 4),
                   try entry(2, "A", path: "/A.app/Contents/MacOS/H", cpu: 3, rss: 10, threads: 6),
                   try entry(3, "tool", path: "/usr/bin/tool", cpu: 5, rss: 5, threads: nil)]
        let groups = ProcessGrouping.group(all)
        let summary = ProcessSummary.make(all: all, rows: groups.rows)
        XCTAssertEqual(summary.processCount, 3)
        XCTAssertEqual(summary.threadCount, 10)
        XCTAssertEqual(summary.topCPU?.name, "A ×2", "the group's 6 % beats the single process's 5 %")
        XCTAssertEqual(summary.topMemory?.name, "A ×2")
        XCTAssertNil(ProcessSummary.make(all: [], rows: []).topCPU)
    }

    func testBundleNameAndPath() {
        XCTAssertEqual(ProcessGrouping.bundlePath(of: chromeHelper), "/Applications/Google Chrome.app")
        XCTAssertNil(ProcessGrouping.bundlePath(of: "/usr/bin/true"))
        XCTAssertEqual(ProcessGrouping.bundleName("/Applications/Google Chrome.app"), "Google Chrome")
    }
}

final class ProcessGrowthTests: XCTestCase {
    private func entry(_ pid: Int32, rss: UInt64, start: UInt64 = 1, path: String = "/usr/bin/tool", memory: Bool = true) throws -> ProcessEntry {
        let json = #"{"canTerminate":true,"command":"\#(path)","cpuPercent":0,"cpuSampleAvailable":true,"identity":{"effectiveUserID":1,"executablePath":"\#(path)","pid":\#(pid),"realUserID":1,"startMicroseconds":1,"startSeconds":\#(start)},"memorySampleAvailable":\#(memory),"name":"t\#(pid)","parentPID":1,"pid":\#(pid),"residentBytes":\#(rss),"state":"running","threadCount":1,"user":"u"}"#
        return try JSONDecoder().decode(ProcessEntry.self, from: Data(json.utf8))
    }

    func testGrowthIsMeasuredFromTheFirstSizeSeen() throws {
        var baselines: [ProcessIdentity: UInt64] = [:]
        let first = try entry(1, rss: 100)
        ProcessGrowth.update(&baselines, with: [first])
        XCTAssertEqual(ProcessGrowth.delta(of: first, baselines: baselines), 0)
        let later = try entry(1, rss: 350)
        ProcessGrowth.update(&baselines, with: [later])
        XCTAssertEqual(ProcessGrowth.delta(of: later, baselines: baselines), 250, "the baseline stays the first size")
        let shrunk = try entry(1, rss: 40)
        XCTAssertEqual(ProcessGrowth.delta(of: shrunk, baselines: baselines), -60)
    }

    func testAReusedPIDStartsAgainAndAGoneProcessIsForgotten() throws {
        var baselines: [ProcessIdentity: UInt64] = [:]
        ProcessGrowth.update(&baselines, with: [try entry(1, rss: 100, start: 1), try entry(2, rss: 10)])
        let reused = try entry(1, rss: 900, start: 2)
        ProcessGrowth.update(&baselines, with: [reused])
        XCTAssertEqual(ProcessGrowth.delta(of: reused, baselines: baselines), 0, "a new process on the same PID has its own baseline")
        XCTAssertEqual(baselines.count, 1, "the process that exited is dropped")
    }

    func testWithoutAMemoryReadingThereIsNoGrowth() throws {
        var baselines: [ProcessIdentity: UInt64] = [:]
        let unreadable = try entry(1, rss: 0, memory: false)
        ProcessGrowth.update(&baselines, with: [unreadable])
        XCTAssertNil(ProcessGrowth.delta(of: unreadable, baselines: baselines))
        XCTAssertTrue(baselines.isEmpty)
    }

    func testAGroupAddsUpItsMembers() throws {
        let app = "/A.app/Contents/MacOS/A", helper = "/A.app/Contents/MacOS/H"
        var baselines: [ProcessIdentity: UInt64] = [:]
        let before = [try entry(1, rss: 100, path: app), try entry(2, rss: 200, path: helper), try entry(3, rss: 5)]
        ProcessGrowth.update(&baselines, with: before)
        let after = [try entry(1, rss: 150, path: app), try entry(2, rss: 180, path: helper), try entry(3, rss: 9)]
        let groups = ProcessGrouping.group(after)
        let deltas = ProcessGrowth.deltas(rows: groups.rows, members: groups.members, baselines: baselines)
        XCTAssertEqual(deltas[1], 30, "+50 and −20 across the group")
        XCTAssertEqual(deltas[3], 4)
    }

    @MainActor func testTextShowsTheSign() {
        XCTAssertTrue(ProcessGrowth.text(5_000_000).hasPrefix("+"))
        XCTAssertTrue(ProcessGrowth.text(-5_000_000).hasPrefix("−"))
        XCTAssertFalse(ProcessGrowth.text(0).hasPrefix("+"))
        XCTAssertNoThrow(ProcessGrowth.text(.min), "the most negative value has no positive counterpart in Int64")
    }
}

final class ProcessOrderingTests: XCTestCase {
    private func entry(_ pid: Int32, _ name: String, cpu: Double = 0, rss: UInt64 = 0, user: String = "u", sampled: Bool = true) throws -> ProcessEntry {
        let json = #"{"canTerminate":true,"command":"/bin/x","cpuPercent":\#(cpu),"cpuSampleAvailable":\#(sampled),"identity":{"effectiveUserID":1,"executablePath":"/bin/x","pid":\#(pid),"realUserID":1,"startMicroseconds":1,"startSeconds":\#(pid)},"memorySampleAvailable":\#(sampled),"name":"\#(name)","parentPID":1,"pid":\#(pid),"residentBytes":\#(rss),"state":"running","threadCount":1,"user":"\#(user)"}"#
        return try JSONDecoder().decode(ProcessEntry.self, from: Data(json.utf8))
    }

    /// Other accounts' processes have no CPU or memory reading. Tied with idle processes at zero, their low PIDs put
    /// launchd and logd at the top of a list sorted by CPU.
    func testRowsWithoutAReadingSortLastBothWays() throws {
        let rows = [try entry(1, "launchd", sampled: false), try entry(500, "idle"), try entry(600, "busy", cpu: 3, rss: 9)]
        for key in ["cpu", "memory"] {
            XCTAssertEqual(ProcessOrdering.sorted(rows, key: key, ascending: false).map(\.pid), [600, 500, 1], key)
            XCTAssertEqual(ProcessOrdering.sorted(rows, key: key, ascending: true).map(\.pid), [500, 600, 1], key)
        }
    }

    func testCPUOrderBreaksTiesOnThePID() throws {
        let rows = [try entry(30, "c", cpu: 5), try entry(10, "a", cpu: 5), try entry(20, "b", cpu: 9)]
        XCTAssertEqual(ProcessOrdering.sorted(rows, key: "cpu", ascending: false).map(\.pid), [20, 10, 30])
        XCTAssertEqual(ProcessOrdering.sorted(rows, key: "cpu", ascending: true).map(\.pid), [10, 30, 20], "ties keep PID order both ways")
    }

    func testNamesAreOrderedIgnoringCase() throws {
        let rows = [try entry(1, "zsh"), try entry(2, "Activity"), try entry(3, "adb"), try entry(4, "Zoom")]
        XCTAssertEqual(ProcessOrdering.sorted(rows, key: "name", ascending: true).map(\.name), ["Activity", "adb", "Zoom", "zsh"])
    }

    func testMemoryPIDAndUserOrders() throws {
        let rows = [try entry(5, "a", rss: 10, user: "b"), try entry(2, "b", rss: 30, user: "a"), try entry(9, "c", rss: 20, user: "c")]
        XCTAssertEqual(ProcessOrdering.sorted(rows, key: "memory", ascending: false).map(\.pid), [2, 9, 5])
        XCTAssertEqual(ProcessOrdering.sorted(rows, key: "pid", ascending: true).map(\.pid), [2, 5, 9])
        XCTAssertEqual(ProcessOrdering.sorted(rows, key: "user", ascending: true).map(\.pid), [2, 5, 9])
        XCTAssertEqual(ProcessOrdering.sorted(rows, key: "something-unknown", ascending: false).count, 3, "an unknown key falls back to CPU")
    }

    func testGrowthPutsRowsWithoutAReadingLastBothWays() throws {
        let rows = [try entry(1, "a"), try entry(2, "b"), try entry(3, "c")]
        let growth: [Int32: Int64] = [1: 50, 3: -20]
        XCTAssertEqual(ProcessOrdering.sorted(rows, key: "growth", ascending: false, growth: growth).map(\.pid), [1, 3, 2])
        XCTAssertEqual(ProcessOrdering.sorted(rows, key: "growth", ascending: true, growth: growth).map(\.pid), [3, 1, 2])
    }

    // The busiest-process chips pick a row that a name sort can put far below the first rows: choosing it has to keep
    // it in the shortened list, or nothing gets selected.
    @MainActor func testChoosingAProcessKeepsItInTheShortenedList() throws {
        let rows = try (1...200).map { try entry(Int32($0), "p\($0)") }
        let state = ProcessListState()
        state.search = "x"
        state.scope = .app
        state.choose(rows[199])
        XCTAssertEqual(state.search, "")
        XCTAssertEqual(state.scope, .all)
        XCTAssertEqual(state.selectedPID, 200)
        let kept = ProcessRowLimit.apply(rows, limit: 60, keeping: state.selectedIdentity)
        XCTAssertTrue(kept.contains { $0.pid == 200 })
        XCTAssertEqual(state.revealRequest, 1, "the table is asked to scroll to it")
    }

    func testTheLimitKeepsTheFirstRowsAndTheSelectedOne() throws {
        let rows = try (1...10).map { try entry(Int32($0), "p\($0)") }
        XCTAssertEqual(ProcessRowLimit.apply(rows, limit: 3, keeping: nil).map(\.pid), [1, 2, 3])
        XCTAssertEqual(ProcessRowLimit.apply(rows, limit: 3, keeping: rows[7].identity).map(\.pid), [1, 2, 3, 8], "the selected row is not dropped")
        XCTAssertEqual(ProcessRowLimit.apply(rows, limit: 3, keeping: rows[1].identity).map(\.pid), [1, 2, 3], "already inside: not added twice")
        XCTAssertEqual(ProcessRowLimit.apply(rows, limit: nil, keeping: nil).count, 10, "no limit shows every row")
        XCTAssertEqual(ProcessRowLimit.apply(rows, limit: 50, keeping: nil).count, 10)
        XCTAssertTrue(ProcessRowLimit.apply(rows, limit: 0, keeping: nil).isEmpty)
    }
}
