/// A known_hosts line of another file whose host already has a different key of the same type here: either the
/// server's key changed or one of the files is wrong, so it is never added without the user choosing to.
public struct KnownHostsConflict: Equatable, Sendable, Identifiable {
    /// The incoming line, normalized.
    public let line: String
    /// The host name as written (`host`, `[host]:port`), or `|1|…` for a hashed name.
    public let host: String
    public let keyType: String
    public var id: String { line }
}

/// Adds known_hosts lines another file has and this one lacks. Never removes, reorders or rewrites a line.
public enum KnownHostsMerge {
    /// Lines of `theirs` that `ours` does not have, each once and in `theirs` order: `additions` are new hosts
    /// or key types; `conflicts` name a host and key type `ours` already has with a different key. Lines are
    /// compared normalized (trimmed, runs of blanks as one space); hashed names compare verbatim. Blank lines
    /// and comments are left out.
    public static func plan(from theirs: String, into ours: String) -> (additions: [String], conflicts: [KnownHostsConflict]) {
        var known: [NameAndType: Set<String>] = [:]
        for entry in KnownHostsDocument(parsing: ours).entries where entry.marker == nil {
            for name in entry.names { known[NameAndType(name: identity(of: name), keyType: entry.keyType), default: []].insert(entry.keyBase64) }
        }
        var additions: [String] = []
        var conflicts: [KnownHostsConflict] = []
        for line in linesToAdd(from: theirs, into: ours) {
            let entry = KnownHostsDocument(parsing: line).entries.first
            let clash = entry.flatMap { entry -> KnownHostsConflict? in
                guard entry.marker == nil else { return nil }
                for name in entry.names {
                    let key = NameAndType(name: identity(of: name), keyType: entry.keyType)
                    if let keys = known[key], !keys.contains(entry.keyBase64) {
                        return KnownHostsConflict(line: line, host: key.name, keyType: entry.keyType)
                    }
                }
                return nil
            }
            if let clash { conflicts.append(clash) } else { additions.append(line) }
        }
        return (additions, conflicts)
    }

    /// Lines of `theirs` that `ours` does not have (normalized), in `theirs` order, each once. Blank lines and
    /// comments are left out.
    public static func linesToAdd(from theirs: String, into ours: String) -> [String] {
        let have = Set(lines(of: ours))
        var seen = Set<String>()
        return lines(of: theirs).filter { !$0.isEmpty && !$0.hasPrefix("#") && !have.contains($0) && seen.insert($0).inserted }
    }

    /// `old` with `added` appended, one per line, ending in a newline.
    public static func appending(_ added: [String], to old: String) -> String {
        guard !added.isEmpty else { return old }
        let separator = old.isEmpty || old.hasSuffix("\n") ? "" : "\n"
        return old + separator + added.joined(separator: "\n") + "\n"
    }

    private struct NameAndType: Hashable {
        let name: String
        let keyType: String
    }

    private static func identity(of name: KnownHostName) -> String {
        switch name {
        case .plain(let address): address.literal
        case .hashed(let salt, let hash): "|1|" + salt.base64EncodedString() + "|" + hash.base64EncodedString()
        }
    }

    /// Trimmed, with each run of spaces and tabs as one space.
    private static func lines(of text: String) -> [String] {
        text.split(whereSeparator: { $0.isNewline }).map { line in
            line.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
        }
    }
}
