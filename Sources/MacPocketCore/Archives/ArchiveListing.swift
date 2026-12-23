import Foundation

/// The contents `bsdtar -tv --numeric-owner` lists, checked before anything is written.
struct ArchiveListing: Equatable {
    /// Contents this large are refused when the archive is also `suspiciousRatio` times smaller.
    static let suspiciousBytes: Int64 = 50_000_000_000
    static let suspiciousRatio: Int64 = 1_000
    /// Files take whole blocks, and every item some room in the catalog.
    private static let blockBytes: Int64 = 4_096

    private(set) var itemCount = 0
    private(set) var contentBytes: Int64 = 0
    /// What the contents occupy on disk.
    private(set) var diskBytes: Int64 = 0

    /// `-rw-r--r--  0 0      0       20111 Sep 21  2012 folder/name.txt`: bsdtar escapes line breaks and other control
    /// characters in names, so a line is always one item. The C locale's date takes twelve characters.
    init(output: String) throws {
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let match = line.wholeMatch(of: /(.)\S{9,10} +\d+ +\d+ +\d+ +(\d+) .{12} (.+)/), let size = Int64(match.2) else {
                throw ArchiveExtractionError.damaged
            }
            let kind = match.1, text = String(match.3)
            guard "-dl?h".contains(kind) else { throw ArchiveExtractionError.unsafeContents }
            // A name may itself hold the separator, so every way to read the line has to be safe. Where a symbolic
            // link leads is checked on the extracted tree.
            let separator = kind == "l" ? " -> " : " link to "
            let pieces = text.components(separatedBy: separator)
            let paths = kind == "l" ? [pieces[0]] : pieces + [text]
            guard paths.allSatisfy(ArchivePathSafety.isInside) else { throw ArchiveExtractionError.unsafeContents }
            let (total, overflow) = contentBytes.addingReportingOverflow(size)
            guard !overflow, total < Int64.max / 4 else { throw ArchiveExtractionError.suspiciousSize }
            itemCount += 1
            contentBytes = total
            diskBytes += (size + Self.blockBytes - 1) / Self.blockBytes * Self.blockBytes + Self.blockBytes
        }
        // The reader finds nothing in a file it cannot make sense of, and reports success.
        guard itemCount > 0 else { throw ArchiveExtractionError.damaged }
    }

    func isSuspicious(archiveBytes: Int64) -> Bool {
        contentBytes > Self.suspiciousBytes && contentBytes / Self.suspiciousRatio > archiveBytes
    }
}

enum ArchivePathSafety {
    /// A relative path that never climbs.
    static func isInside(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.split(separator: "/").contains("..")
    }

    /// Whether a symbolic link stays below the root, given how many folders lie between the root and the link.
    /// `..` is accepted only at the start: those steps leave real folders, while one after a name could leave the
    /// target of another link.
    static func linkStaysInside(target: String, depth: Int) -> Bool {
        guard !target.isEmpty, !target.hasPrefix("/") else { return false }
        let steps = target.split(separator: "/").filter { $0 != "." }
        let climbs = steps.prefix { $0 == ".." }.count
        return climbs <= depth && !steps.dropFirst(climbs).contains("..")
    }
}
