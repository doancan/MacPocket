import MacPocketCore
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
        guard let worst = report.issues.first else {
            return OverviewVerdict(title: String(localized: "Mac’in iyi durumda"), symbol: "checkmark.seal.fill", tone: .success, details: [])
        }
        let others = report.issues.count - 1
        return OverviewVerdict(title: others > 0 ? "\(worst.title) +\(others)" : worst.title,
                               symbol: "exclamationmark.triangle.fill",
                               tone: worst.severity == .critical ? .critical : .warning,
                               details: report.issues.map(\.title))
    }
}

/// How much of a dashboard bar is filled. Its colour comes from the tile's `StatusScale` level, never from the fill.
enum OverviewBarGeometry {}
