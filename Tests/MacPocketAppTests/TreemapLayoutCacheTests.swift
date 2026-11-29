import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

@MainActor
final class TreemapLayoutCacheTests: XCTestCase {
    private func scannedTree() async throws -> SpaceLensNode {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocket-treemap-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Docs"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try Data(repeating: 1, count: 300_000).write(to: root.appendingPathComponent("Docs/a.pdf"))
        try Data(repeating: 2, count: 200_000).write(to: root.appendingPathComponent("b.png"))
        let control = StorageScanControl(maximumDuration: 30, maximumEntries: 10_000)
        return try await SpaceLensScanner().scan(root, control: control).root
    }

    func testTheLayoutIsComputedOnceForTheSameFolderAndSize() async throws {
        let tree = try await scannedTree()
        let cache = TreemapLayoutCache()
        let size = CGSize(width: 600, height: 400)
        let first = cache.tiles(for: tree, in: size)
        _ = cache.tiles(for: tree, in: size)
        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(cache.layoutCount, 1)
    }

    func testAResizeOrAChangedFolderLaysOutAgain() async throws {
        let tree = try await scannedTree()
        let cache = TreemapLayoutCache()
        _ = cache.tiles(for: tree, in: CGSize(width: 600, height: 400))
        _ = cache.tiles(for: tree, in: CGSize(width: 601, height: 400))
        XCTAssertEqual(cache.layoutCount, 2)
        _ = cache.tiles(for: tree.removing([tree.children?.first?.path ?? ""]), in: CGSize(width: 601, height: 400))
        XCTAssertEqual(cache.layoutCount, 3)
    }

    func testLightFillsGetDarkTextAndADeepFillKeepsWhite() {
        for kind in [SpaceLensKind.image, .document, .audio, .code] {
            XCTAssertEqual(TreemapLabelStyle.forFill(kind.fillHex), .dark, "\(kind)")
        }
        XCTAssertEqual(TreemapLabelStyle.forFill(0x1C2A6B), .light)
    }

    func testTheListNarrowsOnASmallWindowAndStopsAtItsMaximum() {
        // About 690 pt of content in a 960 pt window.
        XCTAssertEqual(AreaMapLayout.listWidth(in: 690), 260)
        XCTAssertEqual(AreaMapLayout.listWidth(in: 900), 306)
        XCTAssertEqual(AreaMapLayout.listWidth(in: 1_600), 340)
    }

    func testTheTooltipStaysInsideTheMapAtEveryEdge() {
        let bounds = CGSize(width: 400, height: 300)
        let tooltip = CGSize(width: 240, height: 90)
        for pointer in [CGPoint(x: 5, y: 5), CGPoint(x: 395, y: 5), CGPoint(x: 5, y: 295), CGPoint(x: 395, y: 295), CGPoint(x: 200, y: 150)] {
            let origin = TreemapTooltipPlacement.origin(pointer: pointer, tooltip: tooltip, in: bounds)
            XCTAssertGreaterThanOrEqual(origin.width, 0)
            XCTAssertGreaterThanOrEqual(origin.height, 0)
            XCTAssertLessThanOrEqual(origin.width + tooltip.width, bounds.width)
            XCTAssertLessThanOrEqual(origin.height + tooltip.height, bounds.height)
        }
    }
}
