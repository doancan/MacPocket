import Foundation
import XCTest
@testable import MacPocketCore

final class ShelfFileStatesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func shelfOfFiles(_ count: Int) throws -> ShelfCollection {
        var shelf = ShelfCollection()
        let contents = try (0..<count).map { index -> ShelfContent in
            let url = folder.appendingPathComponent("file \(index).txt")
            try Data("\(index)".utf8).write(to: url)
            return .file(try ShelfFileReference(url: url))
        }
        shelf.insert(contents)
        return shelf
    }

    func testPinningAndAddingResolveOnlyFilesTheShelfHasNotSeen() throws {
        var shelf = try shelfOfFiles(99)
        var states = ShelfFileStates()
        var resolved = 0
        let counting: (ShelfFileReference) -> ShelfFileState = { resolved += 1; return ShelfFileState.read($0) }

        states.update(for: shelf.items, resolve: counting)
        XCTAssertEqual(resolved, 99)

        resolved = 0
        shelf.togglePins(Set(shelf.items.prefix(10).map(\.id)))
        states.update(for: shelf.items, resolve: counting)
        XCTAssertEqual(resolved, 0, "pinning must not resolve any bookmark")

        let added = folder.appendingPathComponent("added.txt")
        try Data("added".utf8).write(to: added)
        shelf.insert([.file(try ShelfFileReference(url: added)), .text("note")])
        states.update(for: shelf.items, resolve: counting)
        XCTAssertEqual(resolved, 1, "only the new file is resolved")
        let newFile = try XCTUnwrap(shelf.items.last { if case .file = $0.content { true } else { false } })
        XCTAssertEqual(states[newFile.id]?.url?.lastPathComponent, "added.txt")
    }

    func testRemovedItemsAreForgottenAndRefreshSeesAMovedFile() throws {
        var shelf = try shelfOfFiles(3)
        var states = ShelfFileStates()
        states.update(for: shelf.items)
        let first = shelf.items[0]
        guard case .file(let file) = first.content else { return XCTFail("Expected a file") }
        try FileManager.default.removeItem(at: file.originalURL)
        states.update(for: shelf.items)
        XCTAssertNotNil(states[first.id]?.url, "a change elsewhere does not resolve known files again")
        states.refresh([first.id], in: shelf.items)
        XCTAssertNil(states[first.id]?.url)

        _ = shelf.remove([first.id])
        states.update(for: shelf.items)
        XCTAssertNil(states[first.id])
    }

    func testStatesResolvedOffTheMainThreadSkipItemsRemovedMeanwhile() throws {
        var shelf = try shelfOfFiles(2)
        let fresh = ShelfFileStates.resolveAll(shelf.items)
        let removed = shelf.items[0].id
        _ = shelf.remove([removed])
        var states = ShelfFileStates()
        states.merge(fresh, items: shelf.items)
        XCTAssertNil(states[removed])
        XCTAssertNotNil(states[shelf.items[0].id]?.url)
    }

    /// The cost each add, remove or pin used to pay on the main thread with a full shelf.
    func testFullShelfResolveTime() throws {
        let shelf = try shelfOfFiles(100)
        measure { _ = ShelfFileStates.resolveAll(shelf.items) }
    }
}
