import Foundation

/// What a person types into Discover, checked before it becomes an argument of `brew search`: a package name or a
/// part of one. Never an option (`-…`), never a `/regex/`, no spaces.
public enum HomebrewSearchQuery {
    public static let maximumLength = 64

    /// The query to pass, or nil when there is nothing to search for or it could be read as something else.
    public static func validated(_ text: String) -> String? {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= maximumLength,
              query.range(of: #"^[A-Za-z0-9][A-Za-z0-9+_.@/-]*$"#, options: .regularExpression) != nil else { return nil }
        return query
    }
}

/// One hit of `brew search`.
public struct HomebrewSearchResult: Identifiable, Equatable, Sendable {
    public let id: HomebrewPackageID
    public let isInstalled: Bool

    public var name: String { id.name }
    public var kind: HomebrewPackageKind { id.kind }

    public init(id: HomebrewPackageID, isInstalled: Bool) {
        self.id = id
        self.isInstalled = isInstalled
    }
}

/// Formulae and casks found for one query, exact matches first.
public struct HomebrewSearchResults: Equatable, Sendable {
    /// More would only be noise in a list; brew's own order is kept within each kind.
    public static let limit = 100

    public let query: String
    public let formulae: [HomebrewSearchResult]
    public let casks: [HomebrewSearchResult]
    /// brew found more than `limit` of a kind.
    public let truncated: Bool

    public init(query: String, formulae: [HomebrewSearchResult], casks: [HomebrewSearchResult], truncated: Bool) {
        self.query = query
        self.formulae = formulae
        self.casks = casks
        self.truncated = truncated
    }

    public var isEmpty: Bool { formulae.isEmpty && casks.isEmpty }

    /// Builds the results from the two searches' names, marking what the installed list already has.
    public static func make(query: String, formulae: [String], casks: [String], installed: Set<HomebrewPackageID>) -> Self {
        func results(_ names: [String], _ kind: HomebrewPackageKind) -> [HomebrewSearchResult] {
            var seen = Set<String>()
            let unique = names.filter { seen.insert($0).inserted }
            // An exact name first: `node` before `node-build`.
            let ordered = unique.filter { $0.caseInsensitiveCompare(query) == .orderedSame }
                + unique.filter { $0.caseInsensitiveCompare(query) != .orderedSame }
            return ordered.prefix(limit).map { name in
                let id = HomebrewPackageID(kind: kind, name: name)
                return HomebrewSearchResult(id: id, isInstalled: installed.contains(id))
            }
        }
        return Self(query: query, formulae: results(formulae, .formula), casks: results(casks, .cask),
                    truncated: formulae.count > limit || casks.count > limit)
    }
}

extension HomebrewParsers {
    /// `brew search --formula|--cask`: one name per line when not printing to a terminal. Exit status 1 with "No
    /// formulae or casks found" is an empty result.
    public static func searchNames(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("==>") && HomebrewNames.isValid($0) }
    }

    /// The names in brew's "No available formula with the name "x"" and "Cask 'x' is unavailable" errors.
    static func unknownNames(_ text: String) -> Set<String> {
        let patterns = [#"No available formula with the name "([^"]+)""#, #"Cask '([^']+)' is unavailable"#]
        var names = Set<String>()
        for pattern in patterns {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range(at: 1), in: text) { names.insert(String(text[range])) }
            }
        }
        return names
    }

    static func isEmptySearch(status: Int32, output: String) -> Bool {
        status == 1 && output.contains("No formulae or casks found")
    }
}
