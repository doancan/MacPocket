import MacPocketCore

/// Which processes started a process, up to the application it runs in: what tells one `zsh` from another.
package struct ProcessOrigin {
    private let processes: [Int32: ProcessEntry]

    /// Session plumbing between a terminal and its shell; it says nothing about whose work it is.
    private static let plumbing: Set<String> = ["login", "launchd"]
    private static let shownAncestors = 4

    package init(own: [ProcessEntry] = [], otherUsers: [ProcessEntry] = []) {
        processes = Dictionary((own + otherUsers).map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// "Terminal › zsh › claude" for a shell that `claude` started in Terminal; nil for a process of an application, whose
    /// row already names it, and for one launchd started.
    package func path(to entry: ProcessEntry) -> String? {
        guard ProcessGrouping.bundlePath(of: entry.command) == nil else { return nil }
        var names: [String] = []
        var seen: Set<Int32> = [entry.pid]
        var next = entry.parentPID
        while next > 1, seen.insert(next).inserted, let ancestor = processes[next] {
            if let bundle = ProcessGrouping.bundlePath(of: ancestor.command) {
                names.append(ProcessGrouping.bundleName(bundle))
                break
            }
            if !Self.plumbing.contains(ancestor.name) { names.append(ancestor.name) }
            next = ancestor.parentPID
        }
        names.reverse()
        if names.count > Self.shownAncestors { names = [names[0], "…"] + names.suffix(Self.shownAncestors - 1) }
        return names.isEmpty ? nil : names.joined(separator: " › ")
    }
}
