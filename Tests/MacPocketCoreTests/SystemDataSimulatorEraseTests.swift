import Foundation
import Testing
@testable import MacPocketCore

/// `simctl erase` refuses a device that is booted ("Unable to erase contents and settings in current state:
/// Booted"). The state is read when the command is about to run, not from the scan: a saved report can be a
/// day old and a headless simulator keeps running without the Simulator app.
@Suite struct SystemDataSimulatorEraseTests {
    private let erase = SystemDataCommand("/usr/bin/xcrun", ["simctl", "erase", "all"])

    private func item(_ command: SystemDataCommand) -> SystemDataItem {
        SystemDataItem(id: "simulator.devices", group: .simulators, title: "Sim", detail: "", safety: .review, regeneration: .doesNotReturn,
                       paths: [], sizeBytes: 1, action: .run(command))
    }

    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func add() { lock.withLock { value += 1 } }
        var count: Int { lock.withLock { value } }
    }

    @Test func eraseIsNotRunWhileASimulatorIsBooted() async {
        let calls = Calls()
        let remover = SystemDataRemover(runCommand: { _, _ in calls.add(); return (0, "") }, bootedSimulatorCount: { 2 })
        let outcome = await remover.remove([item(erase)], mode: .deletePermanently, administratorPrompt: "x").first
        #expect(calls.count == 0, "the command must not run, so nothing is half-erased")
        #expect(outcome?.succeeded == false)
        #expect(outcome?.error == SystemDataRemovalError.simulatorsRunning.localizedDescription)
        #expect(outcome?.error?.contains("CoreSimulator") == false, "the person reads our sentence, not the tool's")
    }

    @Test func eraseRunsWhenNothingIsBooted() async {
        let calls = Calls()
        let remover = SystemDataRemover(runCommand: { _, _ in calls.add(); return (0, "") }, bootedSimulatorCount: { 0 })
        let outcome = await remover.remove([item(erase)], mode: .deletePermanently, administratorPrompt: "x").first
        #expect(calls.count == 1 && outcome?.succeeded == true)
    }

    @Test func eraseStillRunsWhenSimctlCannotAnswer() async {
        let calls = Calls()
        let remover = SystemDataRemover(runCommand: { _, _ in calls.add(); return (0, "") }, bootedSimulatorCount: { nil })
        _ = await remover.remove([item(erase)], mode: .deletePermanently, administratorPrompt: "x")
        #expect(calls.count == 1, "no answer is not a reason to refuse; the tool's own error still reaches the person")
    }

    @Test func otherCommandsDoNotAskAboutSimulators() async {
        let calls = Calls()
        let remover = SystemDataRemover(runCommand: { _, _ in calls.add(); return (0, "") }, bootedSimulatorCount: { 3 })
        let other = SystemDataCommand("/usr/bin/xcrun", ["simctl", "delete", "unavailable"])
        let outcome = await remover.remove([item(other)], mode: .deletePermanently, administratorPrompt: "x").first
        #expect(calls.count == 1 && outcome?.succeeded == true)
    }
}
