import Foundation
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// The Güç Zamanlaması editor keeps unsaved repeating edits until they are saved or discarded.
@MainActor
final class PowerScheduleModelTests: XCTestCase {
    /// `apply` runs off the main actor while the test reads on it, so every field is behind the lock.
    private final class FakeBackend: PowerScheduleBackend, @unchecked Sendable {
        private let lock = NSLock()
        private var storedSnapshot: PowerScheduleSnapshot
        private var storedFailure: Error?
        private var storedCommands: [String] = []

        init(_ snapshot: PowerScheduleSnapshot) { storedSnapshot = snapshot }

        var snapshot: PowerScheduleSnapshot {
            get { lock.withLock { storedSnapshot } }
            set { lock.withLock { storedSnapshot = newValue } }
        }
        var failure: Error? {
            get { lock.withLock { storedFailure } }
            set { lock.withLock { storedFailure = newValue } }
        }
        var commands: [String] { lock.withLock { storedCommands } }

        func read() -> PowerScheduleSnapshot { snapshot }

        func apply(_ command: String) async throws {
            let failure = lock.withLock { () -> Error? in
                storedCommands.append(command)
                return storedFailure
            }
            if let failure { throw failure }
        }
    }

    private let stored = PowerScheduleSnapshot(powerOn: RepeatingPowerEvent(kind: .wakeOrPowerOn, minutes: 8 * 60, days: .weekdays))

    func testAPassedOneTimeEventLeavesTheListWithoutLosingEdits() async {
        let soon = ScheduledPowerEvent(kind: .wake, date: Date().addingTimeInterval(0.3), owner: "")
        let backend = FakeBackend(PowerScheduleSnapshot(powerOn: stored.powerOn, scheduled: [soon]))
        let model = PowerScheduleModel(backend: backend)
        model.onTime = PowerScheduleModel.date(minutes: 7 * 60)
        backend.snapshot = stored // pmset no longer lists the event once it has fired
        await model.reloadWhenNextEventPasses()
        XCTAssertTrue(model.snapshot.scheduled.isEmpty)
        XCTAssertEqual(PowerScheduleModel.minutes(model.onTime), 7 * 60, "the edit survives")
    }

    func testAddingAOneTimeEventKeepsUnsavedRepeatingEdits() async {
        let backend = FakeBackend(stored)
        let model = PowerScheduleModel(backend: backend)
        model.onTime = PowerScheduleModel.date(minutes: 7 * 60)
        XCTAssertTrue(model.hasChanges)

        model.oneTimeDate = Date().addingTimeInterval(7_200)
        await model.addOneTime()?.value

        XCTAssertEqual(backend.commands.count, 1)
        XCTAssertEqual(PowerScheduleModel.minutes(model.onTime), 7 * 60, "the edit survives")
        XCTAssertTrue(model.hasChanges)
    }

    func testACancelledPasswordPromptKeepsTheEdits() async {
        let backend = FakeBackend(stored)
        backend.failure = AdministratorShell.Failure.cancelled
        let model = PowerScheduleModel(backend: backend)
        model.onTime = PowerScheduleModel.date(minutes: 6 * 60)

        await model.applyRepeating()?.value

        XCTAssertEqual(PowerScheduleModel.minutes(model.onTime), 6 * 60)
        XCTAssertTrue(model.hasChanges)
    }

    func testASuccessfulSaveTakesTheStoredSchedule() async {
        let backend = FakeBackend(stored)
        let model = PowerScheduleModel(backend: backend)
        model.onTime = PowerScheduleModel.date(minutes: 9 * 60)
        backend.snapshot = PowerScheduleSnapshot(powerOn: RepeatingPowerEvent(kind: .wakeOrPowerOn, minutes: 9 * 60, days: .weekdays))

        await model.applyRepeating()?.value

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

        model.onDays = .weekdays
        model.offEnabled = true
        model.offDays = []
        XCTAssertTrue(model.isMissingDays)
        XCTAssertFalse(model.canSave)
    }

    func testAFailedSaveKeepsTheEdits() async {
        let backend = FakeBackend(stored)
        backend.failure = AdministratorShell.Failure.failed(code: 1, message: "pmset")
        let model = PowerScheduleModel(backend: backend)
        model.onTime = PowerScheduleModel.date(minutes: 5 * 60)

        await model.applyRepeating()?.value

        XCTAssertEqual(PowerScheduleModel.minutes(model.onTime), 5 * 60)
        XCTAssertEqual(model.message?.tone, .warning)
    }

    func testEditsMadeWhileACommandRunsAreKept() async {
        let backend = FakeBackend(stored)
        let model = PowerScheduleModel(backend: backend)
        model.oneTimeDate = Date().addingTimeInterval(7_200)
        let running = model.addOneTime()
        model.onTime = PowerScheduleModel.date(minutes: 10 * 60) // during the password prompt

        await running?.value

        XCTAssertEqual(PowerScheduleModel.minutes(model.onTime), 10 * 60)
    }

    func testASaveThatStoresSomethingElseShowsWhatWasStored() async {
        let backend = FakeBackend(stored)
        let model = PowerScheduleModel(backend: backend)
        model.onTime = PowerScheduleModel.date(minutes: 9 * 60)
        backend.snapshot = PowerScheduleSnapshot() // pmset kept nothing

        await model.applyRepeating()?.value

        XCTAssertFalse(model.onEnabled)
        XCTAssertFalse(model.hasChanges)
    }

    func testASecondCommandWhileBusyIsIgnored() async {
        let backend = FakeBackend(stored)
        let model = PowerScheduleModel(backend: backend)
        model.oneTimeDate = Date().addingTimeInterval(7_200)
        let first = model.addOneTime()
        XCTAssertNil(model.addOneTime())
        await first?.value
        XCTAssertEqual(backend.commands.count, 1)
    }
}
