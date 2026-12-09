import AppKit
import Foundation

/// Decides a Safe row again right before it is removed. A saved report can be days old, and a rule's evidence
/// (a tool's own "unused" answer, a project left alone, a device no longer attached) can change in that time.
/// Each rule whose verdict rests on more than the row's own files registers a check here by id prefix; the
/// check only asks again; it never measures folders, though the per-app cache check looks through one for a
/// browser profile.
public enum SystemDataReproof {
    /// True when the rule still holds for the row, false when it does not, nil when that cannot be told.
    public typealias Check = @Sendable (SystemDataItem, SystemDataEnvironment) async -> Bool?

    /// Rules with a check, by the id prefix of the rows they make Safe.
    static let checks: [(prefix: String, check: Check)] = [
        (SystemDataXcodeRules.runtimePrefix, SystemDataXcodeRules.reproveRuntime),
        ("xcode.deviceSupport.stale", SystemDataXcodeRules.reproveDeviceSupport),
        ("xcode.compilationCache", SystemDataXcodeRules.reproveCompilationCache),
        ("docker.", SystemDataDockerRules.reprove),
        // A per-app cache row is Safe only while no browser profile has appeared in it.
        ("appCache.", SystemDataBrowserProfiles.reprove),
    ] + SystemDataToolchainRules.reprovedPrefixes.map { ($0, SystemDataToolchainRules.reproveNow) } + [
        // After the toolchain prefixes: the idle Next.js cache row (`project.nextCache.`) keeps its own check.
        ("project.", { item, env in await SystemDataQuietProjects.stillQuiet(item, env: env) }),
    ]

    /// The verdict for `item`: rows that are not Safe, or whose rule has no check, keep the scan's verdict.
    public static func decide(_ item: SystemDataItem, env: SystemDataEnvironment) async -> Bool? {
        await decide(item, env: env, checks: checks)
    }

    static func decide(_ item: SystemDataItem, env: SystemDataEnvironment, checks: [(prefix: String, check: Check)]) async -> Bool? {
        guard item.safety == .safe, let entry = checks.first(where: { item.id.hasPrefix($0.prefix) }) else { return true }
        return await entry.check(item, env)
    }

    /// The check the remover uses, against the Mac as it is now, with the apps running at this moment.
    public static let live: @Sendable (SystemDataItem) async -> Bool? = { item in
        let running = await MainActor.run {
            NSWorkspace.shared.runningApplications.map { RunningApplicationInfo(bundleID: $0.bundleIdentifier, name: $0.localizedName) }
        }
        return await decide(item, env: SystemDataEnvironment(runningApplications: { running }))
    }
}
