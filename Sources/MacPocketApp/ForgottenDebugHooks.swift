#if DEBUG
import Foundation
import MacPocketCore

/// Launch arguments for live checks of the guard in development builds, so it can be tested without waiting half an
/// hour or clicking:
/// - `--forgotten-interval <s>`: sample every s seconds instead of 60.
/// - `--forgotten-window <s>`: work counts as forgotten after s seconds instead of the setting.
/// - `--forgotten-act <stop|snooze|exempt|pause> <pid> <start>`: once a finding rooted at that PID with that start
///   time (seconds since 1970, `ps -o lstart=` converted) appears, run the action on it, as its button would.
/// - `--forgotten-report <file>`: after every pass, write the findings, history and cost there as JSON.
struct ForgottenDebugHooks {
    enum Action: String { case stop, snooze, exempt, pause }

    var interval: TimeInterval?
    var window: TimeInterval?
    var action: (action: Action, pid: Int32, startSeconds: UInt64)?
    var report: URL?

    static func fromArguments(_ arguments: [String]) -> ForgottenDebugHooks {
        func value(after flag: String, offset: Int = 1) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + offset) else { return nil }
            return arguments[index + offset]
        }
        var hooks = ForgottenDebugHooks()
        hooks.interval = value(after: "--forgotten-interval").flatMap(TimeInterval.init).flatMap { $0 >= 1 ? $0 : nil }
        hooks.window = value(after: "--forgotten-window").flatMap(TimeInterval.init).flatMap { $0 >= 1 ? $0 : nil }
        if let name = value(after: "--forgotten-act"), let action = Action(rawValue: name),
           let pid = value(after: "--forgotten-act", offset: 2).flatMap(Int32.init),
           let start = value(after: "--forgotten-act", offset: 3).flatMap(UInt64.init) {
            hooks.action = (action, pid, start)
        }
        hooks.report = value(after: "--forgotten-report").map { URL(fileURLWithPath: $0) }
        return hooks
    }
}

extension ForgottenGuardService {
    /// Runs the requested action once its finding shows up, then writes the report.
    func runDebugHooks() async {
        if let request = debugHooks.action,
           let finding = findings.first(where: { $0.key.root.pid == request.pid && $0.key.root.startSeconds == request.startSeconds }) {
            debugHooks.action = nil
            switch request.action {
            case .stop: await perform(finding.stopAction ?? .stop, on: finding)
            case .snooze: await perform(.snooze, on: finding)
            case .exempt: await perform(.exempt, on: finding)
            case .pause: pause(.oneHour)
            }
        }
        guard let destination = debugHooks.report else { return }
        let report: [String: Any] = [
            "findings": findings.map { finding in
                ["title": finding.title, "category": finding.category.rawValue, "pid": finding.key.root.pid,
                 "start": finding.key.root.startSeconds, "members": finding.memberCount, "cpu": finding.cpuPercent,
                 "supervisor": finding.supervisor ?? "", "orphan": finding.isOrphan, "restartsItself": finding.restartsItself,
                 "autoStop": finding.allowsAutomaticStop(under: settings),
                 "graceDeadline": graceDeadlines[finding.key]?.timeIntervalSince1970 ?? 0] as [String: Any]
            },
            "history": history.map { ["title": $0.title, "kind": $0.kind.rawValue, "outcome": $0.outcome.rawValue,
                                      "date": $0.date.timeIntervalSince1970] as [String: Any] },
            "costPercentOfCore": lastCostPercent ?? -1,
            "notice": notice ?? "",
            "paused": settings.pausedUntil?.timeIntervalSince1970 ?? 0,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: destination, options: .atomic)
        }
    }
}
#endif
