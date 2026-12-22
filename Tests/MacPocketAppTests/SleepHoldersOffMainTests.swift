import Synchronization
import XCTest
import MacPocketCore
@testable import MacPocketApp

private let fixtureHolder = SleepHolder(pid: 42, name: "Fixture", preventsDisplaySleep: false, reason: nil)

/// The sleep assertions come from a synchronous round trip to powerd, so a refresh must not wait for it on the main thread.
@MainActor
final class SleepHoldersOffMainTests: XCTestCase {
    private func model(readSleepHolders: @escaping @Sendable () -> [SleepHolder]) throws -> PocketModel {
        let snapshot = SiteScreenshotTests.snapshot(step: 1)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sleep-holders-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return PocketModel(startMonitoring: false, readSystemSnapshot: { snapshot }, readSleepHolders: readSleepHolders,
                           historyStore: PowerHistoryStore(url: url))
    }

    func testRefreshReadsSleepHoldersOffTheMainThread() async throws {
        let readOnMain = Mutex<[Bool]>([])
        let model = try model(readSleepHolders: {
            readOnMain.withLock { $0.append(Thread.isMainThread) }
            return [fixtureHolder]
        })
        await model.refresh(includeProcesses: false)
        XCTAssertEqual(readOnMain.withLock { $0 }, [false], "one read per refresh, none of them on the main thread")
        XCTAssertEqual(model.sleepHolders, [fixtureHolder], "the holders of the same tick are shown")
    }
}
