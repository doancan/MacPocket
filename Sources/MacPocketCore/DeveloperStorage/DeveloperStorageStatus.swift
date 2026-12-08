import Foundation

/// The one-line answer to "where do my builds go now?", for the menu bar and Overview.
public enum DeveloperStorageStatus: Equatable, Sendable {
    /// Nothing was moved.
    case notInUse
    /// The volume is mounted and the moved tools use it.
    case connected(volumeName: String, pending: Int)
    /// The volume is away; the moved tools use the internal disk until it is back.
    case away(volumeName: String, pending: Int)

    public init(record: DeveloperStorageRecord?, mountedUUIDs: Set<String>, waiting: Int) {
        guard let record, record.entries.contains(where: { $0.phase != .changedElsewhere }) else {
            self = .notInUse
            return
        }
        self = mountedUUIDs.contains(record.volumeUUID)
            ? .connected(volumeName: record.volumeName, pending: waiting)
            : .away(volumeName: record.volumeName, pending: waiting)
    }

    public var isInUse: Bool { self != .notInUse }

    public var line: String? {
        switch self {
        case .notInUse: nil
        case .connected(_, let pending) where pending > 0:
            String(localized: "Geliştirici diski: bağlı · bazı ayarlar araç kapanınca güncellenecek")
        case .connected: String(localized: "Geliştirici diski: bağlı")
        case .away(_, let pending) where pending > 0:
            String(localized: "Geliştirici diski takılı değil · bazı ayarlar araç kapanınca dahili diske dönecek")
        case .away: String(localized: "Geliştirici diski takılı değil — build'ler dahili diske gidiyor")
        }
    }
}
