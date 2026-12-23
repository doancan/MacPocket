import AppKit
import XCTest
@testable import MacPocketCore
@testable import MacPocketProcesses

/// The Task Manager, the menu bar's list and the health text name the same busiest rows.
final class ProcessCPUUsersTests: XCTestCase {
    private func process(_ pid: Int32, _ name: String, cpu: Double?, path: String = "/usr/bin/tool", shortLived: Double? = nil,
                         names: [String]? = nil) -> ProcessEntry {
        ProcessEntry(pid: pid, name: name, user: "u", state: "running", cpuPercent: cpu ?? 0, cpuSampleAvailable: cpu != nil, residentBytes: 1,
                     memorySampleAvailable: true, threadCount: 1, parentPID: 1, command: path,
                     identity: ProcessIdentity(pid: pid, startSeconds: 1, startMicroseconds: 0, effectiveUserID: getuid(), realUserID: getuid(),
                                               executablePath: path),
                     canTerminate: true, shortLivedCPUPercent: shortLived, shortLivedNames: names)
    }

    private var browser: [ProcessEntry] {
        [process(1, "Browser", cpu: 20, path: "/Applications/Browser.app/Contents/MacOS/Browser"),
         process(2, "Helper", cpu: 30, path: "/Applications/Browser.app/Contents/Helpers/Helper")]
    }

    func testTheListAndItsRemainderAddUpToEveryProcess() {
        let own = browser + [process(3, "a", cpu: 40), process(4, "b", cpu: 5), process(5, "c", cpu: 1), process(6, "new", cpu: nil)]
        let users = ProcessCPUUsers(own: own, otherUsers: [process(7, "WindowServer", cpu: 45)], appPIDs: [1], groupsByApp: true, limit: 3)
        XCTAssertEqual(users.top.map(\.name), ["Browser ×2", "WindowServer", "a"])
        XCTAssertEqual(users.otherCount, 3)
        XCTAssertEqual(users.otherCPUPercent, 6, accuracy: 0.0001)
        XCTAssertEqual(users.top.reduce(0) { $0 + $1.cpuPercent } + users.otherCPUPercent, 141, accuracy: 0.0001)
    }

    func testItFollowsTheTaskManagersGrouping() {
        let users = ProcessCPUUsers(own: browser, otherUsers: [], appPIDs: [1], groupsByApp: false, limit: 6)
        XCTAssertEqual(users.top.map(\.name), ["Helper", "Browser"])
        XCTAssertEqual(users.otherCount, 0)
        XCTAssertEqual(users.otherCPUPercent, 0)
    }

    func testTheBusiestNameCountsHelpersAndSystemProcesses() {
        let defaults = UserDefaults(suiteName: "ProcessCPUUsersTests-\(UUID().uuidString)")!
        XCTAssertEqual(ProcessCPUUsers.busiestName(own: browser + [process(3, "a", cpu: 40)], otherUsers: [], defaults: defaults), "Browser ×2")
        XCTAssertEqual(ProcessCPUUsers.busiestName(own: browser, otherUsers: [process(7, "WindowServer", cpu: 90)], defaults: defaults), "WindowServer")
        XCTAssertNil(ProcessCPUUsers.busiestName(own: [process(3, "a", cpu: nil)], otherUsers: [], defaults: defaults))
        XCTAssertNil(ProcessCPUUsers.busiestName(own: [], otherUsers: [], defaults: defaults))
    }

    func testAGroupCarriesTheShortLivedWorkOfItsMembers() throws {
        let app = "/Applications/Editor.app/Contents/"
        let row = try XCTUnwrap(ProcessGrouping.group([
            process(1, "Editor", cpu: 10, path: app + "MacOS/Editor", shortLived: 4, names: ["git"]),
            process(2, "Helper", cpu: 60, path: app + "Helpers/Helper", shortLived: 50, names: ["tsc", "git"]),
        ]).rows.first)
        XCTAssertEqual(row.cpuPercent, 70, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(row.shortLivedCPUPercent), 54, accuracy: 0.0001)
        XCTAssertEqual(row.shortLivedNames, ["tsc", "git"], "the busiest member's first")
        XCTAssertNil(ProcessGrouping.group(browser).rows.first?.shortLivedCPUPercent)
    }

    func testTheRowNamesTheProgramsThatWereSeen() {
        func note(_ shortLived: Double?, _ names: [String]?) -> String? {
            ShortLivedCPUText.note(process(1, "zsh", cpu: 200, shortLived: shortLived, names: names))
        }
        let generic = String(localized: "+ kısa süreli süreçler")
        XCTAssertEqual(note(190, ["tsc", "esbuild", "clang"]), "+ tsc, esbuild")
        XCTAssertEqual(note(190, nil), generic)
        XCTAssertEqual(note(190, ["zsh"]), generic, "its own name says nothing new")
        XCTAssertNil(note(1, ["tsc"]), "not worth a word")
        XCTAssertNil(note(nil, nil))
        let help = ShortLivedCPUText.help(process(1, "zsh", cpu: 200, shortLived: 190, names: ["tsc", "esbuild", "clang"]), origin: "Terminal")
        XCTAssertTrue(help?.contains("tsc, esbuild, clang") == true && help?.contains("Terminal") == true, help ?? "")
        XCTAssertNil(ShortLivedCPUText.help(process(1, "zsh", cpu: 200), origin: nil))
    }

    func testEndingARowThatBlamesOtherProgramsSaysWhatGoesOn() {
        XCTAssertNotNil(ShortLivedCPUText.terminationNote(process(1, "zsh", cpu: 200, shortLived: 190, names: ["tsc"])))
        XCTAssertNil(ShortLivedCPUText.terminationNote(process(1, "zsh", cpu: 200, shortLived: 1)), "the row blames nobody else")
        XCTAssertNil(ShortLivedCPUText.terminationNote(process(1, "tsc", cpu: 200)))
    }

    func testTheOriginNamesTheApplicationAndWhatRunsInIt() {
        func child(_ pid: Int32, _ name: String, of parent: Int32, path: String = "/bin/tool") -> ProcessEntry {
            ProcessEntry(pid: pid, name: name, user: "u", state: "running", cpuPercent: 0, cpuSampleAvailable: true, residentBytes: 1,
                         memorySampleAvailable: true, threadCount: 1, parentPID: parent, command: path,
                         identity: ProcessIdentity(pid: pid, startSeconds: 1, startMicroseconds: 0, effectiveUserID: 501, realUserID: 501,
                                                   executablePath: path), canTerminate: true)
        }
        let terminal = child(10, "Terminal", of: 1, path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal")
        let shell = child(12, "zsh", of: 11), claude = child(13, "claude", of: 12), build = child(14, "zsh", of: 13)
        let origin = ProcessOrigin(own: [terminal, shell, claude, build, child(15, "make", of: 14), child(16, "sh", of: 15), child(17, "cc", of: 16)],
                                   otherUsers: [child(11, "login", of: 10)])
        XCTAssertEqual(origin.path(to: build), "Terminal › zsh › claude")
        XCTAssertEqual(origin.path(to: child(17, "cc", of: 16)), "Terminal › … › zsh › make › sh")
        XCTAssertNil(origin.path(to: terminal), "its row already names the application")
        XCTAssertNil(origin.path(to: child(20, "agent", of: 1)), "launchd started it")
        XCTAssertNil(origin.path(to: child(21, "orphan", of: 999)))
        let loop = ProcessOrigin(own: [child(30, "a", of: 31), child(31, "b", of: 30)])
        XCTAssertEqual(loop.path(to: child(30, "a", of: 31)), "b", "a PID that changed hands must not loop")
    }

    @MainActor func testTheNoteStaysReadableOnASelectedRow() {
        let name = ProcessCellView.Name(text: "zsh", note: "+ note")
        let plain = ProcessCellView.nameText(name, selected: false), selected = ProcessCellView.nameText(name, selected: true)
        XCTAssertEqual(plain.string, "zsh + note")
        XCTAssertEqual(plain.attribute(.foregroundColor, at: 5, effectiveRange: nil) as? NSColor, .secondaryLabelColor)
        XCTAssertEqual(selected.attribute(.foregroundColor, at: 5, effectiveRange: nil) as? NSColor, .alternateSelectedControlTextColor)
        XCTAssertEqual((plain.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.lineBreakMode, .byTruncatingTail)
    }
}
