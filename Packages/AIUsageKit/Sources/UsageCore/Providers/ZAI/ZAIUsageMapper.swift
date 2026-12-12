import Foundation

enum ZAIUsageMapper {
    static let hourUnit = 3
    static let monthUnit = 5
    static let weekUnit = 6

    /// Only entries whose kind and window are known become limits; an entry without a percentage is left out rather
    /// than shown as 0%.
    static func map(_ entries: [ZAIQuotaResponse.Entry], warning: Double, critical: Double) -> [UsageLimit] {
        var seen = Set<String>()
        return entries.compactMap { entry -> UsageLimit? in
            guard let percent = entry.percentage, percent.isFinite, let (id, label) = kind(of: entry),
                  seen.insert(id).inserted else { return nil }
            let clamped = min(100, max(0, percent))
            let reset = entry.nextResetTime.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
            return UsageLimit(id: id, label: label, percentUsed: clamped, resetsAt: reset,
                              severity: Severity.from(percent: clamped, warning: warning, critical: critical))
        }
    }

    private static func kind(of entry: ZAIQuotaResponse.Entry) -> (id: String, label: String)? {
        switch (entry.type, entry.unit, entry.number) {
        case ("TOKENS_LIMIT", hourUnit, 5): return ("session", "Session (5h)")
        case ("TOKENS_LIMIT", weekUnit, 1): return ("weekly_all", "Weekly")
        case ("TIME_LIMIT", monthUnit, 1): return ("tools_monthly", "Monthly tool calls")
        case ("CREDIT_LIMIT", _, _): return ("credits", "Credits")
        default: return nil
        }
    }
}
