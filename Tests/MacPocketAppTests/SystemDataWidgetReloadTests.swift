import Foundation
import MacPocketCore
import MacPocketShared
import MacPocketTestSupport
import XCTest
@testable import MacPocketApp

/// A scan or a cleanup changes the numbers the widget shows; the widget is told to redraw right away rather than
/// at its next half-hourly refresh.
@MainActor
final class SystemDataWidgetReloadTests: XCTestCase {
    private let summary = SystemDataSummary(date: Date(timeIntervalSince1970: 1_800_000_000), systemDataBytes: 41_000_000_000,
                                            safeBytes: 6_000_000_000, freeBytes: 167_000_000_000, purgeableBytes: 0)

    func testWritingTheWidgetsCopyReloadsTheWidgetOnce() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "widget-reload-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "system-data-summary.json")
        var reloaded: [String] = []
        summary.publish(to: temporaryDefaults(), file: file) { reloaded.append($0) }
        XCTAssertEqual(reloaded, [SystemDataSummary.widgetKind])
        XCTAssertEqual(SystemDataSummary.load(fromFile: file), summary)
    }

    func testWithoutTheWidgetsCopyNothingIsReloaded() {
        var reloaded: [String] = []
        let defaults = temporaryDefaults()
        summary.publish(to: defaults, file: nil) { reloaded.append($0) }
        XCTAssertEqual(reloaded, [])
        XCTAssertEqual(SystemDataSummary.load(from: defaults), summary)
    }
}
