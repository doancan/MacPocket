import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class AwakeResumeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func data(display: Bool = true, endsAt: Date?) -> Data {
        try! JSONEncoder().encode(AwakeResumeRecord(keepDisplayAwake: display, endsAt: endsAt))
    }

    func testTimedSessionStillInTheFutureResumesWithRemainingTime() {
        let decision = AwakeResume.decide(recordData: data(display: false, endsAt: now.addingTimeInterval(600)), now: now, enabled: true)
        XCTAssertEqual(decision, .resume(durationSeconds: 600, keepDisplayAwake: false))
    }

    func testTimedSessionThatEndedDoesNotResume() {
        XCTAssertEqual(AwakeResume.decide(recordData: data(endsAt: now.addingTimeInterval(-1)), now: now, enabled: true), .skip)
        XCTAssertEqual(AwakeResume.decide(recordData: data(endsAt: now), now: now, enabled: true), .skip)
        XCTAssertEqual(AwakeResume.decide(recordData: data(endsAt: now.addingTimeInterval(0.5)), now: now, enabled: true), .skip)
    }

    func testIndefiniteSessionResumesWithItsDisplayChoice() {
        XCTAssertEqual(AwakeResume.decide(recordData: data(display: true, endsAt: nil), now: now, enabled: true),
                       .resume(durationSeconds: nil, keepDisplayAwake: true))
        XCTAssertEqual(AwakeResume.decide(recordData: data(display: false, endsAt: nil), now: now, enabled: true),
                       .resume(durationSeconds: nil, keepDisplayAwake: false))
    }

    func testSettingOffNeverResumes() {
        XCTAssertEqual(AwakeResume.decide(recordData: data(endsAt: nil), now: now, enabled: false), .skip)
    }

    func testMissingOrCorruptRecordNeverResumes() {
        XCTAssertEqual(AwakeResume.decide(recordData: nil, now: now, enabled: true), .skip)
        XCTAssertEqual(AwakeResume.decide(recordData: Data("not json".utf8), now: now, enabled: true), .skip)
        XCTAssertEqual(AwakeResume.decide(recordData: Data("{\"keepDisplayAwake\":\"yes\"}".utf8), now: now, enabled: true), .skip)
    }

    func testRemainingBeyondTheMaximumDurationIsTreatedAsInvalid() {
        let far = now.addingTimeInterval(SleepController.maximumDurationSeconds + 60)
        XCTAssertEqual(AwakeResume.decide(recordData: data(endsAt: far), now: now, enabled: true), .skip)
    }

    func testStoredSessionRoundTripsAndStopRemovesTheRecord() {
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: AwakeResume.enabledKey)
        XCTAssertEqual(AwakeResume.decision(from: defaults, now: now), .skip)
        let session = AwakeSession(startedAt: now, endsAt: now.addingTimeInterval(300), keepDisplayAwake: true)
        AwakeResume.store(session, in: defaults)
        XCTAssertEqual(AwakeResume.decision(from: defaults, now: now), .resume(durationSeconds: 300, keepDisplayAwake: true))
        AwakeResume.store(nil, in: defaults)
        XCTAssertNil(defaults.data(forKey: AwakeResume.recordKey))
        XCTAssertEqual(AwakeResume.decision(from: defaults, now: now), .skip)
    }

    func testSettingIsOffByDefault() {
        XCTAssertFalse(AwakeResume.isEnabled(in: temporaryDefaults()))
    }
}
