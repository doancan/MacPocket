import MacPocketCore
import MacPocketUI
import SwiftUI

/// The verdict in the Overview header, derived from the same `HealthReport` as the menu bar's Health item so
/// the two can never disagree (they once ran separate checks: memory used above 90 %, one CPU tick above 85 %).
struct OverviewVerdict: Equatable {
    let title: String
    let symbol: String
    let tone: PocketTone
    /// Every issue, most serious first, for the badge's help text.
    let details: [String]

    /// - Parameter report: nil until the first reading arrives; that is "being examined", not good health.
    static func make(report: HealthReport?) -> OverviewVerdict {
        guard let report else {
            return OverviewVerdict(title: String(localized: "İnceleniyor"), symbol: "hourglass", tone: .neutral, details: [])
        }
        let shown = badgeIssues(report.issues)
        guard let worst = shown.first else {
            return OverviewVerdict(title: String(localized: "Her şey yolunda"), symbol: "checkmark.seal.fill", tone: .success, details: [])
        }
        let others = shown.count - 1
        return OverviewVerdict(title: others > 0 ? "\(worst.title) +\(others)" : worst.title,
                               symbol: "exclamationmark.triangle.fill",
                               tone: worst.severity == .critical ? .critical : .warning,
                               details: shown.map(\.title))
    }

    /// Which of the report's issues (already sorted most serious first) earn a place in the header badge.
    /// The badge is the first thing on the page: it should speak only when something needs the user now,
    /// and otherwise say all is well. The menu bar's Health item still lists every issue.
    static func badgeIssues(_ issues: [HealthIssue]) -> [HealthIssue] {
        // The fill forecast is a trend line through hours of free-space readings: a big build or download that is
        // deleted again bends it sharply. It stays in the menu bar's Health item; a disk that really is nearly
        // full shows here as `.diskLow`.
        issues.filter { $0.severity == .critical && $0.kind != .diskFillingSoon }
    }
}

/// How much of a dashboard bar is filled. Its colour comes from the tile's `StatusScale` level, never from the fill.
enum OverviewBarGeometry {}
