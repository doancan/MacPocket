import Foundation

/// The one-line answer to "where do my builds go now?", for the menu bar and Overview.
public enum DeveloperStorageStatus: Equatable, Sendable {
    /// Nothing was moved.
    case notInUse
    /// The volume is mounted and the moved tools use it.
    case connected(volumeName: String, pending: Int)
    /// The volume is away; the moved tools use the internal disk until it is back.
    case away(volumeName: String, pending: Int)
    /// The record of what was moved cannot be read: the tools may still point at the drive, but MacPocket does not
    /// follow it until the record is readable again.
    case recordUnreadable

    public init(record: DeveloperStorageRecord?, mountedUUIDs: Set<String>, waiting: Int, recordUnreadable: Bool = false) {
        guard !recordUnreadable else {
            self = .recordUnreadable
            return
        }
        guard let record, record.entries.contains(where: { $0.phase != .changedElsewhere }) else {
            self = .notInUse
            return
        }
        self = mountedUUIDs.contains(record.volumeUUID)
            ? .connected(volumeName: record.volumeName, pending: waiting)
            : .away(volumeName: record.volumeName, pending: waiting)
    }

    public var isInUse: Bool { self != .notInUse }

    /// The drive is away or the record unreadable: the menu bar and the Overview point at the page.
    public var needsAttention: Bool {
        switch self {
        case .away, .recordUnreadable: true
        case .notInUse, .connected: false
        }
    }

    public var line: String? {
        switch self {
        case .notInUse: nil
        case .connected(_, let pending) where pending > 0:
            String(localized: "Geliştirici diski: bağlı · bazı ayarlar araç kapanınca güncellenecek")
        case .connected: String(localized: "Geliştirici diski: bağlı")
        case .away(_, let pending) where pending > 0:
            String(localized: "Geliştirici diski takılı değil · bazı ayarlar araç kapanınca dahili diske dönecek")
        case .away: String(localized: "Geliştirici diski takılı değil — build'ler dahili diske gidiyor")
        case .recordUnreadable: String(localized: "Geliştirici diski: taşıma kaydı okunamadı; araçların ayarları diske göre değiştirilmiyor")
        }
    }
}
