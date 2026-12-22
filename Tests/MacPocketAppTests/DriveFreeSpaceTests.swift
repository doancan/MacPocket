import MacPocketUI
import XCTest
import MacPocketCore
import SwiftUI
@testable import MacPocketApp

final class DriveFreeSpaceTests: XCTestCase {
    /// 12% free right now, 25% once macOS clears purgeable space: Finder says 25% free, and so does the health ring.
    func testTheCleanerHintFollowsTheSameFreeSpaceAsTheHealthLevel() {
        let capacity = VolumeCapacity(name: "Macintosh HD", totalBytes: 100_000, availableBytes: 12_000, importantAvailableBytes: 25_000)
        XCTAssertEqual(SystemHealth.diskLevel(availableBytes: capacity.importantAvailableBytes, totalBytes: capacity.totalBytes), .normal)
        XCTAssertFalse(capacity.suggestsCleaning, "a green bar must not come with a 'make room' hint")
    }

    func testAFullDiskSuggestsTheCleaner() {
        let capacity = VolumeCapacity(name: "Macintosh HD", totalBytes: 100_000, availableBytes: 4_000, importantAvailableBytes: 8_000)
        XCTAssertNotEqual(SystemHealth.diskLevel(availableBytes: capacity.importantAvailableBytes, totalBytes: capacity.totalBytes), .normal)
        XCTAssertTrue(capacity.suggestsCleaning)
    }
}

/// The drive card's capacity row with purgeable space, light and dark. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class DriveFreeSpaceRenderTests: XCTestCase {
    func testCapacityRowRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let roomy = VolumeCapacity(name: "Macintosh HD", totalBytes: 494_000_000_000, availableBytes: 41_800_000_000,
                                   importantAvailableBytes: 54_700_000_000)
        let tight = VolumeCapacity(name: "Work", totalBytes: 1_000_000_000_000, availableBytes: 20_000_000_000,
                                   importantAvailableBytes: 60_000_000_000)
        try PageRenderHarness.render(VStack(alignment: .leading, spacing: PocketSpacing.l) {
            VolumeCapacityRow(volume: .init(path: "/", capacity: roomy), showName: false)
            VolumeCapacityRow(volume: .init(path: "/Volumes/Work", capacity: tight), showName: true)
        }
        .frame(width: 380)
        .pocketCard()
        .padding(PocketSpacing.xl), name: "drive-free-space", into: directory,
        variants: [PageRenderHarness.Variant(name: "light", width: 480, height: 200, dark: false),
                   PageRenderHarness.Variant(name: "dark", width: 480, height: 200, dark: true)])
    }
}
