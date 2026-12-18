import Combine
import MacPocketTestSupport
import XCTest
@testable import MacPocketCore
@testable import MacPocketApp

/// The Shortcuts actions for Keep Awake run the model's own start and stop, on a fake sleep controller here.
@MainActor final class KeepAwakeIntentsTests: XCTestCase {
    private var store: TemporaryDefaults!

    override func setUp() async throws { store = try TemporaryDefaults() }
    override func tearDown() async throws { try store.remove() }

    private func model() -> PocketModel {
        PocketModel(sleepController: RecordingSleepController(), startMonitoring: false, awakePreferences: store.defaults)
    }

    func testStartingForMinutesKeepsTheMacAwakeUntilThen() async {
        let model = model()
        let outcome = await KeepAwakeIntentRunner.start(minutes: 45, model: model)
        XCTAssertTrue(outcome.awake)
        XCTAssertEqual(model.awakeSession?.active, true)
        let remaining = try? XCTUnwrap(model.awakeSession?.endsAt).timeIntervalSinceNow
        XCTAssertEqual(remaining ?? 0, 45 * 60, accuracy: 5)
    }

    func testStartingWithoutMinutesKeepsTheMacAwakeUntilStopped() async {
        let model = model()
        let outcome = await KeepAwakeIntentRunner.start(minutes: nil, model: model)
        XCTAssertTrue(outcome.awake)
        XCTAssertNil(model.awakeSession?.endsAt)
    }

    func testStoppingEndsTheSessionAndSaysSoWhenNothingRuns() async {
        let model = model()
        _ = await KeepAwakeIntentRunner.start(minutes: 10, model: model)
        let stopped = await KeepAwakeIntentRunner.stop(model: model)
        XCTAssertFalse(stopped.awake)
        XCTAssertNotEqual(model.awakeSession?.active, true)
        let again = await KeepAwakeIntentRunner.stop(model: model)
        XCTAssertFalse(again.awake)
        XCTAssertNotEqual(again.message, stopped.message, "a second stop says nothing was running")
    }

    func testTheActionsRangeIsTheLongestSessionAllowed() {
        XCTAssertEqual(KeepAwakeIntentRunner.maximumMinutes, 10_080)
    }

    func testAnOutOfRangeDurationIsRefusedWithTheReason() async {
        let model = model()
        let outcome = await KeepAwakeIntentRunner.start(minutes: KeepAwakeIntentRunner.maximumMinutes + 1, model: model)
        XCTAssertFalse(outcome.awake)
        XCTAssertEqual(outcome.message, model.awakeError)
    }

    func testTaskManagerAndHomebrewOpenTheirTabs() {
        let everything = Set(PocketModule.allCases)
        let modules = PocketModuleAccess(available: { everything }, show: { _ in }, changes: Empty().eraseToAnyPublisher())
        let navigation = PocketNavigation(launch: LaunchDestination(page: .overview), modules: modules)
        PocketPageIntentValue.taskManager.open(in: navigation)
        XCTAssertEqual(navigation.page, .performance)
        XCTAssertEqual(navigation.performanceTab, .processes)
        PocketPageIntentValue.homebrew.open(in: navigation)
        XCTAssertEqual(navigation.page, .developer)
        XCTAssertEqual(navigation.developerTab, .homebrew)
        XCTAssertEqual(PocketPageIntentValue.homebrew.owners, [.developer])
        XCTAssertEqual(PocketPageIntentValue.allCases.map(\.rawValue).prefix(14),
                       ["overview", "performance", "power", "menuBar", "diskManager", "cleanup", "storage", "applications", "tools",
                        "network", "connectionDiagnosis", "ssh", "benchmark", "developer"], "saved shortcuts keep their pages")
    }
}
