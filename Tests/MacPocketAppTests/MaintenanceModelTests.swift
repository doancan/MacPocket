import MacPocketCore
import XCTest
@testable import MacPocketApp

/// Bakım's run belongs to the app, not to the page that started it.
@MainActor
final class MaintenanceModelTests: XCTestCase {
    func testARunFinishedAfterThePageClosedStillSavesItsResults() async throws {
        let defaults = temporaryDefaults()
        let gate = AsyncStream<Void>.makeStream()
        var model: MaintenanceModel? = MaintenanceModel(defaults: defaults) { batch, _ in
            for await _ in gate.stream { break }
            return batch.map { MaintenanceResult(task: $0, outcome: .ran(seconds: 1, note: nil)) }
        }
        let task = try XCTUnwrap(model?.tasks.first { $0.id == .quickLook })
        model?.run(task)
        weak let released = model
        model = nil
        gate.continuation.yield()
        for _ in 0..<200 where defaults.data(forKey: MaintenanceModel.lastRunKey) == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(defaults.data(forKey: MaintenanceModel.lastRunKey), "the finished run's result was saved")
        XCTAssertNil(released, "the model is let go once the run is over")
    }

    func testEveryOpeningOfThePageShowsTheSameRun() {
        XCTAssertTrue(MaintenanceView().model === MaintenanceView().model)
    }
}
