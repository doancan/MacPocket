import CoreGraphics
import MacPocketCore
import Foundation

/// Wording and small rules of the Overview tiles that are worth testing apart from the views.
enum OverviewText {
    static func cpuCaption(user: Double?, system: Double?, coreCount: Int?, locale: Locale = pocketLocale) -> String {
        if let user, let system {
            return String(localized: "Kullanıcı \(percent(user, locale)) · Sistem \(percent(system, locale))")
        }
        // Before the first reading there are no cores to count: "0 çekirdek" would be a false statement.
        if let coreCount { return String(localized: "\(coreCount) çekirdek") }
        return String(localized: "Ölçülüyor…")
    }

    private static func percent(_ value: Double, _ locale: Locale) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    /// One dash when nothing was measured, not an arrow pointing at a dash.
    static func speedValue(downloadBitsPerSecond: Double?) -> String {
        guard let downloadBitsPerSecond else { return "—" }
        return "↓ " + SpeedFormatter.bitRate(downloadBitsPerSecond)
    }

    /// "7 kalem şimdi temizlenebilir", with how old the scan is once it is more than a minute.
    static func cleanupCaption(cleanableCount: Int, scannedAt: Date, now: Date = Date(), locale: Locale = pocketLocale) -> String {
        let base = String(localized: "\(cleanableCount) kalem şimdi temizlenebilir")
        guard now.timeIntervalSince(scannedAt) >= 60 else { return base }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.locale = locale
        return base + " · " + formatter.localizedString(for: scannedAt, relativeTo: now)
    }

    static var unscannedCleanupCaption: String { String(localized: "Henüz taranmadı") }

    /// "30 dakika", "1 saat", "Süresiz": what VoiceOver says for the Keep Awake buttons ("30 dk", "∞").
    static func spokenDuration(seconds: Double?, locale: Locale = pocketLocale) -> String {
        guard let seconds else { return String(localized: "Süresiz") }
        var calendar = Calendar.current
        calendar.locale = locale
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.unitsStyle = .full
        formatter.allowedUnits = seconds >= 3_600 ? [.hour] : [.minute]
        return formatter.string(from: seconds) ?? ""
    }

    static func spokenNetwork(down: String, up: String) -> String {
        String(localized: "İndirme \(down), yükleme \(up)")
    }
}

extension OverviewBarGeometry {
    /// The filled part of a bar. Nothing measured (or 0 %) is empty; a real but tiny reading keeps a visible sliver.
    static func fillWidth(fraction: Double, total: CGFloat) -> CGFloat {
        guard fraction > 0 else { return 0 }
        return max(8, total * CGFloat(min(1, fraction)))
    }
}
