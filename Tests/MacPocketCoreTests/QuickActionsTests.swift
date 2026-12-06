import XCTest
@testable import MacPocketCore

final class QuickActionsTests: XCTestCase {
    private func volume(_ path: String, ejectable: Bool = false, removable: Bool = false, inside: Bool = true,
                        root: Bool = false) -> MountedVolume {
        MountedVolume(url: URL(fileURLWithPath: path), identity: "id:\(path)", name: (path as NSString).lastPathComponent, isEjectable: ejectable,
                      isRemovable: removable, isInternal: inside, isRoot: root)
    }

    func testStartupAndSystemVolumesAreNeverEjected() {
        XCTAssertFalse(volume("/", inside: true, root: true).canEject)
        XCTAssertFalse(volume("/System/Volumes/Data", ejectable: true).canEject)
        XCTAssertFalse(volume("/Volumes/Recovery").canEject, "internal, fixed partition")
    }

    func testExternalDisksCardsAndImagesAreEjectable() {
        XCTAssertTrue(volume("/Volumes/USB", ejectable: true, removable: true, inside: false).canEject)
        XCTAssertTrue(volume("/Volumes/SD", removable: true).canEject, "built-in card reader media")
        XCTAssertTrue(volume("/Volumes/Docker", ejectable: true).canEject, "mounted disk image")
        XCTAssertTrue(volume("/Volumes/Thunderbolt SSD", inside: false).canEject)
    }

    func testOnlyDisruptiveActionsAskFirst() {
        XCTAssertEqual(QuickAction.allCases.filter(\.needsConfirmation), [.sleepMac, .ejectDisks, .emptyTrash])
    }

    // MARK: - Ejecting

    private struct Busy: LocalizedError {
        var errorDescription: String? { "in use" }
    }

    /// The fake disks: ejecting one removes it, and optionally the siblings listed for it; busy ones refuse.
    private final class FakeDisks: @unchecked Sendable {
        // Guarded by `lock`; the ejector and the mount check run on any thread.
        private let lock = NSLock()
        private var mounted: Set<String>
        private let busy: Set<String>
        private let siblings: [String: [String]]
        private var calls: [String] = []

        init(_ mounted: [String], busy: Set<String> = [], siblings: [String: [String]] = [:]) {
            self.mounted = Set(mounted)
            self.busy = busy
            self.siblings = siblings
        }

        var ejectCalls: [String] { lock.withLock { calls } }
        func isMounted(_ url: URL) -> Bool { lock.withLock { mounted.contains(url.path) } }

        func eject(_ url: URL) throws {
            try lock.withLock {
                calls.append(url.path)
                guard !busy.contains(url.path) else { throw Busy() }
                mounted.remove(url.path)
                for sibling in siblings[url.path] ?? [] { mounted.remove(sibling) }
            }
        }
    }

    private func report(_ disks: FakeDisks, _ paths: [String]) async -> VolumeEjectionReport {
        await VolumeEjection.eject(paths.map { volume($0, ejectable: true) },
                                   eject: { try disks.eject($0) }, isMounted: { disks.isMounted($0) })
    }

    func testEjectsEveryDiskInOrder() async {
        let disks = FakeDisks(["/Volumes/USB", "/Volumes/SD"])
        let result = await report(disks, ["/Volumes/USB", "/Volumes/SD"])
        XCTAssertEqual(result, VolumeEjectionReport(ejected: ["USB", "SD"], failures: []))
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(disks.ejectCalls, ["/Volumes/USB", "/Volumes/SD"])
    }

    func testABusyDiskIsReportedByNameWithTheReasonAndTheRestStillEject() async {
        let disks = FakeDisks(["/Volumes/USB", "/Volumes/Backup", "/Volumes/SD"], busy: ["/Volumes/Backup"])
        let result = await report(disks, ["/Volumes/USB", "/Volumes/Backup", "/Volumes/SD"])
        XCTAssertEqual(result.ejected, ["USB", "SD"])
        XCTAssertEqual(result.failures, [.init(name: "Backup", reason: "in use")])
        XCTAssertFalse(result.succeeded)
        XCTAssertTrue(result.summary.contains("Backup (in use)"), result.summary)
    }

    func testASiblingEjectedWithAnEarlierDiskCountsAsEjected() async {
        let disks = FakeDisks(["/Volumes/Data", "/Volumes/Photos"], siblings: ["/Volumes/Data": ["/Volumes/Photos"]])
        let result = await report(disks, ["/Volumes/Data", "/Volumes/Photos"])
        XCTAssertEqual(result, VolumeEjectionReport(ejected: ["Data", "Photos"], failures: []))
        XCTAssertEqual(disks.ejectCalls, ["/Volumes/Data"], "a volume that is already gone is not ejected again")
    }

    func testADiskThatFailedButIsGoneCountsAsEjected() async {
        let url = URL(fileURLWithPath: "/Volumes/Image")
        let flaky = FakeDisks([url.path])
        let late = await VolumeEjection.eject([volume(url.path, ejectable: true)],
                                              eject: { try flaky.eject($0); throw Busy() }, isMounted: { flaky.isMounted($0) })
        XCTAssertEqual(late, VolumeEjectionReport(ejected: ["Image"], failures: []))
    }

    func testSummaryNamesWhatHappened() {
        XCTAssertEqual(VolumeEjectionReport(ejected: [], failures: []).summary, "Çıkarılacak disk yok.")
        XCTAssertEqual(VolumeEjectionReport(ejected: ["USB"], failures: [.init(name: "SD", reason: "in use")]).summary,
                       "1 disk çıkarıldı. Çıkarılamayan: SD (in use).")
        XCTAssertEqual(VolumeEjectionReport(ejected: [], failures: [.init(name: "SD", reason: "in use")]).summary,
                       "Çıkarılamayan: SD (in use).")
    }

    // MARK: - Same disk, hung disk

    private func disk(_ path: String, identity: String) -> MountedVolume {
        MountedVolume(url: URL(fileURLWithPath: path), identity: identity, name: (path as NSString).lastPathComponent,
                      isEjectable: true, isRemovable: true, isInternal: false, isRoot: false)
    }

    func testOnlyTheSameDisksAreKeptAndTheOthersAreReported() {
        let asked = [disk("/Volumes/USB", identity: "uuid:A"), disk("/Volumes/NO NAME", identity: "uuid:B"),
                     disk("/Volumes/SD", identity: "uuid:C")]
        let current = [disk("/Volumes/USB", identity: "uuid:A"), disk("/Volumes/NO NAME", identity: "uuid:OTHER")]
        let result = VolumeEjection.stillAttached(asked, current: current)
        XCTAssertEqual(result.volumes.map(\.identity), ["uuid:A"])
        XCTAssertEqual(result.skipped.map(\.name), ["NO NAME", "SD"])
        XCTAssertEqual(result.skipped[0].reason, "yerine başka bir disk takıldı")
        XCTAssertEqual(result.skipped[1].reason, "zaten çıkarılmıştı")
    }

    func testTheSameDiskMountedElsewhereIsEjectedWhereItIsNow() {
        let asked = [disk("/Volumes/USB", identity: "uuid:A")]
        let result = VolumeEjection.stillAttached(asked, current: [disk("/Volumes/USB 1", identity: "uuid:A")])
        XCTAssertEqual(result.volumes.map(\.url.path), ["/Volumes/USB 1"])
        XCTAssertTrue(result.skipped.isEmpty)
    }

    func testADiskThatNeverAnswersIsReportedAndTheNextOneStillEjects() async {
        let disks = FakeDisks(["/Volumes/Hung", "/Volumes/SD"])
        let result = await VolumeEjection.eject(["/Volumes/Hung", "/Volumes/SD"].map { volume($0, ejectable: true) },
                                                timeout: .milliseconds(50),
                                                eject: { url in
                                                    if url.path == "/Volumes/Hung" { try await Task.sleep(for: .seconds(60)) }
                                                    try disks.eject(url)
                                                },
                                                isMounted: { disks.isMounted($0) })
        XCTAssertEqual(result.ejected, ["SD"])
        XCTAssertEqual(result.failures, [.init(name: "Hung", reason: "yanıt vermedi")])
    }

    func testAHungCallThatIgnoresCancellationDoesNotBlockTheCaller() async {
        let started = Date()
        do {
            try await VolumeEjection.withTimeLimit(.milliseconds(50)) {
                // Stands in for a system call that cannot be cancelled.
                usleep(1_000_000)
            }
            XCTFail("the limit should have been reached")
        } catch {
            XCTAssertTrue(error is VolumeEjection.TimedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.9)
    }

    func testADiskWithoutAnIdentityIsNeverTreatedAsTheSameDisk() {
        let unknown = MountedVolume(url: URL(fileURLWithPath: "/Volumes/NO NAME"), identity: nil, name: "NO NAME",
                                    isEjectable: true, isRemovable: true, isInternal: false, isRoot: false)
        let result = VolumeEjection.stillAttached([unknown], current: [unknown])
        XCTAssertTrue(result.volumes.isEmpty)
        XCTAssertEqual(result.skipped, [.init(name: "NO NAME", reason: "aynı disk olduğu doğrulanamadı")])
    }

    func testACancelledRunStopsInsteadOfReportingTheRestAsFailed() async {
        let disks = FakeDisks(["/Volumes/A", "/Volumes/B", "/Volumes/C"])
        let queue = ["/Volumes/A", "/Volumes/B", "/Volumes/C"].map { volume($0, ejectable: true) }
        let task = Task {
            await VolumeEjection.eject(queue,
                                       eject: { url in
                                           if url.path == "/Volumes/A" { try await Task.sleep(for: .seconds(60)) }
                                           try disks.eject(url)
                                       },
                                       isMounted: { disks.isMounted($0) })
        }
        try? await Task.sleep(for: .milliseconds(50))
        task.cancel()
        let result = await task.value
        XCTAssertTrue(disks.ejectCalls.isEmpty, "no disk is started after the cancellation")
        XCTAssertEqual(result, VolumeEjectionReport(ejected: [], failures: []))
    }
}
