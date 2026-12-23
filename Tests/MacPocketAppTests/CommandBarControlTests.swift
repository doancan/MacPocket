import XCTest
@testable import MacPocketCore
@testable import MacPocketApp

/// The Command Bar's rows for a recording and Keep Awake: which are offered in each state, and what Return may still do
/// when the state changed while the bar was open.
@MainActor final class CommandBarControlTests: XCTestCase {
    private typealias State = CommandBarControl.State

    private let session = AwakeSession(startedAt: Date(timeIntervalSince1970: 1_800_000_000), endsAt: nil, keepDisplayAwake: false)

    func testRowsFollowTheState() {
        XCTAssertEqual(CommandBarControl.offered(in: State()), [], "the recorder's module is off")
        XCTAssertEqual(CommandBarControl.offered(in: State(recorderRunning: true)), [.startRecording])
        XCTAssertEqual(CommandBarControl.offered(in: State(recorderRunning: true, recording: true)), [.stopRecording, .pauseRecording])
        XCTAssertEqual(CommandBarControl.offered(in: State(recorderRunning: true, recording: true, paused: true)), [.stopRecording, .resumeRecording])
        XCTAssertEqual(CommandBarControl.offered(in: State(recorderRunning: true, recorderBusy: true)), [], "starting, or saving the file")
        XCTAssertEqual(CommandBarControl.offered(in: State(awake: session)), [.stopKeepingAwake])
        let ended = AwakeSession(startedAt: session.startedAt, endsAt: nil, keepDisplayAwake: false, active: false)
        XCTAssertEqual(CommandBarControl.offered(in: State(awake: ended)), [])
    }

    func testAnOutdatedRowDoesNothing() {
        let idle = State(recorderRunning: true), recording = State(recorderRunning: true, recording: true)
        let paused = State(recorderRunning: true, recording: true, paused: true)
        XCTAssertFalse(CommandBarControl.stopRecording.isOffered(in: idle), "a row that said stop never starts")
        XCTAssertFalse(CommandBarControl.startRecording.isOffered(in: recording), "a row that said start never stops")
        XCTAssertFalse(CommandBarControl.pauseRecording.isOffered(in: paused), "a row that said pause never resumes")
        XCTAssertFalse(CommandBarControl.resumeRecording.isOffered(in: recording), "a row that said resume never pauses")
        XCTAssertFalse(CommandBarControl.stopKeepingAwake.isOffered(in: idle))
        XCTAssertTrue(CommandBarControl.stopRecording.isOffered(in: paused))
    }

    func testARowKeepsItsIdentityWhileItsTitleChanges() {
        XCTAssertEqual(CommandBarControl.startRecording.id, CommandBarControl.stopRecording.id, "a pin and the recents survive")
        XCTAssertEqual(CommandBarControl.pauseRecording.id, CommandBarControl.resumeRecording.id)
        for state in [State(recorderRunning: true, recording: true, awake: session), State(recorderRunning: true, recording: true, paused: true)] {
            let rows = CommandBarControl.offered(in: state)
            XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        }
    }

    func testRowsAreFoundInTurkishAndEnglish() {
        let state = State(recorderRunning: true, recording: true, awake: session)
        let entries = CommandBarControl.offered(in: state).map { $0.entry(in: state).search }
        for (query, id) in [("ekran kaydı", CommandBarControl.stopRecording.id), ("record", CommandBarControl.stopRecording.id),
                            ("uyanık", CommandBarControl.stopKeepingAwake.id), ("keep awake", CommandBarControl.stopKeepingAwake.id)] {
            XCTAssertTrue(CommandSearch.results(entries, query: query, kind: .action).contains { $0.id == id }, query)
        }
    }

    func testRecordingRowsBelongToTheRecorderModule() {
        for control in [CommandBarControl.startRecording, .stopRecording, .pauseRecording, .resumeRecording] {
            XCTAssertEqual(CommandBarService.Entry.Target.control(control).owners, [.recorder])
        }
        XCTAssertEqual(CommandBarService.Entry.Target.control(.stopKeepingAwake).owners, [])
    }

    func testTheAppListIsReadAgainAfterAMinuteOrAClockSetBack() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(CommandBarService.applicationsAreStale(readAt: now - 30, now: now))
        XCTAssertTrue(CommandBarService.applicationsAreStale(readAt: now - 61, now: now))
        XCTAssertTrue(CommandBarService.applicationsAreStale(readAt: now + 86_400, now: now))
    }
}
