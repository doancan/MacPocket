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

    private func makeService(_ gate: RegistryGate) -> BluetoothBatteryService {
        BluetoothBatteryService(defaults: temporaryDefaults(), sources: .init(
            registry: { await gate.read() }, profiler: { nil }, logitech: { .none }))
    }

    /// The reader work was resumed on the main actor ahead of this call, so one yield lets it run to its end.
    private func letResumedReadsRun() async {
        for _ in 0..<3 { await Task.yield() }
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
        let service = makeService(gate)
        await startReadAThenRestartIntoReadB(service, gate)

        gate.finishRead(0, with: [:])
        await letResumedReadsRun()
        XCTAssertTrue(service.loading, "read B is still running")

        // With read B running, another request waits for it instead of starting a third read.
        await service.refresh()
        XCTAssertEqual(gate.calls, 2)

        gate.finishRead(1, with: [:])
        await letResumedReadsRun()
        XCTAssertFalse(service.loading)
        service.stopForModule()
    }

    func testOlderReadDoesNotStartTheRequestQueuedForTheNewerRead() async {
        let gate = RegistryGate()
        let service = makeService(gate)
        await startReadAThenRestartIntoReadB(service, gate)
        await service.refresh(forceProfile: true)

        gate.finishRead(0, with: [:])
        await letResumedReadsRun()
        XCTAssertEqual(gate.calls, 2, "only read B is running")

        gate.finishRead(1, with: [:])
        await letResumedReadsRun()
        XCTAssertEqual(gate.calls, 3, "the queued request runs after read B")
        service.stopForModule()
    }
}
