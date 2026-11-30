import Foundation

/// What the strip under the Overview heading says about the readings as a whole.
enum OverviewBanner: Equatable {
    case none, paused, stale, error(String)

    /// An error wins over paused, and paused over stale. Readings that stopped arriving for longer than three
    /// refresh intervals (at least ten seconds) are stale: the page must not look alive when it is not.
    static func make(paused: Bool, error: String?, lastUpdate: Date?, refreshSeconds: Double, now: Date) -> OverviewBanner {
        if let error { return .error(error) }
        if paused { return .paused }
        if let lastUpdate, now.timeIntervalSince(lastUpdate) > max(10, refreshSeconds * 3) { return .stale }
        return .none
    }
}

/// The Applications tile's value and caption, so a failed inventory is not an endless "…".
struct ApplicationsTileText: Equatable {
    let value: String
    let caption: String
    /// True when something went wrong; the tile shows the caption as a problem.
    let isProblem: Bool

    static func make(loaded: Bool, failed: Bool, count: Int, updatesChecked: Bool, updateCount: Int) -> ApplicationsTileText {
        guard loaded else {
            return failed ? ApplicationsTileText(value: "—", caption: String(localized: "Uygulamalar okunamadı"), isProblem: true)
                          : ApplicationsTileText(value: "…", caption: String(localized: "Okunuyor…"), isProblem: false)
        }
        let caption = !updatesChecked ? String(localized: "Güncellemeler denetlenmedi")
            : updateCount == 0 ? String(localized: "Hepsi güncel")
            : String(localized: "\(updateCount) güncelleme hazır")
        return ApplicationsTileText(value: "\(count)", caption: failed ? String(localized: "Uygulamalar okunamadı") : caption, isProblem: failed)
    }
}
