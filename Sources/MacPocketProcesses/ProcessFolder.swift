import Darwin
import Foundation
import MacPocketCore

/// A process's working directory, which tells two `bun` or `claude` processes apart by the project they run in.
enum ProcessFolder {
    /// The working directory of one of the user's own processes; nil for other users' processes and for "/", where
    /// apps and agents started by launchd run, because it says nothing about them. Read when shown, never stored:
    /// a process can change its directory.
    static func workingDirectory(of entry: ProcessEntry, currentUser: uid_t = getuid()) -> String? {
        guard entry.identity.effectiveUserID == currentUser else { return nil }
        return meaningful(BuildActivity.workingDirectory(of: entry.pid))
    }

    static func meaningful(_ directory: String?) -> String? {
        guard let directory, !directory.isEmpty, directory != "/" else { return nil }
        return directory
    }

    /// The folder with the home folder written as "~".
    static func display(_ directory: String, home: String = NSHomeDirectory()) -> String {
        guard !home.isEmpty, directory == home || directory.hasPrefix(home + "/") else { return directory }
        return "~" + directory.dropFirst(home.count)
    }
}
