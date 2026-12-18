import XCTest
@testable import MacPocketCore
@testable import MacPocketApp

@MainActor private final class UninstallProcessFixture: UninstallProcessManaging {
    var processes: [UninstallRunningProcess] = []
    var calls: [(Int32, Bool)] = []
    var ignoresQuit = false
    var inspectCount = 0
    var relaunchOnInspection: Int?
    var relaunched: UninstallRunningProcess?
    var afterQuit: (() throws -> Void)?
    func inspect(_ application: InstalledApplication, validateBundle: Bool) async throws -> [UninstallRunningProcess] {
        inspectCount += 1
        if let threshold = relaunchOnInspection, inspectCount >= threshold, let relaunched { return [relaunched] }
        return processes
    }
    func quit(_ process: UninstallRunningProcess, application: InstalledApplication, force: Bool) async throws {
        try Task.checkCancellation()
        calls.append((process.pid, force))
        if force || !ignoresQuit { processes.removeAll { $0.pid == process.pid }; try afterQuit?() }
    }
}
private actor UninstallTrashFixture {
    var requests: [FileTrashRequest] = []
    func record(_ values: [FileTrashRequest]) -> [FileTrashResult] {
        requests += values
        return values.map { .init(source: $0.url, trashURL: $0.url.appendingPathExtension("owned-trash"), error: nil) }
    }
    func paths() -> [String] { requests.map { $0.url.path } }
}

@MainActor final class UninstallPreparationTests: XCTestCase {
    private func fixture() async throws -> UninstallPlan {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/uninstall-improvements/unit-" + UUID().uuidString).resolvingSymlinksInPath()
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Example.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": "org.example.UninstallFixture", "CFBundleName": "Example"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        let prefs = root.appendingPathComponent("Library/Preferences/org.example.UninstallFixture.plist")
        try FileManager.default.createDirectory(at: prefs.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("before quit".utf8).write(to: prefs)
        let apps = try await ApplicationInventory().scan(roots: [root])
        return try UninstallPlanner.plan(XCTUnwrap(apps.first), home: root, systemLibrary: nil)
    }
    private func process(_ pid: Int32, main: Bool, birth: UInt64 = 1, canStop: Bool = true) -> UninstallRunningProcess {
        let identity = ProcessIdentity(pid: pid, startSeconds: birth, startMicroseconds: 0, effectiveUserID: 501, realUserID: 501,
                                       executablePath: "/Applications/Example.app/Contents/MacOS/Example")
        let entry = ProcessEntry(pid: pid, name: "Fixture", user: "fixture", state: "running", cpuPercent: 0, cpuSampleAvailable: false,
                                 residentBytes: 0, memorySampleAvailable: false, threadCount: nil, parentPID: 1,
                                 command: identity.executablePath, identity: identity, canTerminate: canStop)
        return .init(pid: pid, name: main ? "Example" : "Helper", entry: entry, isMainApplication: main)
    }
    private func model(_ plan: UninstallPlan, _ service: UninstallProcessFixture) -> UninstallPreparationModel {
        .init(application: plan.application, service: service, grace: .milliseconds(15), interval: .milliseconds(2))
    }
    func testInspectDoesNotQuitAndNormalExitPrecedesHelperTermination() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture()
        service.processes = [process(42, main: false), process(41, main: true)]
        let preparation = model(plan, service)
        await preparation.refresh()
        XCTAssertTrue(service.calls.isEmpty)
        let ready = await preparation.prepare()
        XCTAssertTrue(ready)
        XCTAssertEqual(service.calls.map(\.0), [41, 42])
        XCTAssertTrue(service.calls.allSatisfy { !$0.1 })
    }
    func testRefusedQuitPreservesHelpersAndDoesNotAutomaticallyForce() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture()
        service.processes = [process(41, main: true), process(42, main: false)]
        service.ignoresQuit = true
        let preparation = model(plan, service)
        let ready = await preparation.prepare()
        XCTAssertFalse(ready)
        XCTAssertEqual(service.calls.map(\.0), [41])
        XCTAssertTrue(service.calls.allSatisfy { !$0.1 })
        XCTAssertTrue(preparation.canOfferForce)
        await preparation.refresh()
        XCTAssertNotNil(preparation.failure, "Polling must not erase the reason removal was blocked")
    }
    func testExplicitForceRequiresExactCurrentProcessIdentities() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture()
        let main = process(41, main: true), helper = process(42, main: false)
        service.processes = [main, helper]
        service.ignoresQuit = true
        let preparation = model(plan, service)
        _ = await preparation.prepare()
        let consent = preparation.forceIdentities
        service.calls = []
        let ready = await preparation.prepare(forceConsent: consent)
        XCTAssertTrue(ready)
        XCTAssertEqual(service.calls.count, 2)
        XCTAssertTrue(service.calls.allSatisfy(\.1))
    }
    func testPIDReuseAndNewHelpersRequireAnotherForceConfirmation() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture()
        let original = process(41, main: true), consent = Set([try XCTUnwrap(original.identity)])
        for running in [[process(41, main: true, birth: 2)], [original, process(42, main: false)]] {
            service.processes = running
            service.calls = []
            let preparation = model(plan, service)
            let ready = await preparation.prepare(forceConsent: consent)
            XCTAssertFalse(ready)
            XCTAssertTrue(service.calls.isEmpty)
        }
    }
    func testProtectedProcessCannotOfferForceOrAllowRemoval() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture()
        service.processes = [process(41, main: true, canStop: false)]
        let preparation = model(plan, service)
        let ready = await preparation.prepare()
        XCTAssertFalse(ready)
        XCTAssertFalse(preparation.canOfferForce)
        XCTAssertTrue(service.calls.isEmpty)
    }
    func testCancellationStopsWaitingWithoutSignallingHelpers() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture()
        service.processes = [process(41, main: true), process(42, main: false)]
        service.ignoresQuit = true
        let preparation = UninstallPreparationModel(application: plan.application, service: service, grace: .seconds(10), interval: .milliseconds(2))
        let task = Task { await preparation.prepare() }
        for _ in 0..<100 { if !service.calls.isEmpty { break }; await Task.yield() }
        preparation.cancel()
        let ready = await task.value
        XCTAssertFalse(ready)
        XCTAssertFalse(preparation.busy)
        XCTAssertFalse(service.calls.contains { $0.0 == 42 })
    }
    func testRemovalBackendCannotBypassRunningProcessGuard() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture(), trash = UninstallTrashFixture()
        service.processes = [process(42, main: false)]
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service, uninstallRemoval: { requests, _, _, _ in await trash.record(requests) })
        workspace.extraUninstallRoots = [plan.application.url.deletingLastPathComponent()]
        let removed = await workspace.uninstall(plan, selected: [plan.application.id])
        let paths = await trash.paths()
        XCTAssertFalse(removed)
        XCTAssertTrue(paths.isEmpty)
        XCTAssertTrue(service.calls.isEmpty)
        XCTAssertNotNil(workspace.failure)
    }
    func testPreferencesSavedOnQuitAreRevalidatedAndNewItemsStayUnselected() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture(), trash = UninstallTrashFixture()
        let preference = try XCTUnwrap(plan.candidates.first { $0.containsUserData })
        try Data("saved on quit with different bytes".utf8).write(to: preference.request.url, options: .atomic)
        let unselected = plan.home.appendingPathComponent("Library/Caches/" + plan.application.bundleID)
        try FileManager.default.createDirectory(at: unselected, withIntermediateDirectories: true)
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service, uninstallRemoval: { requests, _, _, _ in
            for request in requests {
                do { try request.validate() }
                catch { return [.init(source: request.url, trashURL: nil, error: error.localizedDescription)] }
            }
            return await trash.record(requests)
        })
        workspace.extraUninstallRoots = [plan.application.url.deletingLastPathComponent()]
        let removed = await workspace.uninstall(plan, selected: [preference.id, plan.application.id])
        let paths = await trash.paths()
        XCTAssertTrue(removed)
        XCTAssertEqual(paths, [preference.id, plan.application.id])
        XCTAssertFalse(paths.contains(unselected.path))
    }
    func testRelaunchBetweenMovesPreservesApplicationAndRemainingFiles() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture(), trash = UninstallTrashFixture()
        let preference = try XCTUnwrap(plan.candidates.first { $0.containsUserData })
        service.relaunchOnInspection = 3
        service.relaunched = process(42, main: false)
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service, uninstallRemoval: { requests, _, _, _ in await trash.record(requests) })
        workspace.extraUninstallRoots = [plan.application.url.deletingLastPathComponent()]
        let removed = await workspace.uninstall(plan, selected: [preference.id, plan.application.id])
        let paths = await trash.paths()
        XCTAssertFalse(removed)
        XCTAssertEqual(paths, [preference.id])
        XCTAssertNotNil(workspace.failure)
        XCTAssertTrue(FileManager.default.fileExists(atPath: plan.application.url.path))
    }

    /// macOS can refuse to delete a user-owned app bundle (App Management, root-owned files inside): the bundle,
    /// like every other item, must get the single administrator retry instead of failing.
    func testBundleRemovalGetsTheAdministratorFallback() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture()
        nonisolated(unsafe) var prompts: [String: String?] = [:]
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service, uninstallRemoval: { requests, mode, prompt, _ in
            requests.map { request in
                prompts[request.url.lastPathComponent] = prompt
                return FileTrashResult(source: request.url, trashURL: nil, error: nil, mode: mode)
            }
        })
        workspace.extraUninstallRoots = [plan.application.url.deletingLastPathComponent()]
        let removed = await workspace.uninstall(plan, selected: [plan.application.id])
        XCTAssertTrue(removed, workspace.failure ?? "")
        let bundlePrompt = prompts[plan.application.url.lastPathComponent] ?? nil
        XCTAssertNotNil(bundlePrompt, "the app bundle was deleted without an administrator fallback")
    }

    /// Uninstalling deletes for good: every request reaches the backend as a permanent deletion.
    func testUninstallAlwaysDeletesPermanently() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture()
        nonisolated(unsafe) var modes: [RemovalMode] = []
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service, uninstallRemoval: { requests, mode, _, _ in
            modes.append(mode)
            return requests.map { FileTrashResult(source: $0.url, trashURL: nil, error: nil, mode: mode) }
        })
        workspace.extraUninstallRoots = [plan.application.url.deletingLastPathComponent()]
        let removed = await workspace.uninstall(plan, selected: [], everything: true)
        XCTAssertTrue(removed, workspace.failure ?? "")
        XCTAssertFalse(modes.isEmpty)
        XCTAssertEqual(Set(modes), [.deletePermanently])
    }

    /// Without the fixture folder among the allowed roots, the realpath check must refuse the whole removal
    /// before anything moves.
    func testUninstallRefusesItemsOutsideTheAllowedRoots() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture(), trash = UninstallTrashFixture()
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service, uninstallRemoval: { requests, _, _, _ in await trash.record(requests) })
        let removed = await workspace.uninstall(plan, selected: [plan.application.id])
        let paths = await trash.paths()
        XCTAssertFalse(removed)
        XCTAssertTrue(paths.isEmpty)
        XCTAssertEqual(workspace.failure, UninstallError.outsideAllowedRoots(path: plan.application.url.path).localizedDescription)
    }

    /// A double click (two calls before the first finishes) removes once; the second call is refused.
    func testSecondUninstallWhileOneRunsIsRefused() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture(), trash = UninstallTrashFixture()
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service, uninstallRemoval: { requests, _, _, _ in
            try? await Task.sleep(for: .milliseconds(30))
            return await trash.record(requests)
        })
        workspace.extraUninstallRoots = [plan.application.url.deletingLastPathComponent()]
        let first = Task { await workspace.uninstall(plan, selected: [plan.application.id]) }
        // The second click lands while the first removal is under way, however the tasks are scheduled.
        for _ in 0..<1_000 where !workspace.busy { await Task.yield() }
        XCTAssertTrue(workspace.busy, "the first removal never started")
        let second = await workspace.uninstall(plan, selected: [plan.application.id])
        let firstResult = await first.value
        XCTAssertTrue(firstResult, workspace.failure ?? "")
        XCTAssertFalse(second)
        let paths = await trash.paths()
        XCTAssertEqual(paths, [plan.application.id], "the second click must not remove anything")
    }

    func testCheckedBatchSkipsProtectedAppsAndRefusesASecondRun() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture(), trash = UninstallTrashFixture()
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service, uninstallRemoval: { requests, _, _, _ in
            try? await Task.sleep(for: .milliseconds(30))
            return await trash.record(requests)
        })
        workspace.extraUninstallRoots = [plan.application.url.deletingLastPathComponent()]
        let apple = InstalledApplication(url: URL(fileURLWithPath: "/Applications/Safari.app"), name: "Safari", bundleID: "com.apple.Safari",
                                         version: "1", build: "1", channel: .unknown, identity: plan.application.identity, sipProtected: false)
        workspace.applications = [plan.application, apple]
        workspace.checked = [plan.application.id, apple.id]
        let first = Task { await workspace.uninstallChecked() }
        for _ in 0..<1_000 where workspace.batchProgress == nil { await Task.yield() }
        XCTAssertNotNil(workspace.batchProgress, "the first batch never started")
        let second = await workspace.uninstallChecked()
        let firstResult = await first.value
        XCTAssertFalse(second)
        XCTAssertFalse(firstResult, "the protected app is reported")
        let paths = await trash.paths()
        XCTAssertTrue(paths.contains(plan.application.id))
        XCTAssertFalse(paths.contains(apple.url.path))
        XCTAssertEqual(workspace.checked, [apple.id])
    }

    /// Real file system, real `FileTrashService`: nothing is mocked except the process list.
    func testRemoveEverythingDeletesAppAndEveryLeftoverPermanentlyIncludingFilesWrittenOnQuit() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture()
        let library = plan.home.appendingPathComponent("Library")
        let id = plan.application.bundleID
        let extras = ["Caches/\(id)/blob", "Application Support/\(id)/data", "Group Containers/group.\(id)/shared",
                      "Cookies/\(id).binarycookies", "Application Support/Example/by-name"]
        for path in extras {
            let url = library.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("payload".utf8).write(to: url)
        }
        let fresh = try UninstallPlanner.plan(plan.application, home: plan.home, systemLibrary: nil)
        // Written after the plan was reviewed, as an app does while it quits.
        let late = library.appendingPathComponent("Application Support/\(id)/written-on-quit")
        try Data("late".utf8).write(to: late)
        let unrelated = library.appendingPathComponent("Application Support/Other Vendor/keep")
        try FileManager.default.createDirectory(at: unrelated.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: unrelated)
        XCTAssertGreaterThanOrEqual(fresh.candidates.count, 7)

        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service)
        workspace.extraUninstallRoots = [plan.application.url.deletingLastPathComponent()]
        let removed = await workspace.uninstall(fresh, selected: [], everything: true)
        XCTAssertTrue(removed, workspace.failure ?? "")
        for candidate in fresh.completeCandidates {
            XCTAssertFalse(FileManager.default.fileExists(atPath: candidate.request.url.path), "\(candidate.request.url.path) survived")
        }
        // A folder that only shares the app's name may be another app's or a tool's: it is never taken unasked.
        let byName = library.appendingPathComponent("Application Support/Example/by-name")
        XCTAssertTrue(FileManager.default.fileExists(atPath: byName.path), "a name match was deleted in a complete removal")
        XCTAssertFalse(FileManager.default.fileExists(atPath: late.path), "File written while quitting must go too")
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path), "Another vendor's data must stay")
        XCTAssertNil(workspace.failure)
        XCTAssertTrue(workspace.resultMessage?.isEmpty == false)
    }

    func testRemoveEverythingStopsBeforeDeletingWhenAProcessIsStillRunning() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture()
        service.processes = [process(7, main: true)]
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service)
        workspace.extraUninstallRoots = [plan.application.url.deletingLastPathComponent()]
        let removed = await workspace.uninstall(plan, selected: [], everything: true)
        XCTAssertFalse(removed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: plan.application.url.path))
        for candidate in plan.candidates { XCTAssertTrue(FileManager.default.fileExists(atPath: candidate.request.url.path)) }
    }

    /// A system item that can't be removed (password declined, root refused) must keep the app: deleting the bundle
    /// would leave a root daemon pointing at a program that no longer exists.
    private func planWithSystemDaemon(rootOwnedBundle: Bool = false) async throws -> UninstallPlan {
        let plan = try await fixture()
        let system = plan.home.appendingPathComponent("SystemLibrary")
        let daemon = system.appendingPathComponent("LaunchDaemons/org.example.UninstallFixture.plist")
        try FileManager.default.createDirectory(at: daemon.deletingLastPathComponent(), withIntermediateDirectories: true)
        let plist: [String: Any] = ["Label": "org.example.UninstallFixture", "ProgramArguments": [plan.application.url.path + "/Contents/MacOS/Example"]]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: daemon)
        return try UninstallPlanner.plan(plan.application, home: plan.home, systemLibrary: system)
    }

    func testCompleteRemovalKeepsTheAppWhenASystemItemCannotBeRemoved() async throws {
        let plan = try await planWithSystemDaemon(), service = UninstallProcessFixture(), trash = UninstallTrashFixture()
        XCTAssertTrue(plan.requiresAdministrator)
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service, uninstallRemoval: { requests, mode, prompt, _ in
            let system = requests.filter { $0.url.path.contains("/SystemLibrary/") }
            if prompt != nil, !system.isEmpty {
                return requests.map { FileTrashResult(source: $0.url, trashURL: nil, error: FileRemovalError.administratorDeclined.localizedDescription, mode: mode) }
            }
            return await trash.record(requests)
        })
        workspace.extraUninstallRoots = [plan.application.url.deletingLastPathComponent()]
        let removed = await workspace.uninstall(plan, selected: [], everything: true)
        let paths = await trash.paths()
        XCTAssertFalse(removed)
        XCTAssertFalse(paths.contains(plan.application.url.path), "the app was deleted although its daemon stayed")
        XCTAssertTrue(workspace.failure?.contains(String(localized: "Uygulama silinmedi çünkü sistem öğeleri kaldırılamadı.")) == true, workspace.failure ?? "")
    }

    /// A failure says which item it was about, not only why.
    func testAFailedItemIsNamedInTheMessage() async throws {
        let plan = try await planWithSystemDaemon(), service = UninstallProcessFixture(), trash = UninstallTrashFixture()
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service, uninstallRemoval: { requests, mode, prompt, _ in
            if prompt != nil {
                return requests.map { FileTrashResult(source: $0.url, trashURL: nil, error: "Operation not permitted", mode: mode) }
            }
            return await trash.record(requests)
        })
        workspace.extraUninstallRoots = [plan.application.url.deletingLastPathComponent()]
        _ = await workspace.uninstall(plan, selected: [], everything: true)
        XCTAssertTrue(workspace.failure?.contains("org.example.UninstallFixture.plist: Operation not permitted") == true, workspace.failure ?? "")
    }

    /// A root-owned app goes with the administrator step, but only after its system items are known to be gone.
    func testRootOwnedAppIsKeptWhenItsDaemonSurvivesTheAdministratorStep() async throws {
        let plan = try await planWithSystemDaemon(), service = UninstallProcessFixture(), trash = UninstallTrashFixture()
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service, uninstallRemoval: { requests, mode, _, _ in
            let refused = requests.filter { $0.url.path.contains("/SystemLibrary/") }
            let results = await trash.record(requests.filter { !$0.url.path.contains("/SystemLibrary/") })
            return results + refused.map { FileTrashResult(source: $0.url, trashURL: nil, error: "Operation not permitted", mode: mode) }
        })
        workspace.ownsBundle = { _ in false }
        workspace.extraUninstallRoots = [plan.application.url.deletingLastPathComponent()]
        let removed = await workspace.uninstall(plan, selected: [], everything: true)
        let paths = await trash.paths()
        XCTAssertFalse(removed)
        XCTAssertFalse(paths.contains(plan.application.url.path), "the app was deleted although its daemon stayed")
    }

    /// "Bir daha sorma" belongs to the hand-picked removal only: a complete removal and a forced quit always ask.
    func testCompleteRemovalAlwaysAsksEvenWhenTheRemovalConfirmationIsSkipped() {
        XCTAssertEqual(UninstallPlanView.confirmation(force: false, everything: true, skipped: true), .alert)
        XCTAssertEqual(UninstallPlanView.confirmation(force: true, everything: false, skipped: true), .alert)
        XCTAssertEqual(UninstallPlanView.confirmation(force: false, everything: false, skipped: false), .skippable)
        XCTAssertEqual(UninstallPlanView.confirmation(force: false, everything: false, skipped: true), .none)
    }

    /// A folder the first pass could only partly delete has changed by the time the administrator step runs; the
    /// retry checks it against what that pass left, not against the plan.
    func testPartlyDeletedFolderStillGetsTheAdministratorRetry() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture(), trash = UninstallTrashFixture()
        let folder = plan.home.appendingPathComponent("Library/Caches/" + plan.application.bundleID)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("owned".utf8).write(to: folder.appendingPathComponent("owned"))
        try Data("root".utf8).write(to: folder.appendingPathComponent("root-owned"))
        let fresh = try UninstallPlanner.plan(plan.application, home: plan.home, systemLibrary: nil)
        let cache = try XCTUnwrap(fresh.candidates.first { $0.request.url.lastPathComponent == plan.application.bundleID && !$0.containsUserData })
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service, uninstallRemoval: { requests, mode, prompt, _ in
            guard prompt != nil else {
                // The person's own files go, the rest is refused: the folder's dates change.
                return requests.map { request in
                    guard request.url == cache.request.url else { return FileTrashResult(source: request.url, trashURL: nil, error: nil, mode: mode) }
                    try? FileManager.default.removeItem(at: folder.appendingPathComponent("owned"))
                    return FileTrashResult(source: request.url, trashURL: nil, error: "Permission denied", mode: mode, permissionDenied: true)
                }
            }
            for request in requests {
                do { try request.validate() } catch { return [.init(source: request.url, trashURL: nil, error: error.localizedDescription, mode: mode)] }
            }
            return await trash.record(requests)
        })
        workspace.extraUninstallRoots = [plan.application.url.deletingLastPathComponent()]
        let removed = await workspace.uninstall(fresh, selected: [cache.id])
        let paths = await trash.paths()
        XCTAssertTrue(removed, workspace.failure ?? "")
        XCTAssertEqual(paths, [cache.request.url.path])
    }

    /// Uninstalling never uses the Trash, so a removal where everything failed must not say anything went there.
    func testFailedRemovalDoesNotReportItemsMovedToTheTrash() async throws {
        let plan = try await fixture(), service = UninstallProcessFixture()
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service, uninstallRemoval: { requests, mode, _, _ in
            requests.map { FileTrashResult(source: $0.url, trashURL: nil, error: "refused", mode: mode) }
        })
        workspace.extraUninstallRoots = [plan.application.url.deletingLastPathComponent()]
        let removed = await workspace.uninstall(plan, selected: [plan.application.id])
        XCTAssertFalse(removed)
        XCTAssertNotNil(workspace.failure)
        XCTAssertFalse(workspace.resultMessage?.contains(RemovalMode.moveToTrash.completed(0)) == true, workspace.resultMessage ?? "")
    }

    /// Stopping the checked-apps removal finishes the app in progress and leaves the rest ticked and untouched.
    func testStoppedCheckedRemovalLeavesTheRemainingAppsUntouched() async throws {
        let first = try await fixture(), second = try await fixture(), service = UninstallProcessFixture(), trash = UninstallTrashFixture()
        let workspace = ApplicationWorkspaceModel(uninstallProcesses: service, uninstallRemoval: { requests, _, _, _ in
            try? await Task.sleep(for: .milliseconds(30))
            return await trash.record(requests)
        })
        workspace.extraUninstallRoots = [first.application.url.deletingLastPathComponent(), second.application.url.deletingLastPathComponent()]
        workspace.applications = [first.application, second.application]
        workspace.checked = [first.application.id, second.application.id]
        workspace.startUninstallChecked()
        for _ in 0..<1_000 where workspace.batchProgress?.hasPrefix("1/2") != true { await Task.yield() }
        XCTAssertEqual(workspace.batchProgress?.hasPrefix("1/2"), true, "the batch never started its first app")
        workspace.stopUninstallChecked()
        _ = await workspace.batchTask?.value
        let paths = await trash.paths()
        XCTAssertFalse(paths.contains { $0.hasPrefix(second.application.url.deletingLastPathComponent().path) }, "an app after the stop was removed")
        XCTAssertTrue(workspace.checked.contains(second.application.id))
        XCTAssertTrue(paths.contains { $0.hasPrefix(first.application.url.deletingLastPathComponent().path) }, "the app in progress was cut short")
        XCTAssertFalse(workspace.checked.contains(first.application.id))
        XCTAssertEqual(workspace.failure, String(localized: "Durduruldu; \(1) uygulamaya dokunulmadı."))
    }
}
