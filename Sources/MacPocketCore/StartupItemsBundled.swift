import Foundation

/// Startup items that apps carry inside their bundle and register with `SMAppService`: login items
/// (`Contents/Library/LoginItems/*.app`) and launchd jobs (`Contents/Library/LaunchAgents|LaunchDaemons/*.plist`).
/// A bundled item only starts once the app registers it; launchd then lists it in its domain.
extension StartupItems {
    /// A bundled item found on disk, before launchd is asked whether it is registered.
    struct BundledCandidate: Sendable, Equatable {
        let label: String
        let plistURL: URL
        let scope: StartupScope
        let program: String?
        let owner: StartupOwner
        let runsAtLoad: Bool
        let keepsAlive: Bool
    }

    static let bundledFolders: [(String, StartupScope)] = [("Contents/Library/LoginItems", .appLoginItem),
                                                           ("Contents/Library/LaunchAgents", .appAgent),
                                                           ("Contents/Library/LaunchDaemons", .appDaemon)]
    /// Bounds the work for a bundle with an unusual number of helpers.
    static let bundledItemLimit = 32

    static func bundledCandidates(in applications: [InstalledApplication]) -> (candidates: [BundledCandidate], unreadable: [UnreadableStartupFile]) {
        var candidates: [BundledCandidate] = []
        var unreadable: [UnreadableStartupFile] = []
        for application in applications where !application.builtIn {
            let owner = StartupOwner(name: application.name, bundleURL: application.url)
            for (folder, scope) in bundledFolders {
                let directory = application.url.appendingPathComponent(folder, isDirectory: true)
                guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
                for name in names.sorted().prefix(bundledItemLimit) {
                    let url = directory.appendingPathComponent(name)
                    switch scope {
                    case .appLoginItem:
                        guard name.hasSuffix(".app"), let candidate = loginItem(at: url, owner: owner) else { continue }
                        candidates.append(candidate)
                    default:
                        guard name.hasSuffix(".plist") else { continue }
                        do throws(StartupFileProblem) {
                            candidates.append(try bundledJob(at: url, scope: scope, application: application.url, owner: owner))
                        } catch {
                            unreadable.append(UnreadableStartupFile(url: url, scope: scope, problem: error))
                        }
                    }
                }
            }
        }
        return (candidates, unreadable)
    }

    static func loginItem(at url: URL, owner: StartupOwner) -> BundledCandidate? {
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = info["CFBundleIdentifier"] as? String, !id.isEmpty else { return nil }
        let executable = (info["CFBundleExecutable"] as? String).map { url.appendingPathComponent("Contents/MacOS/\($0)").path }
        return BundledCandidate(label: id, plistURL: url, scope: .appLoginItem, program: executable ?? url.path, owner: owner,
                                runsAtLoad: true, keepsAlive: false)
    }

    static func bundledJob(at url: URL, scope: StartupScope, application: URL, owner: StartupOwner) throws(StartupFileProblem) -> BundledCandidate {
        guard let data = try? Data(contentsOf: url) else { throw .unreadable }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw .malformed
        }
        guard let label = plist["Label"] as? String, !label.isEmpty else { throw .missingLabel }
        // `BundleProgram` is relative to the app bundle; `Program`/`ProgramArguments` are absolute.
        let program = (plist["BundleProgram"] as? String).map { application.appendingPathComponent($0).path }
            ?? (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
        return BundledCandidate(label: label, plistURL: url, scope: scope, program: program, owner: owner,
                                runsAtLoad: plist["RunAtLoad"] as? Bool ?? false, keepsAlive: keepsAlive(plist["KeepAlive"]))
    }

    /// Whether launchd knows each bundled item (`launchctl print <domain>/<label>` succeeds once the app registered
    /// it), combined with the domain's overrides.
    /// Lookups that may run at once; each is a short `launchctl` process.
    static let lookupConcurrency = 6

    /// The items, and false when launchctl could not answer for one of them (a timeout, not a "no such service").
    static func registeredStates(_ candidates: [BundledCandidate], uid: uid_t, overrides: LaunchdOverrides, execute: @escaping Execute,
                                 context: Context) async -> (items: [StartupItem], answered: Bool) {
        let loaded = await withTaskGroup(of: (Int, Bool?).self) { group in
            var next = 0
            func enqueue() {
                guard next < candidates.count else { return }
                let index = next, candidate = candidates[index]
                next += 1
                let domain = candidate.scope.loadsIntoSystemDomain ? "system" : "gui/\(uid)"
                group.addTask {
                    do {
                        let result = try await execute(launchctl, ["print", "\(domain)/\(candidate.label)"], launchctlTimeout)
                        return (index, result.status == 0)
                    } catch {
                        return (index, nil)
                    }
                }
            }
            for _ in 0..<min(lookupConcurrency, candidates.count) { enqueue() }
            var loaded = [Bool?](repeating: nil, count: candidates.count)
            while let (index, isLoaded) = await group.next() {
                loaded[index] = isLoaded
                enqueue()
            }
            return loaded
        }
        let items = zip(candidates, loaded).map { candidate, isLoaded in
            let state: StartupState = if overrides.isDisabled(candidate.label, scope: candidate.scope) == true { .disabled }
                else if isLoaded == true { .enabled } else { .notLoaded }
            return StartupItem(label: candidate.label, plistURL: candidate.plistURL, scope: candidate.scope, kind: .appManaged,
                               program: candidate.program, script: nil, owner: candidate.owner, runsAtLoad: candidate.runsAtLoad,
                               keepsAlive: candidate.keepsAlive, state: state, isLeftover: isMissing(candidate.program, context: context))
        }
        return (items, !loaded.contains(nil))
    }
}
