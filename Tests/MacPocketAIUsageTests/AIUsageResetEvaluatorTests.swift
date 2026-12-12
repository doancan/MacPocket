import Foundation
import MacPocketTestSupport
import UsageCore
import XCTest
@testable import MacPocketAIUsage

final class AIUsageResetEvaluatorTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let hour: TimeInterval = 3_600

    private func snapshot(used: Double, resetsAt: Date?) -> UsageSnapshot {
        UsageSnapshot(provider: .claude, fetchedAt: start, limits: [
            UsageLimit(id: "session", label: "Session", percentUsed: used, resetsAt: resetsAt, severity: .normal)
        ], status: .ok)
    }

    /// The state after the critical alert fired for the window that ends at `reset`.
    private func criticalFired(resetsAt reset: Date?) -> NotificationState {
        var state = NotificationState()
        _ = ThresholdEvaluator.evaluate(snapshot(used: 92, resetsAt: reset), state: &state, warning: 65, critical: 85)
        return state
    }

    func testACriticalLimitThatResetIsToldOnce() {
        let reset = start.addingTimeInterval(hour)
        var state = criticalFired(resetsAt: reset)
        let later = start.addingTimeInterval(2 * hour)
        let fresh = snapshot(used: 4, resetsAt: reset.addingTimeInterval(5 * hour))
        XCTAssertEqual(AIUsageResetEvaluator.evaluate(fresh, state: &state, critical: 85, now: later).map(\.id), ["session"])
        XCTAssertTrue(AIUsageResetEvaluator.evaluate(fresh, state: &state, critical: 85, now: later).isEmpty)
    }

    func testNothingBeforeTheWindowEnds() {
        let reset = start.addingTimeInterval(hour)
        var state = criticalFired(resetsAt: reset)
        XCTAssertTrue(AIUsageResetEvaluator.evaluate(snapshot(used: 40, resetsAt: reset), state: &state, critical: 85,
                                                     now: start.addingTimeInterval(30 * 60)).isEmpty)
    }

    func testAReadingStillCriticalAfterTheWindowIsNotAReset() {
        let reset = start.addingTimeInterval(hour)
        var state = criticalFired(resetsAt: reset)
        XCTAssertTrue(AIUsageResetEvaluator.evaluate(snapshot(used: 95, resetsAt: reset), state: &state, critical: 85,
                                                     now: start.addingTimeInterval(2 * hour)).isEmpty)
    }

    func testALimitThatNeverReachedCriticalIsNotTold() {
        var state = NotificationState()
        XCTAssertTrue(AIUsageResetEvaluator.evaluate(snapshot(used: 3, resetsAt: start.addingTimeInterval(hour)), state: &state,
                                                     critical: 85, now: start.addingTimeInterval(2 * hour)).isEmpty)
    }

    func testALimitWithoutAResetTimeIsNotTold() {
        var state = criticalFired(resetsAt: nil)
        XCTAssertTrue(AIUsageResetEvaluator.evaluate(snapshot(used: 3, resetsAt: nil), state: &state, critical: 85,
                                                     now: start.addingTimeInterval(9 * hour)).isEmpty)
    }

    func testAResetWithoutANewResetTimeIsStillTold() {
        var state = criticalFired(resetsAt: start.addingTimeInterval(hour))
        XCTAssertEqual(AIUsageResetEvaluator.evaluate(snapshot(used: 0, resetsAt: nil), state: &state, critical: 85,
                                                      now: start.addingTimeInterval(2 * hour)).count, 1)
    }
}

private final class ScriptedProvider: UsageProvider, @unchecked Sendable {
    let id: ProviderID = .claude
    private let lock = NSLock()
    private var readings: [(Double, Date)]
    init(_ readings: [(Double, Date)]) { self.readings = readings }
    func fetch() async throws -> FetchOutcome {
        let (used, reset) = lock.withLock { readings.removeFirst() }
        let limit = UsageLimit(id: "session", label: "Session", percentUsed: used, resetsAt: reset, severity: .normal)
        return FetchOutcome(snapshot: UsageSnapshot(provider: .claude, fetchedAt: .now, limits: [limit], status: .ok), requestSent: true)
    }
}

@MainActor
final class AIUsageResetNoticeTests: XCTestCase {
    private func service(_ provider: ScriptedProvider, resetAlerts: Bool) -> AIUsageService {
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil) { _, _ in provider }
        _ = service.add(AIUsageAccount(name: "Work", source: .claudeKeychain(service: "Claude Code-credentials-work", account: "test")))
        var settings = service.settings
        settings.alertsEnabled = true
        settings.resetAlertsEnabled = resetAlerts
        service.setSettings(settings)
        service.setEnabled(true)
        return service
    }

    func testTheServiceTellsWhenACriticalLimitResets() async {
        let now = Date()
        let reset = now.addingTimeInterval(3_600)
        let service = service(ScriptedProvider([(92, reset), (3, reset.addingTimeInterval(5 * 3_600))]), resetAlerts: true)
        var received: [AIUsageNotice] = []
        service.onAlerts = { received += $0 }
        await service.refresh(now: now)
        await service.refresh(manual: true, now: now.addingTimeInterval(2 * 3_600))
        XCTAssertEqual(received.map(\.kind), [.threshold(.critical), .reset])
        service.stop()
    }

    func testTheResetNoticeCanBeTurnedOff() async {
        let now = Date()
        let reset = now.addingTimeInterval(3_600)
        let service = service(ScriptedProvider([(92, reset), (3, reset.addingTimeInterval(5 * 3_600))]), resetAlerts: false)
        var received: [AIUsageNotice] = []
        service.onAlerts = { received += $0 }
        await service.refresh(now: now)
        await service.refresh(manual: true, now: now.addingTimeInterval(2 * 3_600))
        XCTAssertEqual(received.map(\.kind), [.threshold(.critical)])
        service.stop()
    }

    func testOlderSettingsTurnTheResetNoticeOn() throws {
        let defaults = temporaryDefaults()
        defaults.set(Data(#"{"alertsEnabled":true}"#.utf8), forKey: AIUsageSettings.key)
        XCTAssertTrue(AIUsageSettings.load(from: defaults).resetAlertsEnabled)
    }
}
