import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
import MacPocketTestSupport

@MainActor
final class BluetoothBatteryServiceTests: XCTestCase {
    /// Holds the first two registry reads until the test lets them finish; any later read answers at once, so a
    /// read that should not have started shows up in `calls` instead of hanging the test.
    @MainActor private final class RegistryGate {
        private(set) var calls = 0
        private var held: [CheckedContinuation<[String: RegistryBattery], Never>] = []
        private var arrival: CheckedContinuation<Void, Never>?

        func read() async -> [String: RegistryBattery] {
            calls += 1
            guard calls <= 2 else { return [:] }
            arrival?.resume()
            arrival = nil
            return await withCheckedContinuation { held.append($0) }
        }

        func waitForCalls(_ count: Int) async {
            while calls < count { await withCheckedContinuation { arrival = $0 } }
        }

        func finishRead(_ index: Int, with levels: [String: RegistryBattery]) {
            held[index].resume(returning: levels)
        }
    }

    /// Counts the ends of `refresh` calls so a test can wait for the one it expects.
    @MainActor private final class RefreshEnds {
        private(set) var count = 0
        private var waiter: CheckedContinuation<Void, Never>?

        func record() {
            count += 1
            waiter?.resume()
            waiter = nil
        }

        func wait(for total: Int) async {
            while count < total { await withCheckedContinuation { waiter = $0 } }
        }
    }

    private func makeService(_ gate: RegistryGate, _ ends: RefreshEnds) -> BluetoothBatteryService {
        let service = BluetoothBatteryService(defaults: temporaryDefaults(), sources: .init(
            registry: { await gate.read() }, profiler: { nil }, logitech: { .none }))
        service.onRefreshFinished = { ends.record() }
        // An early failure must not leave the refresh timer running.
        addTeardownBlock { @MainActor in service.stopForModule() }
        return service
    }

    /// Read A starts, the module is turned off and on, read B starts: A and B are both held at the registry.
    private func startReadAThenRestartIntoReadB(_ service: BluetoothBatteryService, _ gate: RegistryGate) async {
        service.start()
        await gate.waitForCalls(1)
        service.stopForModule()
        service.start()
        await gate.waitForCalls(2)
    }

    func testOlderReadFinishingDoesNotClearTheNewerReadsLoadingFlag() async {
        let gate = RegistryGate()
        let ends = RefreshEnds()
        let service = makeService(gate, ends)
        await startReadAThenRestartIntoReadB(service, gate)

        gate.finishRead(0, with: [:])
        await ends.wait(for: 1)
        XCTAssertTrue(service.loading, "read B is still running")

        // With read B running, another request waits for it instead of starting a third read.
        await service.refresh()
        XCTAssertEqual(gate.calls, 2)

        gate.finishRead(1, with: [:])
        await ends.wait(for: 3)
        XCTAssertFalse(service.loading)
    }

    func testOlderReadDoesNotStartTheRequestQueuedForTheNewerRead() async {
        let gate = RegistryGate()
        let ends = RefreshEnds()
        let service = makeService(gate, ends)
        await startReadAThenRestartIntoReadB(service, gate)
        await service.refresh(forceProfile: true)

        gate.finishRead(0, with: [:])
        await ends.wait(for: 2)
        XCTAssertEqual(gate.calls, 2, "only read B is running")

        gate.finishRead(1, with: [:])
        await ends.wait(for: 3)
        XCTAssertEqual(gate.calls, 3, "the queued request runs after read B")
    }
}
