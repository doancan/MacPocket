import XCTest
import MacPocketUI
@testable import MacPocketCore
@testable import MacPocketProcesses

/// Values are given for a Mac with 10 CPUs: 100 per core is 10 % of the Mac.
final class CPUCauseTests: XCTestCase {
    private func process(_ pid: Int32, _ name: String, cpu: Double, path: String = "/usr/bin/tool", shortLived: Double? = nil,
                         names: [String]? = nil) -> ProcessEntry {
        ProcessEntry(pid: pid, name: name, user: "u", state: "running", cpuPercent: cpu, cpuSampleAvailable: true, residentBytes: 1,
                     memorySampleAvailable: true, threadCount: 1, parentPID: 1, command: path,
                     identity: ProcessIdentity(pid: pid, startSeconds: 1, startMicroseconds: 0, effectiveUserID: 501, realUserID: 501,
                                               executablePath: path),
                     canTerminate: true, shortLivedCPUPercent: shortLived, shortLivedNames: names)
    }

    private func cause(_ own: [ProcessEntry], others: [ProcessEntry] = [], total: Double? = 90, measured: Bool = true) -> CPUCause? {
        var snapshot = ProcessSnapshot(capturedAt: Date(timeIntervalSince1970: 0), processes: own, listedProcessCount: own.count, unreadableProcessCount: 0)
        snapshot.otherUserProcesses = others
        snapshot.unattributedCPUPercent = measured ? 2 : nil
        return CPUCause(snapshot, systemCPUPercent: total, logicalCPUCount: 10)
    }

    func testItNamesTheMainUsersWithTheirShareOfTheMac() {
        let found = cause([process(1, "tsc", cpu: 420), process(2, "Mail", cpu: 20)], others: [process(3, "WindowServer", cpu: 91)])
        XCTAssertEqual(found?.subject, "tsc")
        XCTAssertEqual(found?.summary, "tsc (\(pocketPercent(42))), WindowServer (\(pocketPercent(9)))")
    }

    func testItNamesTheShortLivedProgramsThatWereSeen() {
        let shell = process(1, "zsh", cpu: 330, shortLived: 320, names: ["tsc", "esbuild", "clang"])
        XCTAssertEqual(cause([shell])?.summary, "zsh + tsc, esbuild (\(pocketPercent(33)))")
        XCTAssertEqual(cause([shell])?.subject, "zsh + tsc, esbuild")
        XCTAssertEqual(cause([shell, process(2, "node", cpu: 200)])?.summary, "zsh + tsc (\(pocketPercent(33))), node (\(pocketPercent(20)))",
                       "one name each next to another user")
    }

    func testManyProcessesOfOneProgramAreOneCause() {
        let compilers = (1...9).map { process($0, "swift-frontend", cpu: 90) }
        XCTAssertEqual(cause(compilers)?.summary, "swift-frontend ×9 (\(pocketPercent(81)))")
        let app = "/Applications/Browser.app/Contents/"
        XCTAssertEqual(cause([process(1, "Browser", cpu: 200, path: app + "MacOS/Browser"), process(2, "Helper", cpu: 300, path: app + "Helper")])?.subject,
                       "Browser ×2")
    }

    func testTheCountLeavesIdleProcessesOut() {
        let idle = (10...60).map { process($0, "bun", cpu: 0.1) }
        XCTAssertEqual(cause([process(1, "bun", cpu: 300), process(2, "bun", cpu: 200)] + idle)?.subject, "bun ×2")
        XCTAssertEqual(cause([process(1, "bun", cpu: 300)] + idle)?.subject, "bun")
    }

    func testAProgramThatStartsItselfIsNotNamedTwice() {
        let same = [process(1, "bun", cpu: 300, shortLived: 100, names: ["bun", "tsc"]), process(2, "bun", cpu: 200)]
        XCTAssertEqual(cause(same)?.subject, "bun ×2 + tsc")
    }

    func testNobodyIsBlamedWithoutAClearShare() {
        XCTAssertNil(cause((1...12).map { process($0, "tool\($0)", cpu: 75) }), "twelve programs with 7.5 % each")
        XCTAssertNil(cause([process(1, "Mail", cpu: 40)], total: 5), "4 % of a calm Mac is no cause")
        XCTAssertNil(cause([]))
    }

    func testNothingIsNamedWhenNothingWasMeasured() {
        XCTAssertNil(cause([process(1, "tsc", cpu: 420)], measured: false))
        XCTAssertNil(cause([process(1, "tsc", cpu: 420)], total: nil))
    }
}
