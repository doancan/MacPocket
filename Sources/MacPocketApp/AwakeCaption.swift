import Foundation
import MacPocketCore

/// The Keep Awake tile's line when MacPocket's own session is off: what else is holding the Mac awake.
enum AwakeCaption {
    /// - Parameter error: set when starting or stopping MacPocket's own session failed.
    static func make(holders: [SleepHolder], error: String? = nil, locale: Locale = pocketLocale) -> String {
        if error != nil { return String(localized: "Uyanık tutulamadı") }
        guard !holders.isEmpty else { return String(localized: "Otomatik uyku normal çalışıyor") }
        // One name once: two `caffeinate` runs are "caffeinate", not "caffeinate, caffeinate".
        var seen = Set<String>()
        let unique = holders.map(\.name).filter { seen.insert($0).inserted }
        let shown = Array(unique.prefix(2))
        let more = unique.count - shown.count
        // The app's own language, not the system's: "caffeinate ve Claude" in a Turkish interface.
        let formatter = ListFormatter()
        formatter.locale = locale
        let names = more > 0 ? shown.joined(separator: ", ") + " +\(more)" : formatter.string(from: shown) ?? shown.joined(separator: ", ")
        return String(localized: "Uyanık tutan: \(names)")
    }
}
