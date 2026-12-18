import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

@MainActor
final class HostsModelTests: XCTestCase {
    private var directory: URL!
    private var hosts: URL!

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocket-hostsmodel-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        hosts = directory.appendingPathComponent("hosts")
        try "127.0.0.1\tlocalhost\n".write(to: hosts, atomically: true, encoding: .utf8)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        try await super.tearDown()
    }

    /// Switching to another Network tab and back calls `load()` again; unsaved edits must survive it.
    func testReloadKeepsUnsavedEdits() throws {
        let model = HostsModel(path: hosts.path)
        model.load()
        XCTAssertTrue(model.add(address: "10.0.0.1", hostnames: "nas.local", comment: "", group: nil))
        XCTAssertTrue(model.isDirty)
        model.load()
        XCTAssertTrue(model.isDirty)
        XCTAssertTrue(model.draft.text.contains("nas.local"))
        XCTAssertFalse(model.changedOnDisk)
    }

    func testFileChangedUnderUnsavedEditsKeepsTheEditsAndSaysSo() throws {
        let model = HostsModel(path: hosts.path)
        model.load()
        XCTAssertTrue(model.add(address: "10.0.0.1", hostnames: "nas.local", comment: "", group: nil))
        try "127.0.0.1\tlocalhost\n192.168.65.2\thost.docker.internal\n".write(to: hosts, atomically: true, encoding: .utf8)
        model.load()
        XCTAssertTrue(model.draft.text.contains("nas.local"))
        XCTAssertTrue(model.changedOnDisk)

        model.reloadFromDisk()
        XCTAssertFalse(model.isDirty)
        XCTAssertFalse(model.changedOnDisk)
        XCTAssertTrue(model.draft.text.contains("host.docker.internal"))
    }

    func testCleanDraftFollowsTheFile() throws {
        let model = HostsModel(path: hosts.path)
        model.load()
        try "127.0.0.1\tlocalhost\n10.1.1.1\tother.local\n".write(to: hosts, atomically: true, encoding: .utf8)
        model.load()
        XCTAssertFalse(model.isDirty)
        XCTAssertTrue(model.draft.text.contains("other.local"))
        XCTAssertFalse(model.changedOnDisk)
    }

    /// A file that does not end in a newline, or is empty, is not "changed" just because the parsed text adds one.
    func testFileWithoutTrailingNewlineOrEmptyIsNotReportedAsChanged() throws {
        for content in ["127.0.0.1\tlocalhost", ""] {
            try content.write(to: hosts, atomically: true, encoding: .utf8)
            let model = HostsModel(path: hosts.path)
            model.load()
            XCTAssertTrue(model.add(address: "10.0.0.1", hostnames: "nas.local", comment: "", group: nil))
            model.load()
            XCTAssertFalse(model.changedOnDisk, "content: \(content.debugDescription)")
            XCTAssertTrue(model.isDirty)
        }
    }
}
