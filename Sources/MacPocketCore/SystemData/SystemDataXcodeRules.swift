import Foundation

/// The rules that decide which Xcode and simulator leftovers are Safe. Each rule keeps what something still
/// uses (the selected Xcode's SDKs, a paired device, the newest build of an app version) and fails closed: when
/// a tool's answer is missing or unreadable, nothing becomes Safe.
enum SystemDataXcodeRules {
    // MARK: Simulator runtimes

    static let runtimeUnusedDays = 30

    /// The runtime identifiers a `simctl runtime delete … --dry-run` run lists. Nil output (the tool failed, or
    /// found nothing and exited non-zero) lists nothing.
    static func listedRuntimeIdentifiers(dryRunOutput: String?, among runtimes: [SystemDataParsers.SimulatorRuntime]) -> Set<String>? {
        guard let dryRunOutput else { return nil }
        let mentioned = Set(dryRunOutput.matches(of: #/[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}/#).map { $0.output.uppercased() })
        return Set(runtimes.map(\.identifier).filter { mentioned.contains($0.uppercased()) })
    }

    /// Runtimes that can go without asking: a newer one of the same kind exists and simctl itself lists the
    /// runtime as both outdated and unused for 30 days, no SDK of the selected Xcode is matched to its build, it
    /// was last used over 30 days ago (never-used runtimes stay, since that date is unknown), and no simulator on
    /// it is booted or was booted within those days.
    static func safeRuntimeIdentifiers(runtimes: [SystemDataParsers.SimulatorRuntime], devices: [SystemDataParsers.SimulatorDevice],
                                       matchedBuilds: Set<String>?, outdated: Set<String>?, unused: Set<String>?, now: Date) -> Set<String> {
        guard let matchedBuilds, let outdated, let unused else { return [] }
        let cutoff = now.addingTimeInterval(-Double(runtimeUnusedDays) * 86_400)
        return Set(runtimes.filter { runtime in
            guard runtime.deletable, !runtime.build.isEmpty, !matchedBuilds.contains(runtime.build),
                  outdated.contains(runtime.identifier), unused.contains(runtime.identifier),
                  let lastUsed = runtime.lastUsed, lastUsed < cutoff else { return false }
            let users = devices.filter { $0.runtimeIdentifier == runtime.runtimeIdentifier }
            return !users.contains { $0.isBooted || ($0.lastBooted.map { $0 >= cutoff } ?? false) }
        }.map(\.identifier))
    }

}
