import Foundation

/// What an unattended clean did, split by whether the disk got the space back: rows deleted for good free it at
/// once, rows moved to the Trash only when the Trash is emptied.
public struct SystemDataAutoCleanTally: Equatable, Sendable {
    public var deletedCount = 0
    public var freedBytes: Int64 = 0
    public var trashedCount = 0
    public var trashedBytes: Int64 = 0

    public init(deletedCount: Int = 0, freedBytes: Int64 = 0, trashedCount: Int = 0, trashedBytes: Int64 = 0) {
        self.deletedCount = deletedCount
        self.freedBytes = freedBytes
        self.trashedCount = trashedCount
        self.trashedBytes = trashedBytes
    }

    public init(removed outcomes: [SystemDataRemovalOutcome], items: [String: SystemDataItem], mode: RemovalMode) {
        for outcome in outcomes where outcome.succeeded {
            if let item = items[outcome.itemID], SystemDataRemover.movesToTrash(item, chosen: mode) {
                trashedCount += 1
                trashedBytes += outcome.sizeBytes
            } else {
                deletedCount += 1
                freedBytes += outcome.sizeBytes
            }
        }
    }

    public var isEmpty: Bool { deletedCount == 0 && trashedCount == 0 }
}

/// The words of the weekly and low-space clean notifications. Moving to the Trash never reads as freed space.
public enum SystemDataAutoCleanMessage {
    public typealias SizeText = (Int64) -> String

    /// The weekly clean; nil when nothing was removed.
    public static func weekly(_ tally: SystemDataAutoCleanTally, size: SizeText) -> String? {
        let parts = [deletedSentence(tally, size: size), trashedSentence(tally, size: size)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// The low-space clean. `anyNotRemoved` is true when a Safe row was skipped or failed.
    public static func lowSpace(_ tally: SystemDataAutoCleanTally, freeBytes: Int64, anyNotRemoved: Bool, size: SizeText) -> String {
        let free = size(freeBytes)
        if tally.deletedCount > 0 {
            let freed = String(localized: "Boş alan \(free) kalmıştı; \(tally.deletedCount) güvenli öğe kaldırıldı ve \(size(tally.freedBytes)) boşaldı.")
            return [freed, trashedSentence(tally, size: size)].compactMap { $0 }.joined(separator: " ")
        }
        if tally.trashedCount > 0 {
            return String(localized: "Boş alan \(free) kalmıştı; \(size(tally.trashedBytes)) Çöp Sepeti’ne taşındı ama henüz yer açılmadı. Çöp Sepeti boşaltılınca yer açılır.")
        }
        return anyNotRemoved
            ? String(localized: "Boş alan \(free) kaldı; hiçbir güvenli öğe kaldırılmadı.")
            : String(localized: "Boş alan \(free) kaldı; kendiliğinden kaldırılacak güvenli öğe yok.")
    }

    private static func deletedSentence(_ tally: SystemDataAutoCleanTally, size: SizeText) -> String? {
        tally.deletedCount > 0 ? String(localized: "\(tally.deletedCount) güvenli öğe kaldırıldı; \(size(tally.freedBytes)) boşaldı.") : nil
    }

    private static func trashedSentence(_ tally: SystemDataAutoCleanTally, size: SizeText) -> String? {
        tally.trashedCount > 0 ? String(localized: "\(size(tally.trashedBytes)) Çöp Sepeti’ne taşındı; Çöp Sepeti boşaltılınca yer açılır.") : nil
    }
}
