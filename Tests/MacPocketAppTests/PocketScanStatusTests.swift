import AppKit
import SwiftUI
import XCTest
@testable import MacPocketApp
import MacPocketUI

/// The shared scan row and empty state at the content width of a 960 pt window (about 690 pt).
@MainActor
final class PocketScanStatusTests: XCTestCase {
    private static let contentWidth: CGFloat = 690

    private func fittingHeight<Content: View>(_ content: Content) -> CGFloat {
        let host = NSHostingView(rootView: content.frame(width: Self.contentWidth))
        host.frame = NSRect(x: 0, y: 0, width: Self.contentWidth, height: 600)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    func testTheScanRowStaysOneLineWithTheLongestCounters() {
        let long = String(repeating: "Library/Developer/CoreSimulator/Devices/", count: 6)
        let height = fittingHeight(PocketScanStatus(title: "Aşama 2/5 · Simülatörler", counters: "Aşama 2/5 · 123.456 dosya tarandı · 48 kalem",
                                                    current: long, fraction: 0.4) {})
        XCTAssertLessThan(height, 64, "the row wraps instead of staying compact")
    }

    func testTheEmptyStateIsPinnedToTheTopNotCentred() {
        let height = fittingHeight(PocketEmptyState(title: "Hangi konum haritalansın?", systemImage: "square.grid.3x3.square") {
            Button("Klasör Seç…") {}
        })
        XCTAssertLessThan(height, 400, "the state should size to its content, leaving the rest of the page below it")
    }
}
