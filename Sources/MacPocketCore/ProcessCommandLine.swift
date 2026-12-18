import Darwin
import Foundation

/// A process's full command line, read only when the person asks to copy it and never kept: arguments can hold
/// tokens and paths.
public enum ProcessCommandLine {
    /// The arguments of one of the user's own processes as one shell line, or nil when they can't be read (another
    /// user's process, or one that ended or whose PID changed hands while it was read).
    public static func read(_ entry: ProcessEntry, currentUser: uid_t = getuid(),
                            reader: any ProcessArgumentsReading = DarwinProcessArguments()) -> String? {
        guard entry.identity.effectiveUserID == currentUser, ProcessMonitor.isRunning(entry.identity),
              let arguments = reader.arguments(of: entry.pid), ProcessMonitor.isRunning(entry.identity) else { return nil }
        return text(arguments)
    }

    /// The arguments joined so a shell reads them back unchanged: plain ones as they are, others in single quotes.
    public static func text(_ arguments: [String]) -> String {
        arguments.map(quoted).joined(separator: " ")
    }

    private static func quoted(_ argument: String) -> String {
        // A leading "=" makes zsh expand the word to a command's path, so it is quoted like any other special word.
        let needsQuotes = argument.isEmpty || argument.hasPrefix("=") || argument.unicodeScalars.contains(where: { !plain.contains($0) })
        guard needsQuotes else { return argument }
        return "'" + argument.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    private static let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@%+=:,./-")
}
