import Foundation

/// The commands that run the system's reader, `/usr/bin/bsdtar`, and what its messages mean.
///
/// A multi-part archive is given to it part after part on its standard input. libarchive reads such a stream like the
/// files opened together, except that it needs at least 512 bytes after the start of a RAR5 part to find it: padding
/// follows a last part that is shorter.
struct ArchiveReader {
    private static let paddingBytes = 4_096
    private let files: [String]

    init(volumes: [URL], staging: URL) throws {
        guard volumes.count > 1 else { files = volumes.map(\.path); return }
        let padding = staging.appendingPathComponent("padding")
        try Data(count: Self.paddingBytes).write(to: padding)
        files = volumes.map(\.path) + [padding.path]
    }

    /// The first argument is how many of the following are for bsdtar; the rest are files. They reach the shell as
    /// arguments and never as part of the script. The reader ends when standard input does, which MacPocket holds
    /// open while it lives: a crash leaves no reader running.
    private static let script = #"""
    exec 3<&0
    count=$1; shift; options=("${@:1:$count}"); shift "$count"
    if [ $# -gt 1 ]; then
        /bin/cat -- "$@" 3<&- | /usr/bin/bsdtar "${options[@]}" -f - 3<&- &
    else
        /usr/bin/bsdtar "${options[@]}" -f "$1" 3<&- &
    fi
    reader=$!
    # The first process of the pipeline and the last: cat and bsdtar.
    processes="$(jobs -p) $reader"
    { read -r _ <&3; kill $processes; } >/dev/null 2>&1 &
    watcher=$!
    wait "$reader"; status=$?
    kill "$watcher" 2>/dev/null
    exit "$status"
    """#

    func command(_ options: [String]) -> (path: String, arguments: [String]) {
        ("/bin/bash", ["-c", Self.script, "bsdtar", String(options.count)] + options + files)
    }

    static let run: ArchiveExtractor.CommandRunner = { path, arguments, timeout, environment in
        let lifeline = Pipe()
        // Other processes MacPocket starts must not hold it open.
        _ = fcntl(lifeline.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
        defer { try? lifeline.fileHandleForWriting.close() }
        return try await BoundedProcess.run(path, arguments, timeout: timeout, environment: environment,
                                            standardInput: lifeline.fileHandleForReading)
    }

    // MARK: Messages

    /// libarchive's messages for archives that are fine but beyond it. Passwords are recognized in the headers.
    private static let limits = [
        "RAR solid archive support unavailable", "RAR encryption support unavailable", "Encryption is not supported",
        "Unsupported compression method for RAR file", "Compression method not supported", "Declared dictionary size is not supported",
        "Parsing filters is unsupported", "No support for RAR VM program filter", "Unsupported filter type",
        "Files with unknown unpacked size are not supported", "Unsupported Host OS",
    ]

    /// Messages about the Mac or its disk, not about the archive.
    private static let systemProblems = ["could not chdir to", "Can't create", "Write failed"]
    /// How `cat` starts when it cannot read a part, for example after its disk was ejected: parts have absolute paths.
    private static let unreadablePart = "cat: /"
    private static let failureStatus: Int32 = 1

    /// Nil when the reader did its work. It also ends well when `cat` could not read any part: an empty stream is an
    /// archive with nothing in it.
    static func failure(_ result: BoundedProcess.Result) -> ArchiveExtractionError? {
        let missesPart = result.errorOutput.split(separator: "\n").contains { $0.hasPrefix(unreadablePart) }
        return result.status == 0 && !missesPart ? nil : error(result)
    }

    /// Every message follows a colon, after the name of the program or of the file it is about.
    private static func error(_ result: BoundedProcess.Result) -> ArchiveExtractionError {
        let output = result.errorOutput
        let lines = output.split(separator: "\n")
        if let problem = lines.first(where: { line in
            line.hasPrefix(unreadablePart) || systemProblems.contains { line.contains(": " + $0) }
        }) {
            return .unexpected("\(problem).")
        }
        // The reader itself fails with 1; any other status means that it was ended or never ran.
        guard result.status == failureStatus else {
            return .unexpected(["bsdtar \(result.status)", lines.last.map(String.init)].compactMap { $0 }.joined(separator: ", ") + ".")
        }
        return limits.contains { output.contains(": " + $0) } ? .unsupported : .damaged
    }

    static func ranOutOfSpace(_ output: String) -> Bool { output.contains(": No space left on device") }
}
