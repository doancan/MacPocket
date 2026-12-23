import AppKit
import XCTest
import MacPocketCore
@testable import MacPocketClipboard
import MacPocketTestSupport

@MainActor final class ClipboardSearchModelTests: XCTestCase {
    private var board: NSPasteboard?

    private func fixture() throws -> (ClipboardService, ClipboardItem) {
        let item = ClipboardItem(content: .text("İstanbul"), copiedAt: Date(timeIntervalSince1970: 1_800_000_000), sourceName: "Notlar")
        return (try fixture(items: [item]), item)
    }

    private func copyInAnotherApp(_ text: String, _ service: ClipboardService) {
        board?.clearContents()
        board?.setString(text, forType: .string)
        service.poll()
    }

    private func fixture(items: [ClipboardItem]) throws -> ClipboardService {
        let suite = "MacPocket.SearchTests." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let archive = ClipboardArchive(directory: directory)
        try archive.save(ClipboardHistory(items: items))
        let defaults = temporaryDefaults()
        var settings = ClipboardSettings()
        settings.enabled = true
        settings.retentionDays = nil
        settings.save(to: defaults)
        let board = NSPasteboard(name: .init(suite))
        self.board = board
        addTeardownBlock {
            await MainActor.run { NSPasteboard(name: .init(suite)).releaseGlobally() }
            try? FileManager.default.removeItem(at: directory)
        }
        let service = ClipboardService(host: .idle, defaults: defaults, archive: archive, pasteboard: board)
        service.loadStoredHistory()
        return service
    }

    private func settle(_ condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition())
    }

    func testRapidTypingDebouncesAndPendingSearchCannotPastePreviousResults() async throws {
        let (service, item) = try fixture()
        var queries: [String] = []
        let model = ClipboardSearchModel(service: service, delay: .milliseconds(30)) { query, _ in
            queries.append(query)
            return [item]
        }
        XCTAssertEqual(model.selectedItem, item)
        model.query = "i"
        model.query = "is"
        model.query = "istanbul"
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertNil(model.selectedItem)
        XCTAssertTrue(model.isSearching)
        model.move(by: 1)
        try await settle { !model.isSearching }
        XCTAssertEqual(queries, ["istanbul"])
        XCTAssertEqual(model.selectedItem, item)
        model.query = "missing"
        model.query = " "
        XCTAssertFalse(model.isSearching)
        XCTAssertEqual(model.items, [item])
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(queries, ["istanbul"])
        model.stop()
    }

    func testLateCanceledResponseCannotReplaceNewerQuery() async throws {
        let (service, item) = try fixture()
        var pending: [String: CheckedContinuation<[ClipboardItem], Never>] = [:]
        let model = ClipboardSearchModel(service: service, delay: .zero) { query, _ in
            await withCheckedContinuation { pending[query] = $0 }
        }
        model.query = "old"
        try await settle { pending["old"] != nil }
        model.query = "new"
        try await settle { pending["new"] != nil }
        pending.removeValue(forKey: "new")?.resume(returning: [])
        try await settle { !model.isSearching }
        pending.removeValue(forKey: "old")?.resume(returning: [item])
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertNil(model.selectedItem)
        model.stop()
    }

    func testRealIndexTracksHistoryMutationsFiltersAndRemount() async throws {
        let (service, item) = try fixture()
        let model = ClipboardSearchModel(service: service, delay: .zero)
        model.query = "ıstanbul"
        try await settle { !model.isSearching }
        XCTAssertEqual(model.items, [item])
        service.setPinned(true, item)
        try await settle { !model.isSearching }
        XCTAssertTrue(try XCTUnwrap(model.items.first).pinned)
        model.kind = .link
        try await settle { !model.isSearching }
        XCTAssertTrue(model.items.isEmpty)
        model.kind = nil
        try await settle { !model.isSearching }
        service.remove(item)
        XCTAssertNil(model.selectedItem)
        try await settle { !model.isSearching }
        XCTAssertTrue(model.items.isEmpty)
        model.stop()
        model.query = "notlar"
        XCTAssertFalse(model.isSearching)
        XCTAssertTrue(model.items.isEmpty)
        model.start()
        try await settle { !model.isSearching }
        XCTAssertTrue(model.items.isEmpty)
        model.stop()
    }

    // MARK: Selection

    /// Items "0"…"5" newest first, "5" pinned, so the list shows 5, 0, 1, 2, 3, 4.
    private func listFixture() throws -> ClipboardService {
        let items = (0..<6).map { number in
            ClipboardItem(content: .text("Not \(number)"), copiedAt: Date(timeIntervalSince1970: 1_800_000_000 - Double(number)), pinned: number == 5)
        }
        return try fixture(items: items)
    }

    private func texts(_ model: ClipboardSearchModel) -> [String] { model.items.compactMap(\.content.plainText) }
    private func selectedText(_ model: ClipboardSearchModel) -> String? { model.selectedItem?.content.plainText }

    func testDeletingTheSelectedItemSelectsItsNeighbour() throws {
        let service = try listFixture()
        let model = ClipboardSearchModel(service: service)
        XCTAssertEqual(texts(model), ["Not 5", "Not 0", "Not 1", "Not 2", "Not 3", "Not 4"])
        model.selectedIndex = 3
        service.remove(try XCTUnwrap(model.selectedItem))
        XCTAssertEqual(selectedText(model), "Not 3")
        service.remove(try XCTUnwrap(model.selectedItem))
        XCTAssertEqual(selectedText(model), "Not 4")
        service.remove(try XCTUnwrap(model.selectedItem))
        XCTAssertEqual(selectedText(model), "Not 1", "the last row is gone, so the row before it is next")
        XCTAssertEqual(texts(model), ["Not 5", "Not 0", "Not 1"])
        service.clearHistory(includingPinned: true)
        XCTAssertNil(model.selectedItem)
        model.stop()
    }

    func testPinningKeepsTheSameItemSelected() throws {
        let service = try listFixture()
        let model = ClipboardSearchModel(service: service)
        model.selectedIndex = 4
        XCTAssertEqual(selectedText(model), "Not 3")
        service.setPinned(true, try XCTUnwrap(model.selectedItem))
        XCTAssertEqual(selectedText(model), "Not 3")
        XCTAssertEqual(model.selectedItem?.pinned, true)
        service.setPinned(false, try XCTUnwrap(model.selectedItem))
        XCTAssertEqual(selectedText(model), "Not 3")
        XCTAssertEqual(model.selectedItem?.pinned, false)
        model.stop()
    }

    func testANewCopyKeepsTheSelectedItem() async throws {
        let service = try listFixture()
        service.runWithoutSystemHooksForTesting()
        let model = ClipboardSearchModel(service: service)
        model.selectedIndex = 2
        copyInAnotherApp("Not yeni", service)
        await service.waitForPendingCaptures()
        XCTAssertEqual(texts(model).prefix(2), ["Not 5", "Not yeni"])
        XCTAssertEqual(selectedText(model), "Not 1")
        model.stop()
    }

    func testChangesWhileSearchingKeepTheSelectionAndNothingIsSelectedMeanwhile() async throws {
        let service = try listFixture()
        service.runWithoutSystemHooksForTesting()
        let model = ClipboardSearchModel(service: service, delay: .zero)
        model.query = "not"
        try await settle { !model.isSearching }
        model.selectedIndex = 3
        XCTAssertEqual(selectedText(model), "Not 2")

        service.remove(try XCTUnwrap(model.selectedItem))
        XCTAssertNil(model.selectedItem, "a second ⌘⌫ finds nothing to delete until the new result is there")
        copyInAnotherApp("Not yeni", service)
        await service.waitForPendingCaptures()
        try await settle { !model.isSearching }
        XCTAssertEqual(texts(model), ["Not 5", "Not yeni", "Not 0", "Not 1", "Not 3", "Not 4"])
        XCTAssertEqual(selectedText(model), "Not 3")
        model.stop()
    }

    func testClearingTheSearchShowsTheWholeHistory() async throws {
        let model = ClipboardSearchModel(service: try listFixture(), delay: .zero)
        model.kind = .image
        model.query = "yok"
        try await settle { !model.isSearching }
        XCTAssertTrue(model.items.isEmpty)
        model.clearSearch()
        XCTAssertEqual(model.query, "")
        XCTAssertNil(model.kind)
        XCTAssertFalse(model.isSearching)
        XCTAssertEqual(model.items.count, 6)
        model.stop()
    }

    func testANewQueryOrKindStartsAtTheFirstRowEvenWhenTheHistoryChangesMeanwhile() async throws {
        let service = try listFixture()
        let model = ClipboardSearchModel(service: service, delay: .zero)
        model.selectedIndex = 3
        model.kind = .text
        XCTAssertEqual(model.selectedIndex, 0)

        model.selectedIndex = 3
        let selected = try XCTUnwrap(model.selectedItem)
        model.query = "not"
        service.setPinned(true, selected)
        try await settle { !model.isSearching }
        XCTAssertEqual(model.items.count, 6)
        XCTAssertEqual(model.selectedIndex, 0)
        model.stop()
    }
}
