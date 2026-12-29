import Foundation
import MacPocketShared

/// One file Ghostty reads.
package struct GhosttyConfigFile: Equatable, Sendable, Identifiable {
    package let url: URL
    package let text: String
    package let exists: Bool
    /// Pulled in by a `config-file` line of another file.
    package let isIncluded: Bool
    package let isWritable: Bool
    package var id: String { url.path }
}

package struct GhosttyBackup: Equatable, Sendable, Identifiable {
    package let url: URL
    package let date: Date
    package var id: String { url.path }
}

package enum GhosttyStoreError: Error, Equatable {
    /// The file on disk is no longer the one that was opened.
    case changedOnDisk
    case notUTF8
    case notWritable
    case failed(String)
}

/// Finds, reads, backs up and replaces Ghostty's config files. Tests give it a temporary home.
package struct GhosttyConfigStore: Sendable {
    let configHome: URL
    let applicationSupport: URL
    let backups: URL
    package static let keptBackups = 20

    package init(home: URL, configHome: URL? = nil, backups: URL) {
        self.configHome = configHome ?? home.appending(path: ".config", directoryHint: .isDirectory)
        applicationSupport = home.appending(path: "Library/Application Support/com.mitchellh.ghostty", directoryHint: .isDirectory)
        self.backups = backups
    }

    package static var live: GhosttyConfigStore {
        let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].flatMap { $0.hasPrefix("/") ? URL(filePath: $0) : nil }
        return GhosttyConfigStore(home: .homeDirectory, configHome: xdg,
                                  backups: PocketIdentity.supportDirectory.appending(path: "GhosttyBackups", directoryHint: .isDirectory))
    }

    package var customThemes: URL { configHome.appending(path: "ghostty/themes", directoryHint: .isDirectory) }

    /// Ghostty reads all of these in this order; a later one wins setting by setting.
    var defaultFiles: [URL] {
        [configHome.appending(path: "ghostty", directoryHint: .isDirectory), applicationSupport].flatMap {
            [$0.appending(path: "config"), $0.appending(path: "config.ghostty")]
        }
    }

    /// Every file in the order Ghostty applies them: the default files, then the `config-file` includes, each of whose
    /// own includes come after all earlier ones.
    package func files() throws(GhosttyStoreError) -> [GhosttyConfigFile] {
        var found: [GhosttyConfigFile] = []
        for url in defaultFiles where FileManager.default.fileExists(atPath: url.path) { found.append(try read(url, isIncluded: false)) }
        var seen = Set(found.map { $0.url.resolvingSymlinksInPath().path })
        var index = 0
        while index < found.count, found.count < 50 {
            let file = found[index]
            index += 1
            for value in GhosttyConfigDocument(text: file.text).values("config-file") {
                guard let url = Self.include(value, from: Self.target(of: file.url)), seen.insert(url.resolvingSymlinksInPath().path).inserted,
                      FileManager.default.fileExists(atPath: url.path), let included = try? read(url, isIncluded: true) else { continue }
                found.append(included)
            }
        }
        return found
    }

    /// `?` marks an optional file; a path is relative to the file that names it.
    static func include(_ value: String, from file: URL) -> URL? {
        let path = value.hasPrefix("?") ? String(value.dropFirst()) : value
        guard !path.isEmpty else { return nil }
        if path.hasPrefix("~/") { return URL(filePath: (path as NSString).expandingTildeInPath) }
        return path.hasPrefix("/") ? URL(filePath: path) : file.deletingLastPathComponent().appending(path: path).standardizedFileURL
    }

    /// Where a first config goes. `config.ghostty` is only read since 1.2.3.
    package func newFile(for version: GhosttyVersion) -> GhosttyConfigFile {
        let name = version >= GhosttyVersion("1.2.3") ? "config.ghostty" : "config"
        return GhosttyConfigFile(url: applicationSupport.appending(path: name), text: "", exists: false, isIncluded: false, isWritable: true)
    }

    private func read(_ url: URL, isIncluded: Bool) throws(GhosttyStoreError) -> GhosttyConfigFile {
        let target = Self.target(of: url)
        guard let data = try? Data(contentsOf: target) else { throw .failed(url.path) }
        guard let text = String(validating: data, as: UTF8.self) else { throw .notUTF8 }
        let folder = target.deletingLastPathComponent().path
        let writable = FileManager.default.isWritableFile(atPath: target.path) && FileManager.default.isWritableFile(atPath: folder)
        return GhosttyConfigFile(url: url, text: text, exists: true, isIncluded: isIncluded, isWritable: writable)
    }

    /// The real file behind a link (a dotfiles folder), so saving replaces it and keeps the link.
    static func target(of url: URL) -> URL { url.resolvingSymlinksInPath() }

    // MARK: Writing

    /// Writes `text` next to the file, so relative includes resolve the same way, for Ghostty to check before `commit`.
    package func stage(_ text: String, for file: GhosttyConfigFile) throws(GhosttyStoreError) -> URL {
        guard file.isWritable else { throw .notWritable }
        let target = Self.target(of: file.url), folder = target.deletingLastPathComponent()
        let staged = folder.appending(path: ".macpocket-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let mode = (try? FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions]) as? Int ?? 0o644
            guard FileManager.default.createFile(atPath: staged.path, contents: nil, attributes: [.posixPermissions: mode]) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            let handle = try FileHandle(forWritingTo: staged)
            defer { try? handle.close() }
            try handle.write(contentsOf: Data(text.utf8))
            try handle.synchronize()
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: staged.path)
            return staged
        } catch {
            discard(staged)
            throw .failed(error.localizedDescription)
        }
    }

    package func discard(_ staged: URL) { try? FileManager.default.removeItem(at: staged) }

    /// Backs the old file up and puts the staged one in its place. Refuses when the file changed since `file` was read.
    package func commit(_ staged: URL, to file: GhosttyConfigFile, now: Date = Date()) throws(GhosttyStoreError) {
        let target = Self.target(of: file.url)
        let current = FileManager.default.fileExists(atPath: target.path) ? try? Data(contentsOf: target) : nil
        guard current == (file.exists ? Data(file.text.utf8) : nil) else { throw .changedOnDisk }
        do {
            if let current { try backUp(current, now: now) }
            guard rename(staged.path, target.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } catch {
            throw .failed(error.localizedDescription)
        }
    }

    // MARK: Backups

    private static func stamp() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter
    }

    private func backUp(_ data: Data, now: Date) throws {
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // A config can hold environment variables, so only its owner reads the copy.
        let url = backups.appending(path: Self.stamp().string(from: now) + ".ghostty")
        guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        for old in listBackups().dropFirst(Self.keptBackups) where old.url != url { try? FileManager.default.removeItem(at: old.url) }
    }

    /// Newest first.
    package func listBackups() -> [GhosttyBackup] {
        let formatter = Self.stamp()
        let files = (try? FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url in
            guard url.pathExtension == "ghostty", let date = formatter.date(from: url.deletingPathExtension().lastPathComponent) else { return nil }
            return GhosttyBackup(url: url, date: date)
        }.sorted { $0.date > $1.date }
    }

    package func text(of backup: GhosttyBackup) -> String? { try? String(contentsOf: backup.url, encoding: .utf8) }
}
