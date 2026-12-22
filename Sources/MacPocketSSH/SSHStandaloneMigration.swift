import Foundation

/// Copies standalone preferences and backups once. The original app and all SSH files remain intact.
enum SSHStandaloneMigration {
    static let completedKey = "standaloneImportCompleted"
    static func run(defaults: UserDefaults, legacy: [String: Any], oldBackups: URL, newBackups: URL,
                    fileManager: FileManager = .default, shortcutDefaults: UserDefaults? = nil) throws {
        if let shortcutDefaults, !defaults.bool(forKey: "standaloneShortcutImported") {
            let targetKey = "KeyboardShortcuts_MacPocket.SSH.quickConnect"
            if shortcutDefaults.object(forKey: targetKey) == nil, let shortcut = legacy["KeyboardShortcuts_quickConnect"] {
                shortcutDefaults.set(shortcut, forKey: targetKey)
            }
            defaults.set(true, forKey: "standaloneShortcutImported")
        }
        guard !defaults.bool(forKey: completedKey) else { return }
        for (key, value) in legacy where ["configPath", "knownHostsPath", "backupCount", "terminal"].contains(key)
            || key.hasPrefix("hostMemory.") {
            if defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
        }
        if fileManager.fileExists(atPath: oldBackups.path) {
            try merge(oldBackups, into: newBackups, fileManager: fileManager)
        }
        defaults.set(true, forKey: completedKey)
    }

    private static func merge(_ source: URL, into destination: URL, fileManager: FileManager) throws {
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        for child in try fileManager.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
            let values = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            // Backups are regular files/directories. Never import links to external locations.
            guard values.isSymbolicLink != true else { continue }
            let target = destination.appending(path: child.lastPathComponent)
            if values.isDirectory == true {
                try merge(child, into: target, fileManager: fileManager)
            } else {
                guard let copyTarget = try copyDestination(for: child, target: target, in: destination,
                                                           fileManager: fileManager) else { continue }
                try fileManager.copyItem(at: child, to: copyTarget)
                try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copyTarget.path)
            }
        }
    }

    /// Where to copy `file`, or nil when the destination already holds identical content under the original
    /// name or any earlier numbered copy (so a retried run does not add the same backup again). A collision
    /// with different content keeps both files: BackupManager-named files get `stamp_N-name`, other names `name_N`.
    private static func copyDestination(for file: URL, target: URL, in destination: URL,
                                        fileManager: FileManager) throws -> URL? {
        guard fileManager.fileExists(atPath: target.path) else { return target }
        let content = try Data(contentsOf: file)
        if try Data(contentsOf: target) == content { return nil }
        let name = file.lastPathComponent
        let stamp = String(name.prefix(15))
        let originalName = name.dropFirst(15).drop(while: { $0 != "-" }).dropFirst()
        let hasStamp = name.count > 16 && !originalName.isEmpty
        var sequence = 2
        while true {
            let numberedName = hasStamp ? "\(stamp)_\(sequence)-\(originalName)" : "\(name)_\(sequence)"
            let numbered = destination.appending(path: numberedName)
            guard fileManager.fileExists(atPath: numbered.path) else { return numbered }
            if try Data(contentsOf: numbered) == content { return nil }
            sequence += 1
        }
    }
}
