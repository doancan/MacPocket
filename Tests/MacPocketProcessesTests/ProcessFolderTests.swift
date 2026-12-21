import Darwin
import XCTest
@testable import MacPocketCore
@testable import MacPocketProcesses

final class ProcessFolderTests: XCTestCase {
    func testTheHomeFolderIsWrittenAsATilde() {
        XCTAssertEqual(ProcessFolder.display("/Users/ayse/Projects/purlay", home: "/Users/ayse"), "~/Projects/purlay")
        XCTAssertEqual(ProcessFolder.display("/Users/ayse", home: "/Users/ayse"), "~")
        XCTAssertEqual(ProcessFolder.display("/Users/ayseother/x", home: "/Users/ayse"), "/Users/ayseother/x")
        XCTAssertEqual(ProcessFolder.display("/opt/homebrew", home: "/Users/ayse"), "/opt/homebrew")
    }

    func testTheRootFolderSaysNothingAboutAProcess() {
        XCTAssertNil(ProcessFolder.meaningful("/"))
        XCTAssertNil(ProcessFolder.meaningful(nil))
        XCTAssertEqual(ProcessFolder.meaningful("/tmp/work"), "/tmp/work")
    }

    func testAChildsFolderIsReadAndAnotherUsersIsNot() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        child.currentDirectoryURL = folder
        try child.run()
        defer { child.terminate() }
        let snapshot = try await ProcessMonitor().snapshot()
        let entry = try XCTUnwrap(snapshot.processes.first { $0.pid == child.processIdentifier })
        let read = try XCTUnwrap(ProcessFolder.workingDirectory(of: entry))
        XCTAssertEqual(URL(fileURLWithPath: read).resolvingSymlinksInPath(), folder.resolvingSymlinksInPath())
        XCTAssertNil(ProcessFolder.workingDirectory(of: entry, currentUser: getuid() + 1))
    }
}
