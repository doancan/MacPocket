import Foundation

/// Parses the `/usage` `resets_at` ISO8601 strings (which carry fractional
/// seconds) to `Date`. `JSONDecoder.iso8601` cannot handle fractional seconds,
/// so we parse in the mapper with a fractional-then-plain fallback.
enum ClaudeDate {
    private static let withFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ s: String?) -> Date? {
        guard let s = s, !s.isEmpty else { return nil }
        return withFractional.date(from: s) ?? plain.date(from: s)
    }
}

enum ClaudeUsageMapper {
    static func map(_ entries: [ClaudeUsageResponse.Entry],
                    warning: Double, critical: Double) -> [UsageLimit] {
        var used: [String: Int] = [:]
        return entries.map { entry in
            var label: String
            var id: String
            switch entry.kind {
            case "session":
                label = "Session (5h)"
                id = "session"
            case "weekly_all":
                label = "Weekly"
                id = "weekly_all"
            case "weekly_scoped":
                if let name = entry.scope?.model?.displayName {
                    label = "Weekly (\(name))"
                    id = "weekly_scoped#\(name)"
                } else {
                    label = "Weekly (scoped)"
                    id = "weekly_scoped"
                }
            default:
                label = entry.kind.replacingOccurrences(of: "_", with: " ").capitalized
                id = entry.kind
            }

            // Limits are told apart by their id (lists, alerts, placements), so a repeated one gets a number.
            used[id, default: 0] += 1
            if let count = used[id], count > 1 {
                id += " (\(count))"
                label += " (\(count))"
            }

            let resets = ClaudeDate.parse(entry.resetsAt)
            let severity = Severity.from(percent: entry.percent,
                                         warning: warning, critical: critical)
            return UsageLimit(id: id, label: label, percentUsed: entry.percent,
                              resetsAt: resets, severity: severity)
        }
    }
}
