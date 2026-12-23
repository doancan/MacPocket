import AppKit
import XCTest
@testable import MacPocketCore
@testable import MacPocketProcesses

/// Key events are built and handed to the table object directly; nothing is posted to the screen.
@MainActor
final class ProcessTableKeyboardTests: XCTestCase {
    private final class TwoRows: NSObject, NSTableViewDataSource {
        func numberOfRows(in tableView: NSTableView) -> Int { 2 }
    }

    private let rows = TwoRows()

    private func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                                       context: nil, characters: "\u{8}", charactersIgnoringModifiers: "\u{8}", isARepeat: false,
                                       keyCode: code))
    }

    private func table() -> (ProcessNativeTable.RowSelectingTableView, () -> [(Int, Bool)]) {
        let table = ProcessNativeTable.RowSelectingTableView()
        table.addTableColumn(NSTableColumn(identifier: .init("name")))
        table.dataSource = rows
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        var requests: [(Int, Bool)] = []
        table.deleteRequest = { requests.append(($0, $1)) }
        return (table, { requests })
    }

    func testDeleteAsksToEndTheSelectedRowAndOptionForcesIt() throws {
        let (table, requests) = table()
        table.keyDown(with: try key(51))
        table.keyDown(with: try key(51, .command))
        table.keyDown(with: try key(117))
        table.keyDown(with: try key(51, .option))
        XCTAssertEqual(requests().map(\.0), [1, 1, 1, 1])
        XCTAssertEqual(requests().map(\.1), [false, false, false, true])
    }

    func testOtherKeysAndNoSelectionAskNothing() throws {
        let (table, requests) = table()
        table.keyDown(with: try key(51, .shift))
        table.keyDown(with: try key(0))
        table.deselectAll(nil)
        table.keyDown(with: try key(51))
        XCTAssertTrue(requests().isEmpty)
    }

    func testTheCoordinatorAsksOnlyForAProcessItCanEnd() throws {
        func entry(_ pid: Int32, canTerminate: Bool) throws -> ProcessEntry {
            try JSONDecoder().decode(ProcessEntry.self, from: Data(#"{"canTerminate":\#(canTerminate),"command":"/bin/x","cpuPercent":0,"cpuSampleAvailable":true,"identity":{"effectiveUserID":1,"executablePath":"/bin/x","pid":\#(pid),"realUserID":1,"startMicroseconds":1,"startSeconds":1},"memorySampleAvailable":true,"name":"x","parentPID":1,"pid":\#(pid),"residentBytes":1,"state":"running","threadCount":1,"user":"u"}"#.utf8))
        }
        var asked: [(Int32, Bool)] = []
        let view = ProcessNativeTable(entries: [try entry(10, canTerminate: true), try entry(20, canTerminate: false)],
                                      selection: .constant(nil), showUser: true, showThreads: true, showGrowth: true, showFolder: false,
                                      growth: [:], origin: ProcessOrigin(), icon: { _ in nil }, sortKey: "cpu", sortAscending: false,
                                      canSignal: \.canTerminate, requestTermination: { asked.append(($0.pid, $1)) }, sort: { _, _ in })
        let coordinator = ProcessNativeTable.Coordinator(view)
        coordinator.requestTermination(row: 0, force: true)
        coordinator.requestTermination(row: 1, force: false)
        coordinator.requestTermination(row: 5, force: false)
        XCTAssertEqual(asked.map(\.0), [10])
        XCTAssertEqual(asked.map(\.1), [true])
    }
}
