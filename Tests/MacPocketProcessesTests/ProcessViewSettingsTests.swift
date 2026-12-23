import AppKit
@testable import MacPocketCore
import MacPocketTestSupport
import SwiftUI
import XCTest
@testable import MacPocketProcesses

/// Task Manager's columns are part of the settings, so a page that is open follows an import and a reset.
@MainActor
final class ProcessViewSettingsTests: XCTestCase {
    private static let policy = SettingsTransferPolicy(localStateKeys: [], validators: [:])

    func testAnOpenTaskManagerFollowsAnImportAndAReset() async throws {
        let store = temporaryDefaultsStore()
        let page = ProcessesView(model: FixedProcesses(), state: ProcessListState(), focusSearch: .constant(false), forgottenGuard: nil,
                                 finishWatcher: ProcessFinishWatcher(allowed: { false }, post: { _, _, _ in }))
            .defaultAppStorage(store.defaults)
            .transaction { $0.disablesAnimations = true }
        let host = NSHostingView(rootView: page)
        host.frame = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let withDefaults = try await columns(of: host) { $0.count == 8 }

        let file = #"{"format":"MacPocket.settings","version":1,"values":{"manager.showUser":false,"manager.showThreads":false}}"#
        try SettingsTransfer.importAndApply(Data(file.utf8), to: store.defaults, domain: store.suiteName, policy: Self.policy)
        let imported = try await columns(of: host) { $0.count == 6 }
        XCTAssertEqual(withDefaults.count - imported.count, 2, "the two columns are gone: \(imported)")

        SettingsTransfer.reset(store.defaults, domain: store.suiteName, policy: Self.policy)
        let reset = try await columns(of: host) { $0 == withDefaults }
        XCTAssertEqual(reset, withDefaults, "the columns are back")
    }

    /// The titles of the visible columns, once they are as expected or two seconds have passed.
    private func columns(of host: NSView, until expected: ([String]) -> Bool) async throws -> [String] {
        func table(in view: NSView) -> NSTableView? {
            (view as? NSTableView) ?? view.subviews.lazy.compactMap { table(in: $0) }.first
        }
        var titles: [String] = []
        for _ in 0..<50 {
            host.layoutSubtreeIfNeeded()
            titles = try XCTUnwrap(table(in: host)).tableColumns.filter { !$0.isHidden }.map(\.title)
            if expected(titles) { return titles }
            try await Task.sleep(for: .milliseconds(40))
        }
        return titles
    }
}

/// Two processes that never change.
@MainActor
private final class FixedProcesses: ProcessListSource {
    let system: SystemSnapshot? = nil
    let processes = [Int32(501), 502].map { pid in
        ProcessEntry(pid: pid, name: "worker-\(pid)", user: "example", state: "S", cpuPercent: 5, cpuSampleAvailable: true,
                     residentBytes: 50_000_000, memorySampleAvailable: true, threadCount: 7, parentPID: 1, command: "/usr/bin/worker",
                     identity: ProcessIdentity(pid: pid, startSeconds: 1, startMicroseconds: 0, effectiveUserID: getuid(), realUserID: getuid(), executablePath: "/usr/bin/worker"),
                     canTerminate: true)
    }
    let otherUserProcesses: [ProcessEntry] = []
    let unattributedCPUPercent: Double? = nil
    let appPIDs: Set<Int32> = []
    let paused = false
    let error: String? = nil
    let lastUpdate: Date? = Date(timeIntervalSinceReferenceDate: 0)
    let unreadableCount = 0
    let terminatingPID: Int32? = nil
    func refresh(includeProcesses: Bool?) async {}
    func terminate(_ entry: ProcessEntry, force: Bool) async -> String? { nil }
    func isKeepingAwake(until identity: ProcessIdentity) -> Bool { false }
    func keepAwakeUntilExit(of entry: ProcessEntry) async -> KeepAwakeUntilExitOutcome { .failed }
    func stopKeepAwake() async {}
}
