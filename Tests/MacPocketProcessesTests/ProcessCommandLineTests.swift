import Darwin
import Foundation
import XCTest
@testable import MacPocketCore
@testable import MacPocketProcesses

final class ProcessCommandLineTests: XCTestCase {
    /// The copied line pastes into a shell as the same arguments.
    func testArgumentsAreQuotedOnlyWhereAShellNeedsIt() {
        XCTAssertEqual(ProcessCommandLine.text(["node", "/Users/me/app/server.js", "--port=4422"]), "node /Users/me/app/server.js --port=4422")
        XCTAssertEqual(ProcessCommandLine.text(["bun", "run", "dev server", "it's"]), #"bun run 'dev server' 'it'\''s'"#)
        XCTAssertEqual(ProcessCommandLine.text(["echo", "", "$HOME", "a*b"]), "echo '' '$HOME' 'a*b'")
        XCTAssertEqual(ProcessCommandLine.text([]), "")
        XCTAssertEqual(ProcessCommandLine.text(["x", "=a", "a=b"]), "x '=a' a=b", "zsh expands a word that starts with = to a command path")
    }

    func testTheCommandLineOfOnesOwnProcessIsReadAndAnotherUsersIsNot() async throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        defer { child.terminate() }
        let snapshot = try await ProcessMonitor().snapshot()
        let entry = try XCTUnwrap(snapshot.processes.first { $0.pid == child.processIdentifier })
        XCTAssertEqual(ProcessCommandLine.read(entry), "/bin/sleep 30")
        XCTAssertNil(ProcessCommandLine.read(entry, currentUser: getuid() + 1), "only the user's own processes are read")
        child.terminate()
        child.waitUntilExit()
        XCTAssertNil(ProcessCommandLine.read(entry), "a process that ended is not read under its old identity")
    }
}
