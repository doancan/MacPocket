import Foundation
import Testing
@testable import MacPocketCore

@Suite struct SystemDataRemovalResultsTests {
    private final class Readings: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int64?]
        init(_ values: [Int64?]) { self.values = values }
        func next() -> Int64? { lock.withLock { values.isEmpty ? nil : values.removeFirst() } }
    }

    private func command(_ id: String = "tool.prune", safety: SystemDataSafety = .safe, size: Int64 = 5_000) -> SystemDataItem {
        SystemDataItem(id: id, group: .packages, title: id, detail: "", safety: safety, regeneration: .rebuildsLocally,
                       paths: [], sizeBytes: size, action: .run(SystemDataCommand("/usr/bin/true", ["prune"])))
    }

    private func remover(run: @escaping SystemDataRemover.CommandRunner = { _, _ in (0, "") },
                         free: [Int64?] = [nil, nil], measured: [Int64?] = [],
                         reprove: @escaping @Sendable (SystemDataItem) async -> Bool? = { _ in true }) -> SystemDataRemover {
        let readings = Readings(free)
        let sizes = Readings(measured)
        return SystemDataRemover(runCommand: run, bootedSimulatorCount: { 0 }, freeSpace: { readings.next() }, reprove: reprove,
                                 measurePaths: { _ in sizes.next() })
    }

    private func commandWithFolder(size: Int64 = 7_000) -> SystemDataItem {
        SystemDataItem(id: "xcode.previews", group: .xcode, title: "previews", detail: "", safety: .safe, regeneration: .rebuildsLocally,
                       paths: ["/tmp/devices"], sizeBytes: size, action: .run(SystemDataCommand("/usr/bin/true", ["delete", "all"])))
    }

    @Test func aCommandReportsWhatLeftItsFoldersWhenTheDiskReadingLags() async {
        // The free-space reading did not move (APFS settles late, or another writer used the space), but the
        // folders the row measured shrank from 7 000 to 1 000 bytes.
        let outcome = await remover(free: [4_000, 4_000], measured: [7_000, 1_000])
            .remove([commandWithFolder()], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.status == .removed && outcome?.sizeBytes == 6_000 && outcome?.freedNothing == false)
    }

    @Test func aCommandWhoseFoldersAndDiskBothStayTheSameFreedNothing() async {
        let outcome = await remover(free: [4_000, 4_000], measured: [7_000, 7_000])
            .remove([commandWithFolder()], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.status == .removed && outcome?.sizeBytes == 0 && outcome?.freedNothing == true)
    }

    @Test func whatLeftTheFoldersIsNotInflatedBySpaceFreedElsewhere() async {
        // Files removed just before, or another app, freed 8 000 bytes meanwhile; the row only held 6 000.
        let outcome = await remover(free: [1_000, 9_000], measured: [7_000, 1_000])
            .remove([commandWithFolder()], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.sizeBytes == 6_000)
    }

    @Test func theDiskReadingNeverCreditsARowWithMoreThanItHeld() async {
        // A 5 000-byte row while macOS purged 1 000 000 bytes elsewhere.
        let outcome = await remover(free: [1_000, 1_001_000]).remove([command()], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.sizeBytes == 5_500)
    }

    /// A row the scan measured at 0 bytes has no bound to apply: what the disk gained stands.
    @Test func aRowMeasuredAtZeroIsNotCappedAtZero() async {
        let outcome = await remover(free: [1_000, 9_000]).remove([command(size: 0)], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.sizeBytes == 8_000)
    }

    @Test func anUnreadableFolderLeavesTheDiskReadingToDecide() async {
        let outcome = await remover(free: [1_000, 3_000], measured: [nil, 1_000])
            .remove([commandWithFolder()], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.sizeBytes == 2_000 && outcome?.measured == true)
    }

    @Test func aCommandReportsWhatTheDiskGained() async {
        let outcome = await remover(free: [1_000, 4_000]).remove([command()], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.status == .removed && outcome?.sizeBytes == 3_000 && outcome?.freedNothing == false)
    }

    @Test func aCommandThatSucceedsButFreesNothingSaysSo() async {
        let outcome = await remover(free: [4_000, 3_000]).remove([command()], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.status == .removed && outcome?.sizeBytes == 0 && outcome?.freedNothing == true)
    }

    @Test func withoutAReadingTheScannedSizeStands() async {
        let outcome = await remover(free: [nil, 9_000]).remove([command()], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.status == .removed && outcome?.sizeBytes == 5_000 && outcome?.measured == false)
    }

    @Test func aRowOfUnknownSizeIsNeverSaidToFreeNothing() async {
        let snapshots = SystemDataItem(id: "snapshots", group: .snapshots, title: "s", detail: "", safety: .review, regeneration: .rebuildsLocally,
                                       paths: [], sizeBytes: 0, action: .run(SystemDataCommand("/usr/bin/tmutil", ["deletelocalsnapshots", "/"])),
                                       sizeKnown: false)
        let outcome = await remover(free: [4_000, 4_000]).remove([snapshots], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.status == .removed && outcome?.freedNothing == false, "APFS frees snapshot space after tmutil returns")
    }

    @Test(arguments: [(Int32(1), "permission denied"), (Int32(124), ""), (Int32(1), "timed out after 900 s")])
    func aCommandThatFailsIsReportedWithItsMessage(status: Int32, message: String) async {
        let outcome = await remover(run: { _, _ in (status, message) }).remove([command()], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.status == .failed && outcome?.sizeBytes == 0 && outcome?.succeeded == false)
        #expect(outcome?.error?.contains(message.isEmpty ? "exit \(status)" : message) == true)
    }

    @Test func aSafeRowWhoseRuleNoLongerHoldsIsSkippedWithoutRunning() async {
        let started = Locked(0)
        let changed = remover(run: { _, _ in started.mutate { $0 += 1 }; return (0, "") }, reprove: { _ in false })
        let outcome = await changed.remove([command()], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.status == .skipped && outcome?.error == SystemDataRemovalError.changedSinceScan.localizedDescription)
        let unknown = remover(run: { _, _ in started.mutate { $0 += 1 }; return (0, "") }, reprove: { _ in nil })
        #expect(await unknown.remove([command()], mode: .deletePermanently, administratorPrompt: nil).first?.error
                == SystemDataRemovalError.couldNotVerify.localizedDescription)
        #expect(started.value == 0)
    }

    @Test func onlySafeRowsAreProvedAgain() async {
        let asked = Locked(0)
        let checking = remover(reprove: { _ in asked.mutate { $0 += 1 }; return false })
        let outcome = await checking.remove([command(safety: .review)], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.status == .removed && asked.value == 0)
    }

    @Test func registeredChecksDecideOnlyTheirOwnSafeRows() async {
        let checks: [(prefix: String, check: SystemDataReproof.Check)] = [("tool.", { _, _ in false })]
        let env = SystemDataEnvironment(run: { _, _ in nil })
        #expect(await SystemDataReproof.decide(command(), env: env, checks: checks) == false)
        #expect(await SystemDataReproof.decide(command("other.prune"), env: env, checks: checks) == true)
        #expect(await SystemDataReproof.decide(command(safety: .review), env: env, checks: checks) == true)
    }

    @Test func aRowThatCannotBeRemovedIsSkipped() async {
        let manual = SystemDataItem(id: "m", group: .packages, title: "m", detail: "", safety: .manual, regeneration: .rebuildsLocally,
                                    paths: [], sizeBytes: 1, action: .manual(hint: "x"))
        let outcome = await remover().remove([manual], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.status == .skipped && outcome?.sizeBytes == 0)
    }

    @Test func historyKeepsEveryAttemptAndReadsOldRecordsAsRemovals() throws {
        let old = #"{"date":0,"itemID":"a","title":"A","bytes":7,"paths":["/x"]}"#
        let decoded = try JSONDecoder().decode(SystemDataDeletionRecord.self, from: Data(old.utf8))
        #expect(decoded.status == .removed && decoded.reason == nil && decoded.bytes == 7)
        let failed = SystemDataDeletionRecord(outcome: SystemDataRemovalOutcome(itemID: "a", title: "A", status: .failed, sizeBytes: 9, error: "boom"),
                                              item: command("a"), date: Date())
        let roundTrip = try JSONDecoder().decode(SystemDataDeletionRecord.self, from: JSONEncoder().encode(failed))
        #expect(roundTrip == failed && roundTrip.bytes == 0 && roundTrip.reason == "boom")
    }

    @Test func onlyRealRemovalsCountAsComingBack() {
        var history = SystemDataHistory()
        let date = Date(timeIntervalSince1970: 1_000)
        history.recordDeletion(SystemDataDeletionRecord(date: date, itemID: "a", title: "A", bytes: 0, paths: [], status: .failed, reason: "x"))
        history.recordDeletion(SystemDataDeletionRecord(date: date, itemID: "b", title: "B", bytes: 0, paths: []))
        history.recordDeletion(SystemDataDeletionRecord(date: date, itemID: "c", title: "C", bytes: 600_000_000, paths: []))
        let current = ["a", "b", "c"].map { command($0, size: 900_000_000) }
        #expect(history.returnedItems(current: current, now: date.addingTimeInterval(60)).map(\.itemID) == ["c"])
    }

    @Test func recordsOfOneRunHaveDistinctIdentities() throws {
        let date = Date(timeIntervalSince1970: 1_000)
        let run = ["a", "b"].map { SystemDataDeletionRecord(date: date, itemID: $0, title: $0, bytes: 1, paths: []) }
        let later = SystemDataDeletionRecord(date: date.addingTimeInterval(60), itemID: "a", title: "a", bytes: 1, paths: [])
        #expect(Set((run + [later]).map(\.id)).count == 3)
        // The identity is derived, so saved history keeps its format.
        let json = try #require(String(data: JSONEncoder().encode(later), encoding: .utf8))
        #expect(!json.contains("\"id\""))
    }

    /// The page and an automatic clean have removers of their own; the same row is never removed twice at once.
    @Test func aRowAnotherCleanIsRemovingIsSkippedNotRunTwice() async throws {
        // The first removal holds its command until the second has answered, so the overlap does not depend on
        // how fast a loaded machine schedules the two tasks.
        let runs = Locked(0)
        let release = Locked(false)
        let held: SystemDataRemover.CommandRunner = { _, _ in
            runs.mutate { $0 += 1 }
            while !release.value { try? await Task.sleep(for: .milliseconds(5)) }
            return (0, "")
        }
        let row = command()
        let gate = SystemDataRemovalGate()
        let first = SystemDataRemover(runCommand: held, bootedSimulatorCount: { 0 }, freeSpace: { nil }, reprove: { _ in true }, gate: gate)
        let second = SystemDataRemover(runCommand: held, bootedSimulatorCount: { 0 }, freeSpace: { nil }, reprove: { _ in true }, gate: gate)
        async let a = first.remove([row], mode: .deletePermanently, administratorPrompt: nil)
        let deadline = ContinuousClock.now + .seconds(30)
        while runs.value == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(runs.value == 1, "the first removal is running its command")
        let skipped = await second.remove([row], mode: .deletePermanently, administratorPrompt: nil).first?.status
        release.mutate { $0 = true }
        let removed = await a.first?.status
        #expect(runs.value == 1)
        #expect(removed == .removed)
        #expect(skipped == .skipped)
        // Once it is done the row can be removed again.
        #expect(await second.remove([row], mode: .deletePermanently, administratorPrompt: nil).first?.status == .removed)
    }
}
