import Foundation

/// The contents `bsdtar -tv --numeric-owner` lists, checked before anything is written.
///
/// Lines are read as bytes: a combining mark after a slash or a space would hide it from comparisons by character.
struct ArchiveListing: Equatable {
    struct Item: Equatable {
        enum Kind: Equatable { case file, folder, link, hardLink }

        var kind: Kind
        /// The possible names. More than one only for a symbolic link whose name or target holds the arrow bsdtar
        /// prints between them.
        var paths: [String]
        var byteCount: Int64
    }

    /// Contents this large are refused when the archive is also `suspiciousRatio` times smaller.
    static let suspiciousBytes: Int64 = 50_000_000_000
    static let suspiciousRatio: Int64 = 1_000
    /// Files take whole blocks, and every item some room in the catalog.
    private static let blockBytes: Int64 = 4_096
    private static let linkSeparator = Array(" -> ".utf8), hardLinkSeparator = Array(" link to ".utf8)

    private(set) var items: [Item] = []
    private(set) var contentBytes: Int64 = 0
    /// What the contents occupy on disk.
    private(set) var diskBytes: Int64 = 0

    init(output: String) throws {
        var names: Set<[UInt8]> = []
        for line in output.utf8.split(separator: UInt8(ascii: "\n")) {
            try Task.checkCancellation()
            guard let row = Row(line) else { throw ArchiveExtractionError.damaged }
            let item = try Self.item(row, knownNames: &names)
            let (total, overflow) = contentBytes.addingReportingOverflow(row.byteCount)
            guard !overflow, total < Int64.max / 4 else { throw ArchiveExtractionError.suspiciousSize }
            items.append(item)
            contentBytes = total
            diskBytes += (row.byteCount + Self.blockBytes - 1) / Self.blockBytes * Self.blockBytes + Self.blockBytes
        }
        // The reader finds nothing in a file it cannot make sense of, and reports success.
        guard !items.isEmpty else { throw ArchiveExtractionError.damaged }
    }

    func isSuspicious(archiveBytes: Int64) -> Bool {
        contentBytes > Self.suspiciousBytes && contentBytes / Self.suspiciousRatio > archiveBytes
    }

    private static func item(_ row: Row, knownNames: inout Set<[UInt8]>) throws -> Item {
        let isLink = row.kind == UInt8(ascii: "l")
        guard isLink || "-d?h".utf8.contains(row.kind) else { throw ArchiveExtractionError.unsafeContents }
        let splits = splits(of: row.text, at: isLink ? linkSeparator : hardLinkSeparator)
        // A name may itself hold the separator, so every way to read the line has to be safe. Where a symbolic link
        // leads is checked on the extracted tree.
        let pieces = [isLink ? splits.first?.name ?? row.text : row.text] + (isLink ? [] : splits.flatMap { [$0.name, $0.target] })
        guard pieces.allSatisfy(ArchivePathSafety.isInside) else { throw ArchiveExtractionError.unsafeContents }

        var kind = row.kind == UInt8(ascii: "d") ? Item.Kind.folder : .file
        var paths = [row.text]
        if isLink {
            kind = .link
            if !splits.isEmpty { paths = splits.map(\.name) }
        } else if let hardLink = splits.first(where: { knownNames.contains($0.target) }) {
            // A hard link names a file that came before it; without one the words belong to the item's own name.
            kind = .hardLink
            paths = [hardLink.name]
        }
        knownNames.formUnion(paths)
        return Item(kind: kind, paths: paths.map { String(decoding: $0, as: UTF8.self) }, byteCount: row.byteCount)
    }

    private static func splits(of text: [UInt8], at separator: [UInt8]) -> [(name: [UInt8], target: [UInt8])] {
        guard text.count > separator.count else { return [] }
        return (1...text.count - separator.count)
            .filter { text[$0] == separator[0] && text[$0...].starts(with: separator) }
            .map { (Array(text[..<$0]), Array(text[($0 + separator.count)...])) }
    }

    /// `-rw-r--r--  0 0      0       20111 Sep 21  2012 folder/name.txt`
    private struct Row {
        let kind: UInt8
        let byteCount: Int64
        /// The name, and for a link its target.
        let text: [UInt8]

        /// The C locale's date takes twelve characters.
        private static let dateLength = 12

        init?(_ line: some Sequence<UInt8>) { self.init(bytes: Array(line)) }

        private init?(bytes line: [UInt8]) {
            let space = UInt8(ascii: " ")
            var position = 0
            func field() -> ArraySlice<UInt8> {
                while position < line.count, line[position] == space { position += 1 }
                let start = position
                while position < line.count, line[position] != space { position += 1 }
                return line[start..<position]
            }
            let mode = field()
            guard let kind = mode.first, mode.count >= 10 else { return nil }
            // Link count, owner, group, size.
            let numbers = (0..<4).map { _ in Int64(String(decoding: field(), as: UTF8.self)) }
            guard numbers.allSatisfy({ $0 != nil }), let byteCount = numbers[3], byteCount >= 0 else { return nil }
            let nameStart = position + 1 + Self.dateLength + 1
            guard line.count > nameStart, line[position] == space, line[nameStart - 1] == space else { return nil }
            self.kind = kind
            self.byteCount = byteCount
            text = Self.unescaped(line[nameStart...])
        }

        /// bsdtar writes control characters, backslashes and bytes that are no text as `\n`, `\\` or `\302`.
        private static func unescaped(_ text: ArraySlice<UInt8>) -> [UInt8] {
            let named: [UInt8: UInt8] = [UInt8(ascii: "a"): 7, UInt8(ascii: "b"): 8, UInt8(ascii: "t"): 9, UInt8(ascii: "n"): 10,
                                         UInt8(ascii: "v"): 11, UInt8(ascii: "f"): 12, UInt8(ascii: "r"): 13,
                                         UInt8(ascii: "\\"): UInt8(ascii: "\\")]
            var result: [UInt8] = [], position = text.startIndex
            while position < text.endIndex {
                let byte = text[position]
                position += 1
                guard byte == UInt8(ascii: "\\"), position < text.endIndex else { result.append(byte); continue }
                if let value = named[text[position]] {
                    result.append(value)
                    position += 1
                } else if let value = UInt8(String(decoding: text[position...].prefix(3), as: UTF8.self), radix: 8), position + 3 <= text.endIndex {
                    result.append(value)
                    position += 3
                } else {
                    result.append(byte)
                }
            }
            return result
        }
    }
}

enum ArchivePathSafety {
    private static let slash = UInt8(ascii: "/"), parent = Array("..".utf8), current = Array(".".utf8)

    /// A relative path that never climbs.
    static func isInside(_ path: [UInt8]) -> Bool {
        !path.isEmpty && path[0] != slash && !path.split(separator: slash).contains { $0.elementsEqual(parent) }
    }

    /// Whether a symbolic link stays below the root, given how many folders lie between the root and the link.
    /// `..` is accepted only at the start: those steps leave real folders, while one after a name could leave the
    /// target of another link.
    static func linkStaysInside(target: String, depth: Int) -> Bool {
        let target = Array(target.utf8)
        guard !target.isEmpty, target[0] != slash else { return false }
        let steps = target.split(separator: slash).filter { !$0.elementsEqual(current) }
        let climbs = steps.prefix { $0.elementsEqual(parent) }.count
        return climbs <= depth && !steps.dropFirst(climbs).contains { $0.elementsEqual(parent) }
    }
}
