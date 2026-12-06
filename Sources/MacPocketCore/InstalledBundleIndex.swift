/// Exact IDs and helpers separated from an installed ID by a dot or hyphen, ignoring case.
/// Lookup work depends on the candidate's separators rather than the number of installed applications.
struct InstalledBundleIndex {
    let identifiers: Set<String>

    init(_ identifiers: Set<String>) {
        self.identifiers = Set(identifiers.map { $0.lowercased() })
    }

    func containsApplicationOrHelper(_ candidate: String) -> Bool {
        matchingIdentifier(candidate) != nil
    }

    /// The installed ID (lowercased) that `candidate` is, or is a helper of; the longest match wins.
    func matchingIdentifier(_ candidate: String) -> String? {
        guard !identifiers.isEmpty else { return nil }
        let candidate = candidate.lowercased()
        if identifiers.contains(candidate) { return candidate }
        for index in candidate.indices.reversed() where candidate[index] == "." || candidate[index] == "-" {
            let prefix = String(candidate[..<index])
            if identifiers.contains(prefix) { return prefix }
        }
        return nil
    }
}
