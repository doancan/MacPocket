import MacPocketCore
import MacPocketTestSupport
import XCTest
@testable import MacPocketApp
import MacPocketUI

/// Which Quick Actions ask before they run. The page, Overview and the Command Bar all go through
/// `QuickActionService.request`, which asks this. Each test has its own preferences store (see
/// `PocketConfirmationTests`).
@MainActor
final class QuickActionConfirmationTests: XCTestCase {
    private let disk = MountedVolume(url: URL(fileURLWithPath: "/Volumes/USB"), identity: "uuid:USB", name: "USB", isEjectable: true,
                                     isRemovable: true, isInternal: false, isRoot: false)

    func testEjectingAndSleepAskUntilTheUserTurnsTheQuestionOff() {
        let defaults = temporaryDefaults()
        XCTAssertTrue(QuickActionService.asksFirst(.ejectDisks, volumes: [disk], defaults: defaults))
        XCTAssertTrue(QuickActionService.asksFirst(.sleepMac, volumes: [], defaults: defaults))
        PocketConfirmation.ejectDisks.skip(in: defaults)
        XCTAssertFalse(QuickActionService.asksFirst(.ejectDisks, volumes: [disk], defaults: defaults), "“Don't ask again” is honoured")
        XCTAssertTrue(QuickActionService.asksFirst(.sleepMac, volumes: [], defaults: defaults), "each action has its own setting")
        PocketConfirmation.sleepMac.skip(in: defaults)
        XCTAssertFalse(QuickActionService.asksFirst(.sleepMac, volumes: [], defaults: defaults))
    }

    func testEmptyingTheTrashAlwaysAsksAndCannotBeTurnedOff() {
        let defaults = temporaryDefaults()
        for confirmation in PocketConfirmation.allCases { confirmation.skip(in: defaults) }
        XCTAssertNil(QuickActionService.confirmation(for: .emptyTrash))
        XCTAssertTrue(QuickActionService.asksFirst(.emptyTrash, volumes: [], defaults: defaults))
    }

    func testNothingToAskWithoutADiskOrForHarmlessActions() {
        let defaults = temporaryDefaults()
        XCTAssertFalse(QuickActionService.asksFirst(.ejectDisks, volumes: [], defaults: defaults))
        for action in [QuickAction.lockScreen, .sleepDisplay, .toggleDarkMode, .toggleDesktopIcons] {
            XCTAssertFalse(QuickActionService.asksFirst(action, volumes: [disk], defaults: defaults), action.id)
        }
    }

    /// Menus show "…" only when a question follows.
    func testMenusPromiseAQuestionOnlyWhileOneIsAsked() {
        let defaults = temporaryDefaults()
        XCTAssertTrue(QuickActionService.asksFirst(.ejectDisks, defaults: defaults))
        XCTAssertFalse(QuickActionService.asksFirst(.lockScreen, defaults: defaults))
        PocketConfirmation.ejectDisks.skip(in: defaults)
        XCTAssertFalse(QuickActionService.asksFirst(.ejectDisks, defaults: defaults))
        XCTAssertTrue(QuickActionService.asksFirst(.emptyTrash, defaults: defaults))
    }

    /// A refused unmount names the process that holds the disk instead of macOS's generic "could not be ejected".
    func testARefusedEjectNamesWhoHoldsTheDisk() {
        func refusal(pid: Int32?) -> NSError {
            var info: [String: Any] = [NSLocalizedDescriptionKey: "The disk “USB” could not be ejected."]
            if let pid { info[NSFileManagerUnmountDissentingProcessIdentifierErrorKey] = NSNumber(value: pid) }
            return NSError(domain: NSCocoaErrorDomain, code: 769, userInfo: info)
        }
        XCTAssertEqual(QuickActionService.ejectRefusal(refusal(pid: 42)) { $0 == 42 ? "Preview" : nil }.errorDescription,
                       "Preview kullanıyor")
        XCTAssertEqual(QuickActionService.ejectRefusal(refusal(pid: 75)) { _ in nil }.errorDescription,
                       "kullanımda, PID 75", "a background process without an app name")
        XCTAssertEqual(QuickActionService.ejectRefusal(refusal(pid: nil)) { _ in "Preview" }.errorDescription,
                       "The disk “USB” could not be ejected.", "no dissenter: macOS's own message")
    }

    func testConfirmFirstActionsHaveTheirOwnSetting() {
        XCTAssertEqual(QuickActionService.confirmation(for: .ejectDisks), .ejectDisks)
        XCTAssertEqual(QuickActionService.confirmation(for: .sleepMac), .sleepMac)
    }

    func testAProcessWithoutAnAppIsNamedByTheKernel() throws {
        XCTAssertFalse(try XCTUnwrap(QuickActionService.processName(getpid())).isEmpty)
        XCTAssertNil(QuickActionService.processName(Int32.max))
    }

    // MARK: - request and confirm

    /// A volume source the test can change, and an ejector that records what it was asked to eject.
    private final class FakeSystem: @unchecked Sendable {
        // The ejector runs off the main actor.
        private let lock = NSLock()
        private var attached: [MountedVolume]
        private var ejectedNames: [String] = []

        init(_ attached: [MountedVolume]) { self.attached = attached }

        var ejected: [String] { lock.withLock { ejectedNames } }
        var current: [MountedVolume] {
            get { lock.withLock { attached } }
            set { lock.withLock { attached = newValue } }
        }

        func eject(_ volumes: [MountedVolume]) -> VolumeEjectionReport {
            lock.withLock { ejectedNames += volumes.map(\.name) }
            return VolumeEjectionReport(ejected: volumes.map(\.name), failures: [])
        }
    }

    private func service(_ system: FakeSystem, defaults: UserDefaults) -> QuickActionService {
        QuickActionService(defaults: defaults, listVolumes: { system.current }, ejectVolumes: { system.eject($0) })
    }

    private func finished(_ start: (@escaping @MainActor (QuickActionService.Outcome?) -> Void) -> Void) async -> QuickActionService.Outcome? {
        await withCheckedContinuation { continuation in start { continuation.resume(returning: $0) } }
    }

    func testConfirmingEjectsExactlyTheDisksTheQuestionListed() async throws {
        let system = FakeSystem([disk("USB", identity: "uuid:A"), disk("SD", identity: "uuid:B")])
        let service = service(system, defaults: temporaryDefaults())
        XCTAssertTrue(service.request(.ejectDisks), "the question comes first")
        XCTAssertTrue(system.ejected.isEmpty, "nothing is ejected before the answer")
        // A disk plugged in after the question was shown is not part of it.
        system.current.append(disk("Camera", identity: "uuid:C"))
        let pending = try XCTUnwrap(service.pending)
        XCTAssertEqual(pending.volumes.map(\.name), ["USB", "SD"])
        let outcome = await finished { done in service.confirm(pending, completion: done) }
        XCTAssertEqual(system.ejected, ["USB", "SD"])
        XCTAssertEqual(outcome?.tone, .success)
        XCTAssertNil(service.pending)
        XCTAssertNil(service.running)
    }

    func testADiskReplacedAtTheSamePathIsSkippedAndReported() async throws {
        let system = FakeSystem([disk("NO NAME", identity: "uuid:OLD"), disk("USB", identity: "uuid:A")])
        let service = service(system, defaults: temporaryDefaults())
        XCTAssertTrue(service.request(.ejectDisks))
        let pending = try XCTUnwrap(service.pending)
        system.current = [disk("NO NAME", identity: "uuid:NEW"), disk("USB", identity: "uuid:A")]
        let outcome = await finished { done in service.confirm(pending, completion: done) }
        XCTAssertEqual(system.ejected, ["USB"], "the other disk with the same name stays")
        XCTAssertEqual(outcome?.tone, .warning)
        XCTAssertTrue(outcome?.text.contains("NO NAME (yerine başka bir disk takıldı)") == true, outcome?.text ?? "")
        XCTAssertTrue(outcome?.text.contains("1 disk çıkarıldı") == true, outcome?.text ?? "")
    }

    func testADiskThatLeftBeforeTheAnswerIsReportedNotCountedAsEjected() async throws {
        let system = FakeSystem([disk("USB", identity: "uuid:A")])
        let service = service(system, defaults: temporaryDefaults())
        XCTAssertTrue(service.request(.ejectDisks))
        let pending = try XCTUnwrap(service.pending)
        system.current = []
        let outcome = await finished { done in service.confirm(pending, completion: done) }
        XCTAssertTrue(system.ejected.isEmpty)
        XCTAssertEqual(outcome?.text, "Çıkarılamayan: USB (zaten çıkarılmıştı).")
    }

    func testEveryEntryPointAsksBeforeEjectingOrEmptyingTheTrash() {
        let system = FakeSystem([disk("USB", identity: "uuid:A")])
        let service = service(system, defaults: temporaryDefaults())
        XCTAssertTrue(service.request(.ejectDisks))
        XCTAssertEqual(service.pending?.action, .ejectDisks)
        service.cancelConfirmation()
        XCTAssertTrue(service.request(.emptyTrash))
        XCTAssertEqual(service.pending?.action, .emptyTrash)
        service.cancelConfirmation()
        XCTAssertNil(service.pending, "cancelling drops the question for good")
        XCTAssertTrue(system.ejected.isEmpty)
    }

    func testEjectingAsksNothingWithoutADiskAndRunsAtOnceAfterDontAskAgain() async {
        let defaults = temporaryDefaults()
        let system = FakeSystem([])
        let service = service(system, defaults: defaults)
        let none = await finished { done in XCTAssertFalse(service.request(.ejectDisks, completion: done)) }
        XCTAssertEqual(none?.text, "Çıkarılacak disk yok.")
        PocketConfirmation.ejectDisks.skip(in: defaults)
        system.current = [disk("USB", identity: "uuid:A")]
        _ = await finished { done in XCTAssertFalse(service.request(.ejectDisks, completion: done)) }
        XCTAssertEqual(system.ejected, ["USB"])
    }

    private func disk(_ name: String, identity: String) -> MountedVolume {
        MountedVolume(url: URL(fileURLWithPath: "/Volumes/\(name)"), identity: identity, name: name, isEjectable: true,
                      isRemovable: true, isInternal: false, isRoot: false)
    }
}

@MainActor
final class QuickActionOutcomeTests: XCTestCase {
    func testATimedOutTrashSaysFinderIsStillEmptyingIt() {
        let outcome = QuickActionService.failure(BoundedProcess.Failure.timedOut, stillRunning: "Finder Çöp Sepeti’ni boşaltmaya devam ediyor.")
        XCTAssertEqual(outcome.text, "Finder Çöp Sepeti’ni boşaltmaya devam ediyor.")
        XCTAssertEqual(outcome.tone, .neutral)
    }

    func testOtherFailuresAndOtherActionsStayWarnings() {
        let other = QuickActionService.failure(BoundedProcess.Failure.timedOut, stillRunning: nil)
        XCTAssertEqual(other.tone, .warning)
        XCTAssertEqual(other.text, BoundedProcess.Failure.timedOut.localizedDescription)
        let refused = QuickActionService.failure(CocoaError(.fileNoSuchFile), stillRunning: "x")
        XCTAssertEqual(refused.tone, .warning)
    }
}
