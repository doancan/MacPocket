import XCTest
@testable import MacPocketCore

final class BlockingWorkQueueTests: XCTestCase {
    func testWorkRunsOnTheGivenQueueNotTheCaller() async {
        let queue = DispatchQueue(label: "test.blocking.queue")
        let key = DispatchSpecificKey<Bool>()
        queue.setSpecific(key: key, value: true)
        let onQueue = await BlockingWork.run(on: queue) { DispatchQueue.getSpecific(key: key) == true }
        XCTAssertTrue(onQueue)
    }

    /// The display channel's I2C transactions must never overlap.
    func testWorkOnOneQueueNeverOverlaps() async {
        let queue = DispatchQueue(label: "test.blocking.serial")
        let state = OverlapState()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    await BlockingWork.run(on: queue) {
                        state.enter()
                        usleep(5_000)
                        state.leave()
                    }
                }
            }
        }
        XCTAssertEqual(state.maximumConcurrent, 1)
    }

    /// Many blocking waits must leave the cooperative pool free: a plain task still runs while they sleep.
    func testBlockedQueuesDoNotStarveTheCooperativePool() async {
        let waits = ProcessInfo.processInfo.activeProcessorCount * 4
        let queues = (0..<waits).map { DispatchQueue(label: "test.blocking.wait.\($0)") }
        let blockers = Task {
            await withTaskGroup(of: Void.self) { group in
                for queue in queues { group.addTask { await BlockingWork.run(on: queue) { usleep(400_000) } } }
            }
        }
        try? await Task.sleep(for: .milliseconds(50))
        let start = ContinuousClock.now
        await Task.yield()
        let elapsed = ContinuousClock.now - start
        XCTAssertLessThan(elapsed, .milliseconds(200))
        await blockers.value
    }
}

private final class OverlapState: @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var current = 0
    private var peak = 0
    var maximumConcurrent: Int { lock.withLock { peak } }
    func enter() { lock.withLock { current += 1; peak = max(peak, current) } }
    func leave() { lock.withLock { current -= 1 } }
}
