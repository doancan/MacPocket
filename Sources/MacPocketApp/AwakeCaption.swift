import Foundation
import MacPocketCore

/// The Keep Awake tile's line when MacPocket's own session is off: what else is holding the Mac awake.
enum AwakeCaption {
    static func make(holders: [SleepHolder]) -> String {
        guard !holders.isEmpty else { return String(localized: "Otomatik uyku normal çalışıyor") }
        let shown = holders.prefix(2).map(\.name)
        let more = holders.count - shown.count
        let names = more > 0 ? shown.joined(separator: ", ") + " +\(more)" : ListFormatter.localizedString(byJoining: shown)
        return String(localized: "Uyanık tutan: \(names)")
    }
}
