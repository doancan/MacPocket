import Foundation
import Testing
@testable import MacPocketCore
@testable import MacPocketApp

/// The storage location's operations belong to the service, so they outlive the page that started them. Every
/// test runs against a temporary record, a throwaway preferences domain and a scripted `ditto`; nothing reads or
/// writes the real record, settings or drives.
@MainActor @Suite(.serialized) struct DeveloperStorageServiceTests {
    @Test func aMoveStartedOnOnePageIsSeenAndReportedOnTheNext() async throws {
        let gate = CopyGate()
        let fixture = try StorageServiceFixture(ditto: { _, _ in
            await gate.wait()
            return (1, "ditto stopped")
        })
        defer { fixture.cleanUp() }
        let first = DeveloperStorageLocationModel(service: fixture.service)
        #expect(fixture.service.startMove(fixture.plan(), to: fixture.volume))
        await gate.waitUntilEntered()

        // The page was left and opened again: a new model reads the running move from the service.
        _ = first
        let second = DeveloperStorageLocationModel(service: fixture.service)
        #expect(second.isBusy)
        #expect(second.activity == .moving(.xcodeArchives))
        #expect(!fixture.service.startMove(fixture.plan(), to: fixture.volume), "a second move is refused while one runs")

        gate.open()
        await fixture.service.waitForOperation()
        #expect(!second.isBusy)
        let notice = try #require(second.notice)
        #expect(notice.tone == .warning)
        #expect(notice.text.contains("ditto stopped"))
    }
}

extension DeveloperStorageServiceTests {
    /// Stop discards the copy under way and leaves every setting and the record as they were.
    @Test func stoppingAMoveShowsProgressThenLeavesNothingBehind() async throws {
        let gate = CopyGate()
        let reads = ReadCounter()
        let fixture = try StorageServiceFixture(ditto: { _, _ in
            gate.enter()
            try? await Task.sleep(for: .seconds(60))
            return (1, "İşlem durduruldu.")
        }, progressFreeSpace: { _ in reads.next() == 0 ? 1_000_000 : 1_000_000 - 400 })
        defer { fixture.cleanUp() }
        #expect(fixture.service.startMove(fixture.plan([.xcodeArchives, .ollamaModels], bytes: 1_000), to: fixture.volume))
        await gate.waitUntilEntered()
        let deadline = ContinuousClock.now + .seconds(10)
        while fixture.service.copyProgress?.copiedBytes != 400, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(fixture.service.copyProgress == .init(tool: .xcodeArchives, copiedBytes: 400, totalBytes: 1_000))

        fixture.service.stopMove()
        #expect(fixture.service.isStopping)
        await fixture.service.waitForOperation()
        let stopped = DeveloperStorageEngineError.stopped.localizedDescription
        #expect(fixture.service.lastResult?.events.map(\.outcome) == [.skipped(stopped), .skipped(stopped)])
        #expect(fixture.service.operation == nil)
        #expect(!fixture.service.isStopping)
        #expect(fixture.service.copyProgress == nil)
        #expect(try fixture.store.load() == nil)
        #expect(try await fixture.settings.read(.xcodeArchives) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.volume.url.path).isEmpty)
    }
}

private final class ReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { defer { value += 1 }; return value } }
}

/// A `ditto` that waits until the test lets it finish.
private final class CopyGate: @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var opened = false
    private var entered = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var enteredWaiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        await withCheckedContinuation { continuation in
            let resume = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
                entered = true
                let waiting = enteredWaiters
                enteredWaiters = []
                if opened { return waiting + [continuation] }
                waiters.append(continuation)
                return waiting
            }
            resume.forEach { $0.resume() }
        }
    }

    /// Marks the command as started without waiting for `open()`.
    func enter() {
        let resume = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            entered = true
            defer { enteredWaiters = [] }
            return enteredWaiters
        }
        resume.forEach { $0.resume() }
    }

    func waitUntilEntered() async {
        await withCheckedContinuation { continuation in
            let now = lock.withLock { () -> Bool in
                if entered { return true }
                enteredWaiters.append(continuation)
                return false
            }
            if now { continuation.resume() }
        }
    }

    func open() {
        let resume = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            opened = true
            defer { waiters = [] }
            return waiters
        }
        resume.forEach { $0.resume() }
    }
}

/// A service over a temporary record and volume. Xcode's archive setting lives in a throwaway preferences domain.
@MainActor
private struct StorageServiceFixture {
    let root: URL
    let domain: String
    let volume: SystemDataExternalVolumes.Volume
    let source: String
    let settings: DeveloperSettings
    let store: DeveloperStorageRecordStore
    let service: DeveloperStorageService

    init(ditto: @escaping DeveloperStorageMover.CommandRunner,
         freeSpace: @escaping DeveloperStorageEngine.FreeSpaceReader = { _ in 1_000_000_000_000 },
         progressFreeSpace: @escaping DeveloperStorageEngine.FreeSpaceReader = { _ in 1_000_000_000_000 }) throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        root = base.appending(path: "dev-storage-service-\(UUID().uuidString)", directoryHint: .isDirectory)
        let volumeRoot = root.appending(path: "Volumes/Work Drive")
        try FileManager.default.createDirectory(at: volumeRoot, withIntermediateDirectories: true)
        source = root.appending(path: "home/Archives").path
        try FileManager.default.createDirectory(atPath: source + "/a", withIntermediateDirectories: true)
        try Data("archive".utf8).write(to: URL(fileURLWithPath: source + "/a/one.txt"))
        let domain = "com.doancan.MacPocket.tests.devstorage.\(UUID().uuidString)"
        self.domain = domain
        let home = root.appending(path: "home")
        settings = DeveloperSettings(
            preferences: PreferenceSettingStore { _ in domain },
            goEnvironment: GoEnvironmentSettingStore(run: { _, _ in (1, "no go") }, executable: { nil }),
            npmrc: NpmrcSettingStore(url: home.appending(path: ".npmrc")),
            environment: EnvironmentSettingStore(shellFile: home.appending(path: ".zshenv"),
                                                 loginJob: home.appending(path: "Library/LaunchAgents/job.plist"), label: "job",
                                                 run: { _, _ in (0, "") }))
        store = DeveloperStorageRecordStore(url: root.appending(path: "support/developer-storage.json"))
        let volumePath = volumeRoot.path
        let engine = DeveloperStorageEngine(store: store,
                                            history: DeveloperStorageHistoryStore(url: root.appending(path: "support/history.json")),
                                            settings: settings, mover: DeveloperStorageMover(run: ditto),
                                            volumeUUID: { path in path == volumePath || path.hasPrefix(volumePath + "/") ? "VOL-UUID" : "INTERNAL" },
                                            runningProcesses: { _ in [] }, freeSpace: freeSpace, makeWritable: { _, _ in (0, "") },
                                            removalMode: { _ in .deletePermanently })
        volume = SystemDataExternalVolumes.Volume(url: volumeRoot, isLocal: true, isInternal: false, isReadOnly: false,
                                                  isRootFileSystem: false, isTimeMachineDestination: false, uuid: "VOL-UUID",
                                                  name: "Work Drive", availableBytes: 1_000_000_000_000)
        let mounted = volume
        service = DeveloperStorageService(engine: engine, mountedVolumes: { [mounted] }, measureWriteSpeed: { _ in nil },
                                          freeSpace: progressFreeSpace)
    }

    func plan(_ tools: [DeveloperStorageTool] = [.xcodeArchives], bytes: Int64 = 0) -> DeveloperStorageMovePlan {
        let items = tools.map { tool in
            DeveloperStorageMoveItem(tool: tool, mode: .copy, source: source,
                                     destination: DeveloperStorageVolumes.destination(for: tool, mountPath: volume.url.path), bytes: bytes,
                                     originalValue: nil)
        }
        return DeveloperStorageMovePlan(items: items, skipped: [:], bytesToCopy: 0, slowDriveWarnings: [])
    }

    func cleanUp() {
        let name = domain as CFString
        for key in (CFPreferencesCopyKeyList(name, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]) ?? [] {
            CFPreferencesSetAppValue(key as CFString, nil, name)
        }
        CFPreferencesAppSynchronize(name)
        try? FileManager.default.removeItem(at: FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Preferences/\(domain).plist"))
        try? FileManager.default.removeItem(at: root)
    }
}
