import Foundation

/// Finds the accounts the provider CLIs on this Mac are already signed in to, so they can be tracked without
/// any setup. A folder counts only with proof of a sign-in (its Keychain entry or credential file); a folder that
/// merely looks like a profile is never added, nor is one whose settings send Claude Code to Z.ai. Reads names,
/// attributes and that one setting only, never a credential.
public enum AIUsageDiscovery {
    public static func signedInAccounts(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                        environment: [String: String] = ProcessInfo.processInfo.environment,
                                        claudeEntries: [ClaudeKeychainEntry],
                                        antigravitySignedIn: Bool = false,
                                        username: String = NSUserName()) -> [AIUsageAccount] {
        claudeAccounts(home: home, environment: environment, entries: claudeEntries, username: username)
            + codexAccounts(home: home, environment: environment)
            + (antigravitySignedIn ? [AIUsageAccount(name: "Antigravity", source: .antigravityKeychain)] : [])
    }

    /// The real lookup; the audit build with fixtures never looks at this Mac's sign-ins.
    public static let signedInAccountsOnThisMac: @Sendable () -> [AIUsageAccount] = {
        #if DEBUG
        if AIUsageFixtures.requested { return [] }
        #endif
        return signedInAccounts(claudeEntries: AIUsageCredentials.claudeEntries(),
                                antigravitySignedIn: AntigravityKeychainReader.isSignedIn())
    }

    static func claudeAccounts(home: URL, environment: [String: String], entries: [ClaudeKeychainEntry],
                               username: String) -> [AIUsageAccount] {
        ClaudeProfileDiscovery.find(home: home, environment: environment).folders.compactMap { folder in
            guard !ClaudeProfileRouting.routesToOtherProvider(folder.directory) else { return nil }
            let source = ClaudeProfileDiscovery.source(for: folder.directory, home: home, entries: entries, username: username)
            guard isSignedIn(source, entries: entries) else { return nil }
            let name = folder.isDefault ? "Claude" : label("Claude", folder: folder.directory, prefix: ".claude")
            return AIUsageAccount(name: name, source: source)
        }
    }

    static func codexAccounts(home: URL, environment: [String: String]) -> [AIUsageAccount] {
        let fm = FileManager.default
        let defaultFolder = home.appending(path: ".codex")
        var folders = [defaultFolder]
        if let custom = environment["CODEX_HOME"], custom.hasPrefix("/") { folders.append(URL(fileURLWithPath: custom)) }
        let children = (try? fm.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)) ?? []
        folders += children.filter { $0.lastPathComponent.lowercased().hasPrefix(".codex") }.sorted { $0.path < $1.path }
        var seen = Set<String>()
        return folders.compactMap { folder in
            let file = folder.appending(path: "auth.json")
            let isFile = (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            guard isFile, seen.insert(file.resolvingSymlinksInPath().path).inserted else { return nil }
            let isDefault = folder.standardizedFileURL.path == defaultFolder.standardizedFileURL.path
            let name = isDefault ? "Codex" : label("Codex", folder: folder, prefix: ".codex")
            return AIUsageAccount(name: name, source: .codexFile(path: file.standardizedFileURL.path))
        }
    }

    /// A Keychain-backed source counts only when its entry exists; a folder source only with its credential file.
    static func isSignedIn(_ source: AIUsageSource, entries: [ClaudeKeychainEntry]) -> Bool {
        switch source {
        case .claudeKeychain(let service, let account):
            return entries.contains { $0.service == service && $0.account == account }
        case .claudeProfile(let directory, let service):
            if let service { return entries.contains { $0.service == service } }
            return FileManager.default.fileExists(atPath: URL(fileURLWithPath: directory).appending(path: ".credentials.json").path)
        case .codexFile, .grokFile, .antigravityKeychain, .zaiKey:
            return true
        }
    }

    /// "Claude (t1)" for ~/.claude-t1, "Codex (work)" for ~/.codex_work, "Claude (agency)" for any other folder.
    static func label(_ product: String, folder: URL, prefix: String) -> String {
        var suffix = folder.lastPathComponent
        if suffix.lowercased().hasPrefix(prefix) { suffix = String(suffix.dropFirst(prefix.count)) }
        suffix = suffix.trimmingCharacters(in: CharacterSet(charactersIn: "-_. "))
        return suffix.isEmpty ? product : "\(product) (\(suffix))"
    }
}
