import AppKit
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// The popover pages' own reads (Wi-Fi, disk activity) run only while the page is on screen: the status item
/// drops the popover's content controller when it closes, and that must end them.
@MainActor
final class MenuBarDetailSamplingTests: XCTestCase {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func increment() { lock.withLock { value += 1 } }
    }

    func testDiskSamplingStopsWhenThePopoverCloses() async throws {
        let reads = Counter()
        var readers = MenuBarDetailReaders()
        readers.diskActivity = { _ in reads.increment(); return ProcessDiskActivity(measured: true, rates: [:]) }
        try await assertReadsStop(.disk, readers: readers, reads: reads, interval: 1)
    }

    func testWiFiReadsStopWhenThePopoverCloses() async throws {
        let reads = Counter()
        var readers = MenuBarDetailReaders()
        readers.wifiLink = { reads.increment(); return nil }
        try await assertReadsStop(.network, readers: readers, reads: reads, interval: WiFiModel.interval / .seconds(1))
    }

    private func assertReadsStop(_ module: MenuBarModule, readers: MenuBarDetailReaders, reads: Counter,
                                 interval: Double) async throws {
        let refresh = UserDefaults.standard.object(forKey: RefreshInterval.key)
        addTeardownBlock {
            if let refresh { UserDefaults.standard.set(refresh, forKey: RefreshInterval.key) }
            else { UserDefaults.standard.removeObject(forKey: RefreshInterval.key) }
        }
        let snapshot = SiteScreenshotTests.snapshot(step: 1)
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false,
                                readSystemSnapshot: { snapshot },
                                readProcessSnapshot: { ProcessSnapshot(capturedAt: snapshot.capturedAt, processes: [], listedProcessCount: 0,
                                                                       unreadableProcessCount: 0) },
                                readSleepHolders: { [] },
                                historyStore: PowerHistoryStore(url: FileManager.default.temporaryDirectory
                                    .appendingPathComponent("detail-sampling-\(UUID().uuidString).json")))
        model.suppressResourceAlerts = true
        model.refreshSeconds = 1
        model.system = snapshot
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: PocketMenuBarView.width, height: 700), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: PocketMenuBarView(model: model, history: MenuBarHistory.shared,
                                                                                       content: .module(module))
            .environment(\.menuBarDetailReaders, readers))
        try await Task.sleep(for: .seconds(interval * 1.6))
        XCTAssertGreaterThanOrEqual(reads.count, 2, "the page reads repeatedly while it is shown")
        // What StatusItemPopoverPresenter.popoverDidClose does.
        window.contentViewController = nil
        try await Task.sleep(for: .milliseconds(200))
        let atClose = reads.count
        try await Task.sleep(for: .seconds(interval * 1.6))
        XCTAssertEqual(reads.count, atClose, "nothing is read after the popover closed")
        window.close()
    }
}
