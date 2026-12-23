import Synchronization
import XCTest
@testable import MacPocketCore

final class BlockingWorkQueueTests: XCTestCase {
    /// A write to a monitor starts on the main actor, and a quit then queues the value to put back: the write must
    /// already hold its place in the queue, or it lands last and the monitor stays dimmed.
    @MainActor
    func testWorkTakesItsPlaceInTheQueueBeforeTheCallerIsSuspended() async {
        let queue = DispatchQueue(label: "test.order")
        for _ in 0..<500 {
            let order = Mutex<[Int]>([])
            var started = false
            let write = Task { started = true; await BlockingWork.run(on: queue) { order.withLock { $0.append(1) } } }
            while !started { await Task.yield() }
            queue.async { order.withLock { $0.append(2) } }
            await write.value
            queue.sync {}
            guard order.withLock({ $0 }) == [1, 2] else { return XCTFail("the later work ran first") }
        }
    }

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
