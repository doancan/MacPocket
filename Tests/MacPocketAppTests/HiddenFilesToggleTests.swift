import XCTest
import MacPocketCore
@testable import MacPocketApp

private final class FakeStore: HiddenSettingsStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Any] = [:]
    var failWrites = false
    func read(_ key: String, domain: HiddenSettingDomain) -> Any? { lock.withLock { values[key] } }
    func write(_ value: HiddenSettingValue?, key: String, domain: HiddenSettingDomain) -> Bool {
        lock.withLock {
            guard !failWrites else { return false }
            if case let .bool(flag)? = value { values[key] = NSNumber(value: flag) } else { values[key] = nil }
            return true
        }
    }
    func external(_ flag: Bool, key: String) { lock.withLock { values[key] = NSNumber(value: flag) } }
}

private actor FakeRestarter: HiddenSettingsRestarting {
    private(set) var restarted: [HiddenSettingRestart] = []
    var fails = false
    var holds = false
    private var waiting: CheckedContinuation<Void, Never>?
    func setFails(_ value: Bool) { fails = value }
    func hold() { holds = true }
    func release() { holds = false; waiting?.resume(); waiting = nil }
    func restart(_ target: HiddenSettingRestart) async throws {
        if holds { await withCheckedContinuation { waiting = $0 } }
        if fails { throw HiddenSettingsError.invalidValue("restart") }
        restarted.append(target)
    }
}

/// The Quick Settings tile's "Gizli dosya ve klasörler" switch. It once read the Finder preference only when the tile was
/// created (so it went stale after Terminal or ⇧⌘. changed it), threw every failure away with `try?`, and force
/// unwrapped the setting lookup.
@MainActor final class HiddenFilesToggleTests: XCTestCase {
    private func fixture() throws -> (HiddenFilesToggle, FakeStore, FakeRestarter, HiddenSetting) {
        let setting = try XCTUnwrap(HiddenSetting.setting(id: "finder.AppleShowAllFiles"))
        let store = FakeStore(), restarter = FakeRestarter()
        let toggle = HiddenFilesToggle(service: HiddenSettingsService(store: store, restarter: restarter), setting: setting)
        return (toggle, store, restarter, setting)
    }

    func testTheSwitchStartsFromTheStoredValue() throws {
        let (toggle, _, _, _) = try fixture()
        XCTAssertFalse(toggle.isOn, "macOS hides them by default")
    }

    func testAChangeMadeElsewhereIsPickedUpOnReload() throws {
        let (toggle, store, _, setting) = try fixture()
        store.external(true, key: setting.key)
        XCTAssertFalse(toggle.isOn, "nothing re-read yet")
        toggle.reload()
        XCTAssertTrue(toggle.isOn)
    }

    func testTurningItOnWritesAndRestartsFinder() async throws {
        let (toggle, _, restarter, _) = try fixture()
        await toggle.set(true)
        XCTAssertTrue(toggle.isOn)
        XCTAssertNil(toggle.failure)
        let restarted = await restarter.restarted
        XCTAssertEqual(restarted, [.finder])
    }

    func testAWriteThatFailsIsReportedAndTheSwitchGoesBack() async throws {
        let (toggle, store, _, _) = try fixture()
        store.failWrites = true
        await toggle.set(true)
        XCTAssertFalse(toggle.isOn, "what is really stored")
        XCTAssertEqual(toggle.failure, String(localized: "Ayar kaydedilemedi."))
    }

    func testAFinderThatWillNotRestartIsReportedWhileTheValueStaysStored() async throws {
        let (toggle, _, restarter, _) = try fixture()
        await restarter.setFails(true)
        await toggle.set(true)
        XCTAssertTrue(toggle.isOn, "the preference was written")
        XCTAssertEqual(toggle.failure, String(localized: "Ayar kaydedildi ama Finder yeniden başlatılamadı; değişiklik Finder yeniden açılınca görünür."))
    }

    func testTheNextSuccessClearsTheError() async throws {
        let (toggle, store, _, _) = try fixture()
        store.failWrites = true
        await toggle.set(true)
        XCTAssertNotNil(toggle.failure)
        store.failWrites = false
        await toggle.set(true)
        XCTAssertNil(toggle.failure)
        XCTAssertTrue(toggle.isOn)
    }

    func testASecondTapWhileApplyingIsIgnored() async throws {
        let (toggle, _, restarter, _) = try fixture()
        await restarter.hold()
        let first = Task { await toggle.set(true) }
        for _ in 0..<200 where !toggle.applying { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(toggle.applying)
        await toggle.set(false)
        await restarter.release()
        await first.value
        XCTAssertTrue(toggle.isOn, "the second tap did nothing")
        let restarted = await restarter.restarted
        XCTAssertEqual(restarted, [.finder], "Finder restarted once, not twice")
    }
}
