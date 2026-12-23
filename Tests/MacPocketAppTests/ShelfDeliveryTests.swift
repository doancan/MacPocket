import Foundation
import XCTest
import MacPocketCore
@testable import MacPocketApp

/// Files MacPocket stored for the shelf (a pasted image, a promised file) and which of them may be deleted again.
final class ShelfDeliveryTests: XCTestCase {
    /// The support folder can be a link to another disk; the shelf keeps a file under its real path.
    func testAFileOnTheShelfIsNotUnusedWhenItsFolderIsReachedThroughALink() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let real = root.appendingPathComponent("real", isDirectory: true), link = root.appendingPathComponent("link", isDirectory: true)
        try files.createDirectory(at: real, withIntermediateDirectories: true)
        try files.createSymbolicLink(at: link, withDestinationURL: real)
        let kept = link.appendingPathComponent("Pano Görseli.png"), refused = link.appendingPathComponent("fazla.png")
        for url in [kept, refused] { try Data("x".utf8).write(to: url) }

        let item = ShelfItem(content: .file(try ShelfFileReference(url: kept)))
        XCTAssertEqual(ShelfService.unused([kept, refused], by: [item]), [refused])
    }
}
