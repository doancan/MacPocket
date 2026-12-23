import Foundation
import Testing
@testable import MacPocketCore

@Suite struct SystemDataAutoCleanMessageTests {
    private let size: SystemDataAutoCleanMessage.SizeText = { "\($0) B" }

    private func item(_ id: String, group: SystemDataGroup = .packages, action: SystemDataAction = .removeContents) -> SystemDataItem {
        SystemDataItem(id: id, group: group, title: id, detail: "", safety: .safe, regeneration: .downloadsAgain,
                       paths: ["/x/\(id)"], sizeBytes: 100, action: action)
    }

    private func outcome(_ id: String, bytes: Int64 = 100) -> SystemDataRemovalOutcome {
        SystemDataRemovalOutcome(itemID: id, title: id, status: .removed, sizeBytes: bytes, error: nil)
    }

    private func tally(mode: RemovalMode) -> SystemDataAutoCleanTally {
        let items = [item("a"), item("b", action: .run(SystemDataCommand("/usr/bin/true")))]
        return SystemDataAutoCleanTally(removed: [outcome("a"), outcome("b", bytes: 50)],
                                        items: Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) }), mode: mode)
    }

    @Test func permanentDeletionCountsEverythingAsFreed() {
        let result = tally(mode: .deletePermanently)
        #expect(result == SystemDataAutoCleanTally(deletedCount: 2, freedBytes: 150))
        #expect(SystemDataAutoCleanMessage.weekly(result, size: size) == "2 güvenli öğe kaldırıldı; 150 B boşaldı.")
    }

    @Test func trashModeNeverReportsFreedSpaceForMovedRows() {
        let result = tally(mode: .moveToTrash)
        // The file row goes to the Trash; the command row is deleted for good whatever the mode is.
        #expect(result == SystemDataAutoCleanTally(deletedCount: 1, freedBytes: 50, trashedCount: 1, trashedBytes: 100))
        let message = SystemDataAutoCleanMessage.weekly(result, size: size) ?? ""
        #expect(message.contains("100 B Çöp Sepeti’ne taşındı; Çöp Sepeti boşaltılınca yer açılır."))
        #expect(message.contains("50 B boşaldı"))
    }

    @Test func onlyTrashedRowsFreeNothing() {
        let result = SystemDataAutoCleanTally(trashedCount: 3, trashedBytes: 900)
        #expect(SystemDataAutoCleanMessage.weekly(result, size: size) == "900 B Çöp Sepeti’ne taşındı; Çöp Sepeti boşaltılınca yer açılır.")
        let low = SystemDataAutoCleanMessage.lowSpace(result, freeBytes: 7, anyNotRemoved: false, size: size)
        #expect(low == "Boş alan 7 B kalmıştı; 900 B Çöp Sepeti’ne taşındı ama henüz yer açılmadı. Çöp Sepeti boşaltılınca yer açılır.")
        #expect(!low.contains("boşaldı"))
    }

    @Test func nothingRemovedSaysNothing() {
        let empty = SystemDataAutoCleanTally()
        #expect(SystemDataAutoCleanMessage.weekly(empty, size: size) == nil)
        #expect(SystemDataAutoCleanMessage.lowSpace(empty, freeBytes: 7, anyNotRemoved: true, size: size) == "Boş alan 7 B kaldı; hiçbir güvenli öğe kaldırılmadı.")
        #expect(SystemDataAutoCleanMessage.lowSpace(empty, freeBytes: 7, anyNotRemoved: false, size: size) == "Boş alan 7 B kaldı; kendiliğinden kaldırılacak güvenli öğe yok.")
    }

    @Test func historyRecordsTheTrashAndOlderRecordsDecodeAsDeleted() throws {
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        let moved = SystemDataDeletionRecord(outcome: outcome("a"), item: item("a"), date: when, mode: .moveToTrash)
        #expect(moved.movedToTrash)
        #expect(!SystemDataDeletionRecord(outcome: outcome("a"), item: item("a"), date: when, mode: .deletePermanently).movedToTrash)
        let legacy = #"{"date":0,"itemID":"a","title":"a","bytes":5,"paths":[]}"#.data(using: .utf8)!
        #expect(try JSONDecoder().decode(SystemDataDeletionRecord.self, from: legacy).movedToTrash == false)
    }
}
