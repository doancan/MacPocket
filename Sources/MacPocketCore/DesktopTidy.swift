import Darwin
import Foundation

/// Where Desktop tidy puts old captures.
public enum DesktopTidyAction: String, Codable, CaseIterable, Sendable {
    /// Into a month folder ("2026-12") inside the tidy folder.
    case moveToFolder
    case moveToTrash
}

/// A file on the Desktop as the tidy sees it.
public struct DesktopTidyFile: Equatable, Sendable {
    public let url: URL
    public let created: Date
    public let identity: FileIdentity
    /// macOS marks its own screenshots with `kMDItemIsScreenCapture`.
    public let markedAsScreenCapture: Bool

    public init(url: URL, created: Date, identity: FileIdentity, markedAsScreenCapture: Bool) {
        self.url = url
        self.created = created
        self.identity = identity
        self.markedAsScreenCapture = markedAsScreenCapture
    }
}

/// A file by its volume and inode, which stay the same when it is moved or renamed on that volume.
public struct DesktopTidyFileKey: Codable, Hashable, Sendable {
    public let device: Int32
    public let inode: UInt64

    public init(device: Int32, inode: UInt64) {
        self.device = device
        self.inode = inode
    }

    public init(_ identity: FileIdentity) {
        self.init(device: identity.device, inode: identity.inode)
    }
}

/// One file moved by a tidy run; `to` is where it is now (the month folder or the Trash).
public struct DesktopTidyMove: Codable, Equatable, Sendable {
    public let from: URL
    public let to: URL

    public init(from: URL, to: URL) {
        self.from = from
        self.to = to
    }
}

/// What one tidy run or its undo did, file by file.
public struct DesktopTidyReport: Equatable, Sendable {
    public var moved: [DesktopTidyMove] = []
    /// Files left where they were, with the reason.
    public var failed: [(name: String, reason: String)] = []
    /// Files Undo put back, so later runs leave them where they are.
    public var restored: [DesktopTidyFileKey] = []
    /// Moves Undo could not retry because the moved file no longer exists where it was put.
    public var gone: [DesktopTidyMove] = []

    public init() {}

    /// The moves of `moves` that Undo can still try: not undone and not gone for good.
    public func remaining(of moves: [DesktopTidyMove]) -> [DesktopTidyMove] {
        let undone = Set(self.moved.map(\.to)), lost = Set(gone.map(\.to))
        return moves.filter { !undone.contains($0.from) && !lost.contains($0.to) }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.moved == rhs.moved && lhs.gone == rhs.gone && lhs.restored == rhs.restored && lhs.failed.map(\.name) == rhs.failed.map(\.name) && lhs.failed.map(\.reason) == rhs.failed.map(\.reason)
    }
}

/// Moves screenshots and screen recordings older than a few days off the Desktop. A file is only touched with
/// positive evidence that it is a capture: macOS's screen-capture mark, or a capture name (MacPocket's or macOS's
/// prefix followed by the date and time the capture was taken) with an image or movie extension.
public enum DesktopTidy {
    public static let ageChoices = [1, 3, 7]
    public static let extensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "gif", "mov", "mp4"]
    /// Run at most this often while the screenshot tool is on.
    public static let interval: TimeInterval = 3_600

    /// "Ekran Resmi 2026-12-18 09.41.07.png", "Screenshot 2026-12-18 at 9.41.07 AM (2).png".
    public static func isCaptureName(_ name: String, prefixes: [String]) -> Bool {
        let url = URL(fileURLWithPath: name)
        guard extensions.contains(url.pathExtension.lowercased()) else { return false }
        let stem = url.deletingPathExtension().lastPathComponent
        for prefix in prefixes where !prefix.isEmpty && stem.hasPrefix(prefix + " ") {
            let rest = String(stem.dropFirst(prefix.count + 1))
            // Date, an optional "at", a 24 or 12-hour time with dots, an optional AM/PM (macOS puts a narrow
            // no-break space before it) and an optional " (2)" counter.
            if rest.wholeMatch(of: /\d{4}-\d{2}-\d{2}( at)? \d{1,2}\.\d{2}\.\d{2}([ \u{202F}](AM|PM|ÖÖ|ÖS))?( \(\d+\))?/) != nil { return true }
        }
        return false
    }

    /// Whether a settings change can make files due that were not due before (the rule turned on, a shorter
    /// age): the page asks before those move.
    public static func changeCanMoveFiles(enabled: (old: Bool, new: Bool), ageDays: (old: Int, new: Int)) -> Bool {
        guard enabled.new else { return false }
        return !enabled.old || ageDays.new < ageDays.old
    }

    /// Whether the automatic run waited a full `interval` since the last one; nil when there was none.
    /// Not measured with the Mac's clock: setting it must neither delay the run nor bring it forward, as files move.
    public static func checkIsDue(last: ContinuousClock.Instant?, now: ContinuousClock.Instant = .now) -> Bool {
        guard let last else { return true }
        return now - last >= .seconds(interval)
    }

    public static func isDue(created: Date, ageDays: Int, now: Date) -> Bool {
        now.timeIntervalSince(created) >= TimeInterval(max(1, ageDays)) * 86_400
    }

    /// Files put back by Undo are remembered at most this many at a time (the oldest are forgotten first).
    public static let keptBackLimit = 500

    /// The captures to move now, oldest first. `keptBack` are files Undo put back: they stay on the Desktop.
    public static func candidates(_ files: [DesktopTidyFile], prefixes: [String], ageDays: Int, now: Date,
                                  keptBack: Set<DesktopTidyFileKey> = []) -> [DesktopTidyFile] {
        files.filter { file in
            guard isDue(created: file.created, ageDays: ageDays, now: now),
                  !keptBack.contains(DesktopTidyFileKey(file.identity)) else { return false }
            let name = file.url.lastPathComponent
            return isCaptureName(name, prefixes: prefixes)
                || (file.markedAsScreenCapture && extensions.contains(file.url.pathExtension.lowercased()))
        }
        .sorted { $0.created < $1.created }
    }

    /// "2026-12" in the Gregorian calendar and the given calendar's time zone, whatever calendar the region uses
    /// (a Japanese or Buddhist calendar would give "0008-12" or "2569-12").
    public static func monthFolderName(for date: Date, calendar: Calendar) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    /// A free name in `folder`: "name.png", then "name (2).png", …
    public static func freeURL(for name: String, in folder: URL, exists: (URL) -> Bool) -> URL {
        let original = folder.appendingPathComponent(name)
        guard exists(original) else { return original }
        let stem = original.deletingPathExtension().lastPathComponent
        let suffix = original.pathExtension.isEmpty ? "" : "." + original.pathExtension
        var counter = 2
        while true {
            let candidate = folder.appendingPathComponent("\(stem) (\(counter))\(suffix)")
            if !exists(candidate) { return candidate }
            counter += 1
        }
    }
}

/// Reads the Desktop and moves files; every move re-checks the file right before acting and reports per file.
public struct DesktopTidyRunner: Sendable {
    public typealias Trash = @Sendable (URL) throws -> URL

    private let trash: Trash

    public init(trash: @escaping Trash = DesktopTidyRunner.moveToTrash) {
        self.trash = trash
    }

    public static func moveToTrash(_ url: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        guard let resulting = resulting as URL? else { throw CocoaError(.fileNoSuchFile) }
        return resulting
    }

    /// Regular files directly in `folder` (no folders, links or hidden files).
    public static func files(in folder: URL) throws -> [DesktopTidyFile] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey]
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
            .compactMap { url in
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                      values.isSymbolicLink != true, let created = values.creationDate,
                      let identity = try? FileIdentity.read(url) else { return nil }
                return DesktopTidyFile(url: url, created: created, identity: identity, markedAsScreenCapture: isMarkedAsScreenCapture(url))
            }
    }

    private static func isMarkedAsScreenCapture(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, XATTR_NOFOLLOW) > 0
    }

    public func tidy(_ files: [DesktopTidyFile], action: DesktopTidyAction, folder: URL, calendar: Calendar) -> DesktopTidyReport {
        var report = DesktopTidyReport()
        for file in files {
            let name = file.url.lastPathComponent
            // The file may have been renamed, replaced or opened for editing since it was listed.
            guard let now = try? FileIdentity.read(file.url), now.device == file.identity.device, now.inode == file.identity.inode,
                  now.size == file.identity.size, now.modifiedSeconds == file.identity.modifiedSeconds else {
                report.failed.append((name, String(localized: "dosya listelendikten sonra değişti")))
                continue
            }
            do {
                let destination: URL
                switch action {
                case .moveToTrash:
                    destination = try trash(file.url)
                case .moveToFolder:
                    let month = folder.appendingPathComponent(DesktopTidy.monthFolderName(for: file.created, calendar: calendar), isDirectory: true)
                    try FileManager.default.createDirectory(at: month, withIntermediateDirectories: true)
                    destination = DesktopTidy.freeURL(for: name, in: month) { FileManager.default.fileExists(atPath: $0.path) }
                    try FileManager.default.moveItem(at: file.url, to: destination)
                }
                report.moved.append(DesktopTidyMove(from: file.url, to: destination))
            } catch {
                report.failed.append((name, error.localizedDescription))
            }
        }
        return report
    }

    /// Puts moved files back where they were; a file whose old place is taken again stays where it is.
    public func undo(_ moves: [DesktopTidyMove]) -> DesktopTidyReport {
        var report = DesktopTidyReport()
        for move in moves {
            let name = move.from.lastPathComponent
            guard FileManager.default.fileExists(atPath: move.to.path) else {
                report.failed.append((name, String(localized: "dosya taşındığı yerde artık yok")))
                report.gone.append(move)
                continue
            }
            guard !FileManager.default.fileExists(atPath: move.from.path) else {
                report.failed.append((name, String(localized: "Masaüstünde aynı adda bir dosya var")))
                continue
            }
            do {
                try FileManager.default.moveItem(at: move.to, to: move.from)
                report.moved.append(DesktopTidyMove(from: move.to, to: move.from))
                if let identity = try? FileIdentity.read(move.from) { report.restored.append(DesktopTidyFileKey(identity)) }
            } catch {
                report.failed.append((name, error.localizedDescription))
            }
        }
        return report
    }
}
