import Foundation
import os
import XCTest
import UsageCore
@testable import MacPocketAIUsage
import MacPocketTestSupport

final class AIUsageAccountTests: XCTestCase {
    func testDuplicateSourcesAreRemovedWithoutMergingDifferentClaudeAccounts() {
        var settings = AIUsageSettings()
        let work = AIUsageAccount(name: "Work", source: .claudeKeychain(service: "Claude Code-credentials-work", account: "test"))
        let personal = AIUsageAccount(name: "Personal", source: .claudeKeychain(service: "Claude Code-credentials-personal", account: "test"))
        settings.accounts = [work, personal, AIUsageAccount(name: "Duplicate", source: work.source)]
        XCTAssertEqual(settings.normalized.accounts.map(\.id), [work.id, personal.id])
        XCTAssertNotEqual(work.source.identity, personal.source.identity)
    }
    func testSettingsPersistOnlyCredentialLocations() throws {
        var settings = AIUsageSettings()
        settings.accounts = [AIUsageAccount(name: "Work", source: .claudeProfile(directory: "/tmp/work", service: nil))]
        let text = String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
        XCTAssertFalse(text.contains("accessToken"))
        XCTAssertFalse(text.contains("refreshToken"))
        XCTAssertEqual(try JSONDecoder().decode(AIUsageSettings.self, from: Data(text.utf8)), settings)
    }
    func testOlderSettingsRetainAccountsWhenNewOptionsAreMissing() throws {
        let account = AIUsageAccount(name: "Work", source: .claudeProfile(directory: "/tmp/work", service: nil))
        let data = try JSONSerialization.data(withJSONObject: ["accounts": try JSONSerialization.jsonObject(with: JSONEncoder().encode([account]))])
        let settings = try JSONDecoder().decode(AIUsageSettings.self, from: data)
        XCTAssertEqual(settings.accounts, [account])
        XCTAssertEqual(settings.warning, 65)
        XCTAssertFalse(settings.alertsEnabled)
    }
    func testMissingProfileFolderReportsSourceMissingWithoutReadingCredentials() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appending(path: "target"), link = root.appending(path: "profile-link")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        try FileManager.default.removeItem(at: target) // The link now dangles, as after removing a profile.
        for directory in [root.appending(path: "gone").path, link.path] {
            let account = AIUsageAccount(name: "Gone", source: .claudeProfile(directory: directory, service: "Claude Code-credentials-gone"))
            let outcome = try await AIUsageProviderFactory.make(account, settings: AIUsageSettings()).fetch()
            XCTAssertEqual(outcome.snapshot.status, .sourceMissing, directory)
            XCTAssertFalse(outcome.requestSent)
        }
        XCTAssertEqual(AIUsageText.status(UsageSnapshot(provider: .claude, fetchedAt: .now, limits: [], status: .sourceMissing)),
                       String(localized: "Profil klasörü bulunamadı"))
    }
    func testClaudeCredentialFilesAreReadIndependently() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (name, token) in [("work", "fixture-work"), ("personal", "fixture-personal")] {
            let data = try JSONSerialization.data(withJSONObject: ["claudeAiOauth": ["accessToken": token, "expiresAt": 4_102_444_800_000] as [String: Any]])
            let url = root.appending(path: name)
            try data.write(to: url)
            let credential = try AIUsageCredentials.ClaudeFileReader(fileURL: url).readClaudeToken()
            XCTAssertEqual(credential.accessToken, token)
            XCTAssertEqual(credential.expiresAt, Date(timeIntervalSince1970: 4_102_444_800))
        }
        let malformed = root.appending(path: "malformed")
        try Data("{}".utf8).write(to: malformed)
        XCTAssertThrowsError(try AIUsageCredentials.ClaudeFileReader(fileURL: malformed).readClaudeToken())
        XCTAssertThrowsError(try AIUsageCredentials.ClaudeFileReader(fileURL: root.appending(path: "missing")).readClaudeToken())
    }
    func testClaudeLoginKeepsQuotedProfileEvenWhenLoginShellOverridesEnvironment() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fakeCLI = root.appending(path: "claude")
        try "#!/bin/zsh\nprint -rn -- \"$CLAUDE_CONFIG_DIR\" > \"$MACPOCKET_LOGIN_TEST_OUTPUT\"\n[[ \"$1 $2\" == 'auth login' ]]\n"
            .write(to: fakeCLI, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeCLI.path)
        let output = root.appending(path: "result")
        let profile = root.appending(path: "Work's $(echo WRONG) Profile").path
        let zprofile = "export CLAUDE_CONFIG_DIR=/wrong-profile\nexport PATH='" + root.path + "':/usr/bin:/bin\n"
        try zprofile.write(to: root.appending(path: ".zprofile"), atomically: true, encoding: .utf8)
        let script = root.appending(path: "login.command")
        try ClaudeProfileLogin.script(directory: profile).write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [script.path]
        process.environment = ["ZDOTDIR": root.path, "MACPOCKET_LOGIN_TEST_OUTPUT": output.path, "PATH": "/usr/bin:/bin"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), profile)
    }
    func testHTTPClientRejectsUnexpectedOriginsBeforeSendingCredentials() async {
        do {
            _ = try await AIUsageHTTPClient().get(URL(string: "https://example.invalid/usage")!, headers: ["Authorization": "Bearer fixture"])
            XCTFail("Unexpected origin must not receive credentials")
        } catch let error as URLError { XCTAssertEqual(error.code, .unsupportedURL) }
        catch { XCTFail("Unexpected error: \(error)") }
    }
    func testDisplayModeClampsWithoutInventingNegativeRemainingQuota() {
        XCTAssertEqual(AIUsageDisplayMode.remaining.percent(82), 18)
        XCTAssertEqual(AIUsageDisplayMode.remaining.percent(112), 0)
        XCTAssertEqual(AIUsageDisplayMode.used.percent(-2), 0)
    }
    func testAStaleReadingSaysWhatToDo() {
        func status(_ reason: String, _ provider: ProviderID = .claude) -> String {
            AIUsageText.status(UsageSnapshot(provider: provider, fetchedAt: .now, limits: [], status: .stale(reason: reason)))
        }
        let notRenewed = status("Couldn't renew — open Claude Code")
        let expired = status("Token expired — open Claude Code to refresh")
        let offline = status("Network unavailable — retrying")
        XCTAssertEqual(Set([notRenewed, expired, offline, status("Token expired — open Codex to refresh", .openai)]).count, 4)
        XCTAssertTrue(AIUsageText.needsAttention(UsageSnapshot(provider: .claude, fetchedAt: .now, limits: [],
                                                               status: .stale(reason: "Couldn't renew — open Claude Code"))))
        XCTAssertFalse(AIUsageText.needsAttention(UsageSnapshot(provider: .claude, fetchedAt: .now, limits: [], status: .ok)))
    }
    func testARateLimitSaysWhenItIsTriedAgain() throws {
        var components = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        components.hour = 17
        components.minute = 5
        let until = try XCTUnwrap(Calendar.current.date(from: components))
        let text = AIUsageText.status(UsageSnapshot(provider: .claude, fetchedAt: .now, limits: [],
                                                    status: .rateLimited(until: until, wait: 600)))
        XCTAssertTrue(text.contains("17:05"), text)
    }
    @MainActor func testManualRefreshSaysWhenItCanRunAgain() async {
        let entry = AIUsageAccount(name: "Work", source: .claudeKeychain(service: "Claude Code-credentials-wait", account: "test"))
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil) { _, _ in WaitFixtureProvider() }
        _ = service.add(entry)
        XCTAssertNil(service.nextManualRefresh(), "Nothing read yet: a refresh runs at once")
        service.setEnabled(true)
        await service.refresh(manual: true)
        let next = service.nextManualRefresh()
        XCTAssertNotNil(next)
        XCTAssertGreaterThan(next ?? .distantPast, .now)
        service.stop()
    }
    func testSourcePathsMustBeAbsoluteAndFreeOfControlCharacters() {
        XCTAssertFalse(AIUsageSource.claudeProfile(directory: "relative", service: nil).isValid)
        XCTAssertFalse(AIUsageSource.codexFile(path: "/tmp/a\nauth.json").isValid)
        XCTAssertTrue(AIUsageSource.claudeProfile(directory: "/tmp/Work Account", service: nil).isValid)
    }
}

private struct WaitFixtureProvider: UsageProvider {
    let id: ProviderID = .claude
    func fetch() async throws -> FetchOutcome {
        FetchOutcome(snapshot: .init(provider: .claude, fetchedAt: .now, limits: [], status: .ok), requestSent: true)
    }
}

private final class UsageFixtureProvider: UsageProvider, @unchecked Sendable {
    let id: ProviderID = .claude
    let percent: Double
    var status: FetchStatus
    /// False for a failure that never reached the network (the Mac is offline).
    var sent = true
    let delay: Duration
    let resetsIn: TimeInterval
    private let lock = NSLock()
    private var calls = 0
    var count: Int { lock.withLock { calls } }
    init(_ percent: Double, status: FetchStatus = .ok, delay: Duration = .zero, resetsIn: TimeInterval = 3600) {
        self.percent = percent
        self.status = status
        self.delay = delay
        self.resetsIn = resetsIn
    }
    func fetch() async throws -> FetchOutcome {
        lock.withLock { calls += 1 }
        if delay != .zero { try await Task.sleep(for: delay) }
        let limits = status == .ok ? [UsageLimit(id: "session", label: "Session", percentUsed: percent,
            resetsAt: Date().addingTimeInterval(resetsIn), severity: .normal)] : []
        return FetchOutcome(snapshot: .init(provider: .claude, fetchedAt: .now, limits: limits, status: status), requestSent: sent)
    }
}

@MainActor
final class AIUsageServiceTests: XCTestCase {
    private var defaults: UserDefaults!
    override func setUp() async throws {
        defaults = temporaryDefaults()
    }
    private func account(_ name: String) -> AIUsageAccount {
        .init(name: name, source: .claudeKeychain(service: "Claude Code-credentials-" + name, account: "test"))
    }
    func testTwoClaudeAccountsKeepSeparateSnapshotsAndThrottles() async {
        let work = account("Work"), personal = account("Personal")
        let w = UsageFixtureProvider(82), p = UsageFixtureProvider(25)
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { account, _ in account.id == work.id ? w : p }
        XCTAssertTrue(service.add(work))
        XCTAssertTrue(service.add(personal))
        service.setEnabled(true)
        await service.refresh()
        XCTAssertEqual(service.snapshot(for: work)?.headlineLimit?.percentUsed, 82)
        XCTAssertEqual(service.snapshot(for: personal)?.headlineLimit?.percentUsed, 25)
        await service.refresh(manual: true)
        XCTAssertEqual(w.count, 1)
        XCTAssertEqual(p.count, 1)
        XCTAssertTrue(service.menuBarReading.lines[0].contains(AIUsageService.percent(18)))
        XCTAssertTrue(service.menuBarReading.lines[0].contains(AIUsageService.percent(75)))
        service.stop()
    }
    func testMenuBarReadingFollowsNewReadingsAndSettings() async {
        let work = account("Work")
        let provider = UsageFixtureProvider(30)
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in provider }
        XCTAssertTrue(service.add(work))
        XCTAssertTrue(service.menuBarReading.lines[0].contains("—"), "No reading yet")
        service.setEnabled(true)
        await service.refresh()
        XCTAssertTrue(service.menuBarReading.lines[0].contains(AIUsageService.percent(70)), service.menuBarReading.lines[0])
        var settings = service.settings
        settings.mode = .used
        service.setSettings(settings)
        XCTAssertTrue(service.menuBarReading.lines[0].contains(AIUsageService.percent(30)), "A settings change shows at once")
        service.stop()
    }
    func testMenuBarTextTellsSameProviderAccountsApartByTheirOwnPart() async {
        let main = account("Claude"), second = account("Claude (t)"), third = account("Claude (t1)")
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in UsageFixtureProvider(40) }
        for account in [main, second, third] { XCTAssertTrue(service.add(account)) }
        service.setEnabled(true)
        await service.refresh()
        let text = service.menuBarReading.lines[0]
        XCTAssertFalse(text.contains("Claud"), text)
        XCTAssertTrue(text.contains("Cl:t \(AIUsageService.percent(60))") && text.contains("Cl:t1 \(AIUsageService.percent(60))"), text)
        XCTAssertEqual(service.menuBarLabels.count, 3)
        service.stop()
    }
    func testSignedInAccountsAreAddedWhenTrackingStartsAndARemovedOneStaysAway() async {
        let found = [account("Work"), account("Personal")]
        let service = AIUsageService(defaults: defaults, cacheURL: nil, factory: { _, _ in UsageFixtureProvider(20) },
                                     discover: { found })
        service.setEnabled(true)
        await service.discoverAccounts()
        XCTAssertEqual(service.settings.accounts.map(\.name), ["Work", "Personal"])
        service.remove(found[0].id)
        await service.discoverAccounts(now: .now.addingTimeInterval(AIUsageService.discoveryInterval + 1))
        XCTAssertEqual(service.settings.accounts.map(\.name), ["Personal"])
        service.stop()
    }
    /// Tracking is turned off while the look for accounts runs, and on again right after.
    func testAccountsAreLookedForAgainWhenTrackingWasTurnedOffMeanwhile() async throws {
        let found = [account("Work")]
        let looking = AsyncStream<Void>.makeStream()
        let gate = DispatchSemaphore(value: 0)
        let looks = OSAllocatedUnfairLock(initialState: 0)
        let service = AIUsageService(defaults: defaults, cacheURL: nil, factory: { _, _ in UsageFixtureProvider(20) }, discover: {
            if looks.withLock({ $0 += 1; return $0 }) == 1 {
                looking.continuation.finish()
                gate.wait()
            }
            return found
        })
        service.setEnabled(true)
        for await _ in looking.stream {}
        service.setEnabled(false)
        gate.signal()
        // The first look ends with tracking off, and what it found is dropped.
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(service.settings.accounts.isEmpty)

        service.setEnabled(true)
        for _ in 0..<200 where service.settings.accounts.isEmpty {
            await service.discoverAccounts()
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(service.settings.accounts.map(\.name), ["Work"])
        service.stop()
    }
    /// The Mac's clock was ahead and is corrected: readings and looks taken "in the future" hold nothing back.
    func testAClockSetBackDoesNotStopTheRefresh() async {
        let entry = account("Work")
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in UsageFixtureProvider(20) }
        XCTAssertTrue(service.add(entry))
        service.setEnabled(true)
        let ahead = Date.now.addingTimeInterval(86_400), corrected = Date.now
        await service.refresh(now: ahead)
        XCTAssertGreaterThan(service.nextRefresh(for: entry, now: ahead), ahead)
        XCTAssertLessThanOrEqual(service.nextRefresh(for: entry, now: corrected), corrected)
        service.stop()
    }
    func testAStoppedServiceDoesNotLookForAccounts() async {
        let service = AIUsageService(defaults: defaults, cacheURL: nil, factory: { _, _ in UsageFixtureProvider(20) },
                                     discover: { [AIUsageAccount(name: "Work", source: .codexFile(path: "/tmp/w/auth.json"))] })
        await service.discoverAccounts()
        XCTAssertTrue(service.settings.accounts.isEmpty)
    }
    func testDisabledServiceAndAccountsMakeNoRequests() async {
        let provider = UsageFixtureProvider(20)
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in provider }
        var entry = account("Work")
        entry.enabled = false
        XCTAssertTrue(service.add(entry))
        await service.refresh(manual: true)
        service.setEnabled(true)
        await service.refresh(manual: true)
        XCTAssertEqual(provider.count, 0)
        service.stop()
    }
    func testRemovingOneAccountDoesNotClearAnotherAccount() async {
        let w = account("Work"), p = account("Personal"), provider = UsageFixtureProvider(20)
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in provider }
        _ = service.add(w)
        _ = service.add(p)
        service.setEnabled(true)
        await service.refresh()
        service.remove(w.id)
        XCTAssertNil(service.snapshot(for: w))
        XCTAssertNotNil(service.snapshot(for: p))
        service.stop()
    }
    func testLateResponseCannotRestoreRemovedAccount() async {
        let entry = account("Work"), provider = UsageFixtureProvider(20, delay: .milliseconds(80))
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in provider }
        _ = service.add(entry)
        service.setEnabled(true)
        let task = Task { await service.refresh() }
        await Task.yield()
        service.remove(entry.id)
        await task.value
        XCTAssertNil(service.snapshot(for: entry))
        XCTAssertTrue(service.refreshing.isEmpty)
        service.stop()
    }
    func testAlertsAreIndependentForTwoAccounts() async {
        let w = account("Work"), p = account("Personal"), provider = UsageFixtureProvider(90)
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in provider }
        _ = service.add(w)
        _ = service.add(p)
        var settings = service.settings
        settings.alertsEnabled = true
        service.setSettings(settings)
        var received: [AIUsageNotice] = []
        service.onAlerts = { received += $0 }
        service.setEnabled(true)
        await service.refresh()
        XCTAssertEqual(Set(received.map(\.accountID)), Set([w.id, p.id]))
        XCTAssertEqual(received.count, 2)
        XCTAssertTrue(received.allSatisfy { $0.kind == .threshold(.critical) })
        service.stop()
    }
    func testRenamingAndDisplayChangesDoNotCancelInFlightReadings() async {
        var entry = account("Work")
        let provider = UsageFixtureProvider(42, delay: .milliseconds(30))
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in provider }
        _ = service.add(entry)
        service.setEnabled(true)
        let request = Task { await service.refresh() }
        for _ in 0..<100 where provider.count == 0 { await Task.yield() }
        entry.name = "Renamed"
        service.update(entry)
        var settings = service.settings
        settings.mode = .used
        settings.floatingPanel = true
        service.setSettings(settings)
        await request.value
        XCTAssertEqual(service.snapshot(for: entry)?.headlineLimit?.percentUsed, 42)
        XCTAssertEqual(provider.count, 1)
        XCTAssertTrue(service.menuBarReading.lines[0].contains(AIUsageService.percent(42)))
        entry.name = ""
        service.update(entry)
        XCTAssertEqual(service.settings.accounts.count, 1, "Editing a name must never delete an account")
        service.stop()
    }
    func testRenamingAnAccountDoesNotRewriteTheQuotaCache() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = root.appending(path: "accounts.json")
        var entry = account("Work")
        let service = AIUsageService(defaults: defaults, cacheURL: cache) { _, _ in UsageFixtureProvider(20) }
        XCTAssertTrue(service.add(entry))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path), "A new account's source is stored")
        try FileManager.default.removeItem(at: cache)
        entry.name = "Work laptop"
        service.update(entry)
        var settings = service.settings
        settings.warning += 1
        service.setSettings(settings)
        XCTAssertEqual(service.settings.accounts.first?.name, "Work laptop")
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path), "Names and thresholds are not in the cache")
    }
    func testCacheDoesNotReuseDataAfterProfileCredentialBindingChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = root.appending(path: "quota.json")
        var entry = AIUsageAccount(name: "Work", source: .claudeProfile(directory: root.appending(path: "profile").path, service: "Claude Code-credentials-work"))
        let provider = UsageFixtureProvider(20)
        let service = AIUsageService(defaults: defaults, cacheURL: cache) { _, _ in provider }
        _ = service.add(entry)
        service.setEnabled(true)
        await service.refresh()
        service.stop()
        let restored = AIUsageService(defaults: defaults, cacheURL: cache) { _, _ in provider }
        XCTAssertEqual(restored.snapshot(for: entry)?.headlineLimit?.percentUsed, 20)
        entry.source = .claudeProfile(directory: root.appending(path: "profile").path, service: "Claude Code-credentials-other")
        var settings = service.settings
        settings.accounts = [entry]
        settings.save(to: defaults)
        let changed = AIUsageService(defaults: defaults, cacheURL: cache) { _, _ in provider }
        XCTAssertNil(changed.snapshot(for: entry))
        let attributes = try FileManager.default.attributesOfItem(atPath: cache.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }
    func testLateResponseCannotRestoreDisabledService() async {
        let entry = account("Work"), provider = UsageFixtureProvider(20, delay: .milliseconds(30))
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in provider }
        _ = service.add(entry)
        service.setEnabled(true)
        let request = Task { await service.refresh() }
        for _ in 0..<100 where provider.count == 0 { await Task.yield() }
        service.stop()
        await request.value
        XCTAssertFalse(service.active)
        XCTAssertTrue(service.refreshing.isEmpty)
        XCTAssertNil(service.snapshot(for: entry))
    }
    func testRateLimitDoesNotBlockOtherClaudeAccount() async {
        let w = account("Work"), p = account("Personal")
        let limited = UsageFixtureProvider(0, status: .rateLimited(until: .now.addingTimeInterval(600), wait: 600))
        let healthy = UsageFixtureProvider(20)
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { a, _ in a.id == w.id ? limited : healthy }
        _ = service.add(w)
        _ = service.add(p)
        service.setEnabled(true)
        await service.refresh()
        XCTAssertNotNil(service.snapshot(for: p)?.headlineLimit)
        XCTAssertTrue(service.nextRefresh(for: w, manual: true) > service.nextRefresh(for: p, manual: true))
        service.stop()
    }
    func testAccountWhoseReadingWasCancelledIsReadAgainAtOnce() async {
        let first = account("Work"), second = account("Personal")
        let provider = UsageFixtureProvider(30, delay: .milliseconds(150))
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in provider }
        _ = service.add(first)
        service.setEnabled(true)
        for _ in 0..<1000 where provider.count == 0 { await Task.yield() }
        _ = service.add(second)
        for _ in 0..<50 where service.snapshot(for: first) == nil {
            await service.refresh()
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(service.snapshot(for: first)?.headlineLimit?.percentUsed, 30,
                       "A reading thrown away by a restart must not count as this interval's attempt")
        service.stop()
    }
    func testThresholdChangeKeepsTheReadingInFlight() async {
        let entry = account("Work"), provider = UsageFixtureProvider(42, delay: .milliseconds(60))
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in provider }
        _ = service.add(entry)
        service.setEnabled(true)
        let request = Task { await service.refresh() }
        for _ in 0..<1000 where provider.count == 0 { await Task.yield() }
        var settings = service.settings
        settings.warning += 1
        service.setSettings(settings)
        await request.value
        await service.refresh()
        XCTAssertEqual(service.snapshot(for: entry)?.headlineLimit?.percentUsed, 42)
        XCTAssertEqual(provider.count, 1)
        service.stop()
    }
    func testOfflineFailureIsRetriedSoonInsteadOfAfterTheInterval() async {
        let entry = account("Work"), provider = UsageFixtureProvider(20, status: .stale(reason: "Network unavailable — retrying"))
        provider.sent = false
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in provider }
        _ = service.add(entry)
        var settings = service.settings
        settings.refreshMinutes = 30
        service.setSettings(settings)
        service.setEnabled(true)
        await service.refresh()
        XCTAssertEqual(provider.count, 1)
        provider.status = .ok
        provider.sent = true
        await service.refresh(now: .now.addingTimeInterval(60))
        XCTAssertEqual(provider.count, 2)
        XCTAssertEqual(service.snapshot(for: entry)?.headlineLimit?.percentUsed, 20)
        service.stop()
    }
    func testRefreshIsDueShortlyAfterALimitResets() async {
        let entry = account("Work"), provider = UsageFixtureProvider(98, resetsIn: 120)
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in provider }
        _ = service.add(entry)
        var settings = service.settings
        settings.refreshMinutes = 30
        service.setSettings(settings)
        let start = Date.now
        service.setEnabled(true)
        await service.refresh()
        let next = service.nextRefresh(for: entry, now: start.addingTimeInterval(1))
        XCTAssertLessThan(next, start.addingTimeInterval(10 * 60), "Due at the reset, not 30 minutes later")
        XCTAssertGreaterThanOrEqual(next, start.addingTimeInterval(120), "Not before the reset itself")
        service.stop()
    }
    func testFastAccountIsShownBeforeASlowOneFinishes() async {
        let slow = account("Work"), fast = account("Personal")
        let slowProvider = UsageFixtureProvider(10, delay: .seconds(2)), fastProvider = UsageFixtureProvider(50)
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { a, _ in a.id == slow.id ? slowProvider : fastProvider }
        _ = service.add(slow)
        _ = service.add(fast)
        service.setEnabled(true)
        let deadline = Date.now.addingTimeInterval(1.5)
        while service.snapshot(for: fast) == nil, Date.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(service.snapshot(for: fast), "The fast account must not wait for the slow one")
        XCTAssertEqual(service.refreshing, [slow.id])
        await service.refresh()
        XCTAssertNotNil(service.snapshot(for: slow))
        XCTAssertTrue(service.refreshing.isEmpty)
        service.stop()
    }
    func testTimedOutRequestIsRetriedAtTheProviderMinimumNotTheInterval() async {
        let entry = account("Work"), provider = UsageFixtureProvider(20, status: .stale(reason: "Network unavailable — retrying"))
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in provider }
        _ = service.add(entry)
        var settings = service.settings
        settings.refreshMinutes = 30
        service.setSettings(settings)
        let start = Date.now
        service.setEnabled(true)
        await service.refresh()
        let next = service.nextRefresh(for: entry, now: start)
        XCTAssertLessThanOrEqual(next, start.addingTimeInterval(provider.minimumInterval + 5))
        service.stop()
    }
    func testSignInProblemsWaitForTheRegularInterval() async {
        let entry = account("Work"), provider = UsageFixtureProvider(20, status: .needsSignIn)
        provider.sent = false
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in provider }
        _ = service.add(entry)
        var settings = service.settings
        settings.refreshMinutes = 30
        service.setSettings(settings)
        service.setEnabled(true)
        await service.refresh()
        await service.refresh(now: .now.addingTimeInterval(120))
        XCTAssertEqual(provider.count, 1, "Credentials are not read again on every tick")
        service.stop()
    }
    func testAResetThatAlreadyPassedDoesNotShortenTheInterval() async {
        let entry = account("Work"), provider = UsageFixtureProvider(98, resetsIn: -600)
        let service = AIUsageService(defaults: defaults, cacheURL: nil) { _, _ in provider }
        _ = service.add(entry)
        var settings = service.settings
        settings.refreshMinutes = 30
        service.setSettings(settings)
        let start = Date.now
        service.setEnabled(true)
        await service.refresh()
        XCTAssertGreaterThanOrEqual(service.nextRefresh(for: entry, now: start), start.addingTimeInterval(29 * 60))
        service.stop()
    }
}
