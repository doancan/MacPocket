import Foundation
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// The Güç Zamanlaması editor keeps unsaved repeating edits until they are saved or discarded.
@MainActor
final class PowerScheduleModelTests: XCTestCase {
    private final class FakeBackend: PowerScheduleBackend, @unchecked Sendable {
        // Touched only from the main actor: the model reads and applies from there.
        var snapshot: PowerScheduleSnapshot
        var failure: Error?
        private(set) var commands: [String] = []

        init(_ snapshot: PowerScheduleSnapshot) { self.snapshot = snapshot }

        func read() -> PowerScheduleSnapshot { snapshot }

        func apply(_ command: String) async throws {
            commands.append(command)
            if let failure { throw failure }
        }
    }

    private let stored = PowerScheduleSnapshot(powerOn: RepeatingPowerEvent(kind: .wakeOrPowerOn, minutes: 8 * 60, days: .weekdays))

    func testAddingAOneTimeEventKeepsUnsavedRepeatingEdits() async {
        let backend = FakeBackend(stored)
        let model = PowerScheduleModel(backend: backend)
        model.onTime = PowerScheduleModel.date(minutes: 7 * 60)
        XCTAssertTrue(model.hasChanges)

        model.oneTimeDate = Date().addingTimeInterval(7_200)
        model.addOneTime()
        await waitUntilIdle(model)

        XCTAssertEqual(backend.commands.count, 1)
        XCTAssertEqual(PowerScheduleModel.minutes(model.onTime), 7 * 60, "the edit survives")
        XCTAssertTrue(model.hasChanges)
    }

    func testACancelledPasswordPromptKeepsTheEdits() async {
        let backend = FakeBackend(stored)
        backend.failure = AdministratorShell.Failure.cancelled
        let model = PowerScheduleModel(backend: backend)
        model.onTime = PowerScheduleModel.date(minutes: 6 * 60)

        model.applyRepeating()
        await waitUntilIdle(model)

        XCTAssertEqual(PowerScheduleModel.minutes(model.onTime), 6 * 60)
        XCTAssertTrue(model.hasChanges)
    }

    func testASuccessfulSaveTakesTheStoredSchedule() async {
        let backend = FakeBackend(stored)
        let model = PowerScheduleModel(backend: backend)
        model.onTime = PowerScheduleModel.date(minutes: 9 * 60)
        backend.snapshot = PowerScheduleSnapshot(powerOn: RepeatingPowerEvent(kind: .wakeOrPowerOn, minutes: 9 * 60, days: .weekdays))

        model.applyRepeating()
        await waitUntilIdle(model)

        XCTAssertFalse(model.hasChanges)
        XCTAssertEqual(model.snapshot, backend.snapshot)
    }

    func testAnEventWithoutDaysCannotBeSaved() {
        let backend = FakeBackend(stored)
        let model = PowerScheduleModel(backend: backend)
        model.onDays = []

        XCTAssertTrue(model.hasChanges)
        XCTAssertTrue(model.isMissingDays)
        XCTAssertFalse(model.canSave)
        model.applyRepeating()
        XCTAssertTrue(backend.commands.isEmpty, "nothing reaches pmset, which would drop the event and report success")
    }

    private func waitUntilIdle(_ model: PowerScheduleModel) async {
        for _ in 0..<200 where model.busy { await Task.yield() }
        XCTAssertFalse(model.busy)
    }
}
