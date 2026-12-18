import XCTest
import Darwin
import IOKit.pwr_mgt
@testable import MacPocketCore

final class SleepControllerTests: XCTestCase {
    func testIdleClaimNeverReplacesManualSessionAndOwnedStopRejectsStaleID() async throws {
        let controller = SleepController()
        let manual = try await controller.start(durationSeconds: nil, keepDisplayAwake: false)
        let claim = try await controller.startIfIdle(durationSeconds: 60, keepDisplayAwake: true)
        XCTAssertNil(claim)
        let replacement = try await controller.start(durationSeconds: nil, keepDisplayAwake: false)
        let staleStop = try await controller.stop(sessionID: manual.id)
        XCTAssertFalse(staleStop)
        let status = await controller.status()
        XCTAssertEqual(status?.id, replacement.id)
        let ownedStop = try await controller.stop(sessionID: replacement.id)
        XCTAssertTrue(ownedStop)
        let stopped = await controller.status()
        XCTAssertNil(stopped)
    }

    func testConcurrentIdleClaimsHaveOneOwner() async throws {
        let controller = SleepController()
        do {
            let owners = try await withThrowingTaskGroup(of: AwakeSession?.self) { group in
                for _ in 0..<16 { group.addTask { try await controller.startIfIdle(durationSeconds: 60, keepDisplayAwake: false) } }
                var owners: [AwakeSession] = []
                for try await session in group { if let session { owners.append(session) } }
                return owners
            }
            XCTAssertEqual(owners.count, 1)
            let status = await controller.status()
            XCTAssertEqual(status?.id, owners.first?.id)
        } catch { try? await controller.stop()
        throw error }
        try await controller.stop()
    }

    private func nativeAssertions(for session: AwakeSession) throws -> [[String: Any]] {
        var unmanaged: Unmanaged<CFDictionary>?
        let result = IOPMCopyAssertionsByProcess(&unmanaged)
        XCTAssertEqual(result, kIOReturnSuccess)
        let raw: CFDictionary = try XCTUnwrap(unmanaged?.takeRetainedValue())
        let dictionary = raw as NSDictionary
        let current = dictionary[NSNumber(value: getpid())] as? [[String: Any]] ?? []
        return current.filter { ($0[kIOPMAssertionNameKey as String] as? String)?.contains(session.id.uuidString) == true }
    }

    /// Extending keeps the same session and assertions (the Mac can't sleep in a gap) and moves only the end.
    func testExtendingKeepsTheSessionAndMovesItsEnd() async throws {
        let controller = SleepController()
        let session = try await controller.start(durationSeconds: 2, keepDisplayAwake: false)
        let assertionsBefore = try nativeAssertions(for: session).count
        let extended = try await controller.extend(by: 2)
        XCTAssertEqual(extended?.id, session.id)
        XCTAssertEqual(extended?.startedAt, session.startedAt)
        let end = try XCTUnwrap(session.endsAt)
        XCTAssertEqual(try XCTUnwrap(extended?.endsAt).timeIntervalSince(end), 2, accuracy: 0.001)
        XCTAssertEqual(try nativeAssertions(for: session).count, assertionsBefore, "the same assertions, none released or added")
        try await Task.sleep(for: .milliseconds(2_500))
        let stillRunning = await controller.status()
        XCTAssertEqual(stillRunning?.id, session.id, "the first end has passed; the session runs to the new one")
        try await Task.sleep(for: .milliseconds(2_000))
        let afterNewEnd = await controller.status()
        XCTAssertNil(afterNewEnd)
        XCTAssertTrue(try nativeAssertions(for: session).isEmpty)
    }

    func testOnlyATimedSessionCanBeExtended() async throws {
        let controller = SleepController()
        let idle = try await controller.extend(by: 60)
        XCTAssertNil(idle)
        _ = try await controller.start(durationSeconds: nil, keepDisplayAwake: false)
        let untimed = try await controller.extend(by: 60)
        XCTAssertNil(untimed, "until stopped has no end to move")
        do { _ = try await controller.extend(by: -1); XCTFail("a negative extension is refused") } catch {}
        try await controller.stop()
    }

    func testAnExtensionIsCappedAtTheLongestSession() async throws {
        let controller = SleepController()
        _ = try await controller.start(durationSeconds: SleepController.maximumDurationSeconds - 60, keepDisplayAwake: false)
        let extended = try await controller.extend(by: 3_600)
        let end = try XCTUnwrap(extended?.endsAt)
        XCTAssertLessThanOrEqual(end.timeIntervalSinceNow, SleepController.maximumDurationSeconds + 1)
        try await controller.stop()
    }

    func testDisplayChoiceAppliesToTheRunningSessionWithoutRestartingIt() async throws {
        let controller = SleepController()
        let session = try await controller.start(durationSeconds: 600, keepDisplayAwake: false)
        do {
            let types = { try Set(self.nativeAssertions(for: session).compactMap { $0[kIOPMAssertionTypeKey as String] as? String }) }
            XCTAssertEqual(try types(), [kIOPMAssertionTypePreventUserIdleSystemSleep as String])

            let withDisplay = try await controller.setKeepDisplayAwake(true)
            XCTAssertEqual(withDisplay?.id, session.id)
            XCTAssertEqual(withDisplay?.endsAt, session.endsAt)
            XCTAssertEqual(withDisplay?.keepDisplayAwake, true)
            XCTAssertEqual(try types(), [kIOPMAssertionTypePreventUserIdleSystemSleep as String,
                                         kIOPMAssertionTypePreventUserIdleDisplaySleep as String])
            let again = try await controller.setKeepDisplayAwake(true)
            XCTAssertEqual(try self.nativeAssertions(for: session).count, 2, "turning it on twice must not stack assertions")
            XCTAssertEqual(again?.keepDisplayAwake, true)

            let systemOnly = try await controller.setKeepDisplayAwake(false)
            XCTAssertEqual(systemOnly?.id, session.id)
            XCTAssertEqual(systemOnly?.keepDisplayAwake, false)
            XCTAssertEqual(try types(), [kIOPMAssertionTypePreventUserIdleSystemSleep as String])
            let status = await controller.status()
            XCTAssertEqual(status, systemOnly)
        } catch { try? await controller.stop(); throw error }
        try await controller.stop()
        XCTAssertTrue(try nativeAssertions(for: session).isEmpty)
    }

    func testDisplayChoiceWithoutASessionStartsNothing() async throws {
        let controller = SleepController()
        let result = try await controller.setKeepDisplayAwake(true)
        XCTAssertNil(result)
        let status = await controller.status()
        XCTAssertNil(status)
    }

    func testNativeSystemAndDisplayAssertionsAreCreatedAndReleased() async throws {
        let controller = SleepController()
        let session = try await controller.start(durationSeconds: nil, keepDisplayAwake: true)
        do {
            XCTAssertTrue(session.active)
            XCTAssertTrue(session.keepDisplayAwake)
            XCTAssertNil(session.endsAt)
            let native = try nativeAssertions(for: session)
            let types = Set(native.compactMap { $0[kIOPMAssertionTypeKey as String] as? String })
            XCTAssertEqual(native.count, 2)
            XCTAssertTrue(native.allSatisfy {
                ($0[kIOPMAssertionLevelKey as String] as? NSNumber)?.intValue == Int(kIOPMAssertionLevelOn)
            })
            XCTAssertTrue(types.contains(kIOPMAssertionTypePreventUserIdleSystemSleep as String))
            XCTAssertTrue(types.contains(kIOPMAssertionTypePreventUserIdleDisplaySleep as String))
        } catch {
            try? await controller.stop()
            throw error
        }
        try await controller.stop()
        let status = await controller.status()
        XCTAssertNil(status)
        XCTAssertTrue(try nativeAssertions(for: session).isEmpty)
        try await controller.stop()
    }

    func testSystemOnlySessionDoesNotCreateDisplayAssertion() async throws {
        let controller = SleepController()
        let session = try await controller.start(durationSeconds: nil, keepDisplayAwake: false)
        do {
            let native = try nativeAssertions(for: session)
            XCTAssertEqual(native.count, 1)
            XCTAssertEqual(native.first?[kIOPMAssertionTypeKey as String] as? String,
                           kIOPMAssertionTypePreventUserIdleSystemSleep as String)
        } catch {
            try? await controller.stop()
            throw error
        }
        try await controller.stop()
    }

    func testFiniteSessionAutomaticallyReleasesNativeAssertion() async throws {
        let controller = SleepController()
        let session = try await controller.start(durationSeconds: 0.15, keepDisplayAwake: false)
        do {
            XCTAssertNotNil(session.endsAt)
            XCTAssertEqual(try nativeAssertions(for: session).count, 1)
            try await Task.sleep(for: .milliseconds(250))
            let status = await controller.status()
            XCTAssertNil(status)
            XCTAssertTrue(try nativeAssertions(for: session).isEmpty)
        } catch {
            try? await controller.stop()
            throw error
        }
        try await controller.stop()
    }

    func testInvalidDurationLeavesExistingSessionIntact() async throws {
        let controller = SleepController()
        let original = try await controller.start(durationSeconds: nil, keepDisplayAwake: false)
        do {
            for duration in [0, -1, Double.nan, Double.infinity, -Double.infinity,
                             SleepController.maximumDurationSeconds + 1] {
                do {
                    _ = try await controller.start(durationSeconds: duration, keepDisplayAwake: true)
                    XCTFail("Expected invalid duration")
                } catch SleepControllerError.invalidDuration { }
                let status = await controller.status()
                XCTAssertEqual(status?.id, original.id)
            }
            XCTAssertEqual(try nativeAssertions(for: original).count, 1)
        } catch {
            try? await controller.stop()
            throw error
        }
        try await controller.stop()
    }

    func testMaximumFiniteDurationIsAcceptedAndManuallyStoppable() async throws {
        let controller = SleepController()
        let session = try await controller.start(durationSeconds: SleepController.maximumDurationSeconds,
                                                 keepDisplayAwake: false)
        do {
            let endsAt = try XCTUnwrap(session.endsAt)
            XCTAssertEqual(endsAt.timeIntervalSince(session.startedAt), 604_800, accuracy: 0.001)
        } catch {
            try? await controller.stop()
            throw error
        }
        try await controller.stop()
        XCTAssertTrue(try nativeAssertions(for: session).isEmpty)
    }

    func testReplacingSessionCancelsOldTimerWithoutLeakingAssertions() async throws {
        let controller = SleepController()
        let original = try await controller.start(durationSeconds: 0.15, keepDisplayAwake: true)
        let replacement: AwakeSession
        do {
            replacement = try await controller.start(durationSeconds: nil, keepDisplayAwake: false)
            XCTAssertNotEqual(original.id, replacement.id)
            XCTAssertTrue(try nativeAssertions(for: original).isEmpty)
            try await Task.sleep(for: .milliseconds(250))
            let status = await controller.status()
            XCTAssertEqual(status?.id, replacement.id)
            XCTAssertEqual(try nativeAssertions(for: replacement).count, 1)
        } catch {
            try? await controller.stop()
            throw error
        }
        try await controller.stop()
        XCTAssertTrue(try nativeAssertions(for: replacement).isEmpty)
    }

    func testControllerDeinitializationReleasesItsAssertions() async throws {
        var controller: SleepController? = SleepController()
        let session = try await controller!.start(durationSeconds: nil, keepDisplayAwake: true)
        XCTAssertEqual(try nativeAssertions(for: session).count, 2)
        controller = nil
        XCTAssertTrue(try nativeAssertions(for: session).isEmpty)
    }
}
