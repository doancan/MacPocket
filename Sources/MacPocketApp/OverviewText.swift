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

    static func spokenDisk(read: String, write: String) -> String {
        String(localized: "Okuma \(read), yazma \(write)")
    }

    /// "16 çekirdek, en yoğunu %45", what VoiceOver says for the per-core strip. With the core kinds (indexed like the
    /// readings) it speaks each kind on its own: "12 performans çekirdeği, en yoğunu %45; 4 verimlilik çekirdeği, …".
    static func spokenCores(_ percents: [Double], kinds: [CPUTopology.CoreKind]? = nil, locale: Locale = pocketLocale) -> String {
        guard let busiest = percents.max() else { return String(localized: "Ölçülüyor…") }
        guard let kinds, kinds.contains(.efficiency) else {
            return String(localized: "\(percents.count) çekirdek, en yoğunu \(percent(busiest, locale))")
        }
        let topology = CPUTopology(kinds: kinds)
        func group(_ kind: CPUTopology.CoreKind) -> [Double] { percents.indices.filter { topology.kind(at: $0) == kind }.map { percents[$0] } }
        let performance = group(.performance), efficiency = group(.efficiency)
        var parts: [String] = []
        if let top = performance.max() {
            parts.append(String(localized: "\(performance.count) performans çekirdeği, en yoğunu \(percent(top, locale))"))
        }
        if let top = efficiency.max() {
            parts.append(String(localized: "\(efficiency.count) verimlilik çekirdeği, en yoğunu \(percent(top, locale))"))
        }
        return parts.joined(separator: "; ")
    }

    /// "Baskı Normal · Takas 1,2 GB": the pressure level in words, so a colour is never the only signal.
    static func memoryDetail(pressureLevel: Int?, swapUsedBytes: UInt64?, bytes: (UInt64) -> String) -> String {
        var parts: [String] = []
        if StatusScale.memoryPressure(pressureLevel) != nil {
            parts.append(String(localized: "Baskı \(StatusScale.memoryPressureTitle(pressureLevel))"))
        }
        if let swapUsedBytes {
            parts.append(swapUsedBytes == 0 ? String(localized: "Takas kullanılmıyor") : String(localized: "Takas \(bytes(swapUsedBytes))"))
        }
        return parts.joined(separator: " · ")
    }

    /// The 1, 5 and 15 minute load averages as "1,23 · 1,10 · 0,98"; one dash before the first reading.
    static func loadAverages(_ values: [Double]?, locale: Locale = pocketLocale) -> String {
        guard let values, !values.isEmpty else { return "—" }
        return values.prefix(3).map { $0.formatted(.number.precision(.fractionLength(2)).locale(locale)) }
            .joined(separator: " · ")
    }

    /// How full the Wi-Fi bar is: the −90…−30 dBm range the menu bar's signal graph uses.
    static func wifiFraction(rssi: Int) -> Double {
        min(1, max(0, (Double(rssi) + 90) / 60))
    }

    /// The Connection tile's value: the link, "Bağlantı yok" when the internet is unreachable, and one dash before the
    /// first path update rather than a "Yok" that reads as a verdict.
    static func connectionValue(_ connectivity: ConnectivitySnapshot?) -> String {
        guard let connectivity else { return "—" }
        if connectivity.online == false { return String(localized: "Bağlantı yok") }
        if connectivity.link == .none { return "—" }
        return pocketLinkTitle(connectivity.link)
    }

    /// The Connection tile's caption: whether the internet is reachable, and a VPN when one carries traffic.
    static func connectionCaption(online: Bool?, vpnActive: Bool) -> String {
        let reach = switch online {
        case true?: String(localized: "İnternete bağlı")
        case false?: String(localized: "İnternet erişimi yok")
        case nil: String(localized: "Denetleniyor…")
        }
        return vpnActive ? reach + " · " + String(localized: "VPN açık") : reach
    }
}

extension OverviewBarGeometry {
    /// The filled part of a bar. Nothing measured (or 0 %) is empty; a real but tiny reading keeps a visible sliver.
    static func fillWidth(fraction: Double, total: CGFloat) -> CGFloat {
        guard fraction > 0 else { return 0 }
        return max(8, total * CGFloat(min(1, fraction)))
    }
}
