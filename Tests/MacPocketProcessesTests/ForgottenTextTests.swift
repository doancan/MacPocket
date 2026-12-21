import XCTest
@testable import MacPocketCore
@testable import MacPocketProcesses

/// The guard's wording names what is busy, where it runs, when someone last typed there and what Stop ends.
@MainActor
final class ForgottenTextTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func identity(_ pid: Int32, _ path: String) -> ProcessIdentity {
        ProcessIdentity(pid: pid, startSeconds: 1_000, startMicroseconds: 0, effectiveUserID: 501, realUserID: 501, executablePath: path)
    }

    /// The incident's work after the fix: swift-build under a Claude Code session in a Ghostty tab, 40 compilers below it.
    private func agentBuild(idle: TimeInterval? = 2 * 3_600) -> ForgottenFinding {
        var members = [identity(602, "/usr/bin/swift-build")]
        members += (0..<40).map { identity(700 + Int32($0), "/usr/bin/swift-frontend") }
        members += [identity(603, "/bin/zsh"), identity(604, "/usr/bin/ld"), identity(605, "/usr/bin/xcrun")]
        var finding = ForgottenFinding(
            key: ForgottenGroupKey(root: members[0]), category: .buildTool, title: "swift-build", executablePath: "/usr/bin/swift-build",
            memberCount: members.count, cpuPercent: 380, runningFor: 40 * 60, highSince: now, supervisor: "claude",
            restartsItself: false, allowedActions: [.stop, .exempt, .snooze, .openProcesses], members: members, simulator: nil,
            exemptionTarget: .executablePath("/usr/bin/swift-build"))
        finding.supervisorHost = "Ghostty"
        finding.runsInTerminal = true
        finding.terminalIdleFor = idle
        finding.busiestName = "swift-frontend"
        return finding
    }

    private func orphan() -> ForgottenFinding {
        let root = identity(500, "/usr/local/bin/worker")
        return ForgottenFinding(
            key: ForgottenGroupKey(root: root), category: .other, title: "worker", executablePath: root.executablePath,
            memberCount: 1, cpuPercent: 90, runningFor: 3_600, highSince: now, supervisor: nil, restartsItself: false,
            allowedActions: [.stop, .exempt, .snooze, .openProcesses], members: [root], simulator: nil,
            exemptionTarget: .executablePath(root.executablePath))
    }

    func testTheTitleNamesWhatIsBusy() {
        XCTAssertEqual(ForgottenText.displayTitle(agentBuild()), "swift-frontend")
        XCTAssertEqual(ForgottenText.displayTitle(orphan()), "worker")
        XCTAssertTrue(ForgottenText.notificationTitle(agentBuild(), kind: .finding, graceSeconds: 60).contains("swift-frontend"))
    }

    func testTheOwnerNamesTheAgentSessionAndItsTerminalApp() {
        XCTAssertEqual(ForgottenText.owner(agentBuild()), "Ghostty içindeki Claude Code oturumunda")
        XCTAssertEqual(ForgottenText.owner(orphan()), "Sahipsiz")
    }

    func testTheSummaryShowsTheLastInput() {
        let summary = ForgottenText.summary(agentBuild())
        XCTAssertTrue(summary.contains("Claude Code oturumunda"), summary)
        XCTAssertTrue(summary.hasSuffix("son giriş \(ForgottenText.duration(2 * 3_600)) önce"), summary)
        XCTAssertFalse(ForgottenText.summary(agentBuild(idle: nil)).contains("son giriş"))
        XCTAssertFalse(ForgottenText.summary(orphan()).contains("son giriş"))
    }

    func testTheNotificationSaysWhereItRunsAndWhenSomeoneLastTyped() {
        let body = ForgottenText.notificationBody(agentBuild(), kind: .finding)
        XCTAssertTrue(body.contains("Ghostty içindeki Claude Code oturumunda çalışıyor."), body)
        XCTAssertTrue(body.contains("son giriş \(ForgottenText.duration(2 * 3_600)) önce"), body)
        XCTAssertFalse(body.contains("pencere ya da terminal açık değil"), body)
    }

    func testTheStopScopeCountsTheProcessesAndNamesTheMainOnes() {
        XCTAssertEqual(ForgottenText.stopScope(agentBuild()),
                       "44 süreç durur: swift-frontend ×40, swift-build, zsh… Bu arada başlattıkları da durur.")
        XCTAssertEqual(ForgottenText.stopScope(orphan()), "1 süreç durur: worker.")
    }

    func testStoppingTerminalWorkSaysSoAndThatTheSessionStays() {
        let explanation = ForgottenText.stopExplanation(agentBuild())
        XCTAssertTrue(explanation.hasPrefix("Bu terminal sekmesinde çalışan iş durur."), explanation)
        XCTAssertTrue(explanation.contains("Claude Code oturumu açık kalır"), explanation)
        XCTAssertTrue(explanation.contains("44 süreç durur"), explanation)
        XCTAssertFalse(ForgottenText.stopExplanation(orphan()).contains("terminal"))
    }

    func testTerminalOrSupervisedWorkNeverOffersDontAskAgain() {
        XCTAssertTrue(agentBuild().stopsWorkWhereAPersonWorks)
        XCTAssertFalse(orphan().stopsWorkWhereAPersonWorks)
    }
}
