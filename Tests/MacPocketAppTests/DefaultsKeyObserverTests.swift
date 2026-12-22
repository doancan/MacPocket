import Combine
import MacPocketCore
import MacPocketTestSupport
import XCTest
@testable import MacPocketApp

@MainActor
final class DefaultsKeyObserverTests: XCTestCase {
    private var defaults: UserDefaults!
    private var observer: DefaultsKeyObserver!

    override func setUp() async throws {
        try await super.setUp()
        defaults = temporaryDefaults()
        observer = DefaultsKeyObserver()
    }

    func testOnlyAChangeToAnObservedKeyCalls() {
        var calls = 0
        let token = observer.observe(["MacPocket.watched"], in: defaults) { calls += 1 }
        defaults.set(0.5, forKey: "MacPocket.brightness")
        defaults.set(0.6, forKey: "MacPocket.brightness")
        XCTAssertEqual(calls, 0, "a write to another key")
        defaults.set(true, forKey: "MacPocket.watched")
        XCTAssertEqual(calls, 1, "delivered while the write returns, as the notification was")
        defaults.set(true, forKey: "MacPocket.watched")
        XCTAssertEqual(calls, 1, "the same value written again")
        defaults.removeObject(forKey: "MacPocket.watched")
        XCTAssertEqual(calls, 2, "a removal")
        token.cancel()
        defaults.set(false, forKey: "MacPocket.watched")
        XCTAssertEqual(calls, 2, "nothing after cancelling")
        XCTAssertEqual(observer.subscriptionCount, 0)
    }

    func testTheSameKeyInOtherDefaultsIsNotTheObservedOne() {
        var calls = 0
        let other = temporaryDefaults()
        let token = observer.observe(["MacPocket.watched"], in: defaults) { calls += 1 }
        other.set(true, forKey: "MacPocket.watched")
        XCTAssertEqual(calls, 0)
        withExtendedLifetime(token) {}
    }

    /// A listener that writes its own keys from the callback (`ModuleLifecycle.reconcile` does) is called again
    /// after it returns, not from inside itself.
    func testAWriteFromTheCallbackIsDeliveredAfterIt() {
        var depth = 0, calls = 0
        let token = observer.observe(["MacPocket.a"], in: defaults) { [defaults] in
            depth += 1
            defer { depth -= 1 }
            XCTAssertEqual(depth, 1)
            calls += 1
            if calls == 1 { defaults?.set(2, forKey: "MacPocket.a") }
        }
        defaults.set(1, forKey: "MacPocket.a")
        XCTAssertEqual(calls, 2)
        withExtendedLifetime(token) {}
    }

    /// The editor sheet follows changes in a `.task`; closing it cancels the task and ends the subscription.
    func testCancellingTheReadingTaskEndsTheSubscription() async {
        var received = 0
        let reader = Task { @MainActor [observer, defaults] in
            for await _ in observer!.changes(of: ["MacPocket.watched"], in: defaults!) { received += 1 }
        }
        for _ in 0..<100 where observer.subscriptionCount == 0 { try? await Task.sleep(for: .milliseconds(10)) }
        defaults.set(true, forKey: "MacPocket.watched")
        for _ in 0..<100 where received == 0 { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(received, 1)
        reader.cancel()
        await reader.value
        for _ in 0..<100 where observer.subscriptionCount > 0 { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(observer.subscriptionCount, 0)
    }

    /// The menu bar settings reload for every setting the Settings window saves, and for nothing else.
    func testMenuBarSettingsReloadOnlyForTheirOwnKeys() {
        var preferences = MenuBarPreferences.load(from: defaults)
        preferences.save(to: defaults)
        var reloads = 0
        let token = observer.observe(MenuBarPreferences.storageKeys, in: defaults) { reloads += 1 }
        defaults.set(0.4, forKey: "MacPocket.monitorVolume")
        LaunchDestination(page: .performance, performanceTab: .cpu).remember(in: defaults)
        XCTAssertEqual(reloads, 0)
        preferences.layout = preferences.layout == .grouped ? .separate : .grouped
        preferences.save(to: defaults)
        XCTAssertEqual(reloads, 1)
        preferences.enabled.formSymmetricDifference([.weather])
        preferences.save(to: defaults)
        XCTAssertEqual(reloads, 2)
        var cpu = preferences.settings(for: .cpu)
        cpu.showLabel.toggle()
        preferences.modules[.cpu] = cpu
        preferences.save(to: defaults)
        XCTAssertEqual(reloads, 3)
        withExtendedLifetime(token) {}
    }

    /// `follow` assigns the stored value when it differs, and only then; it stops with its owner.
    func testFollowAssignsOnlyADifferentStoredValue() {
        final class Owner {
            var assignments = 0
            var value = 0 { didSet { assignments += 1 } }
        }
        var owner: Owner? = Owner()
        let load: @MainActor (UserDefaults) -> Int = { $0.integer(forKey: "MacPocket.followed") }
        let token = observer.follow(["MacPocket.followed"], in: defaults, into: owner!, \.value, load: load)
        defaults.set(3, forKey: "MacPocket.followed")
        XCTAssertEqual(owner?.value, 3)
        XCTAssertEqual(owner?.assignments, 1)
        owner?.value = 4
        defaults.set(4, forKey: "MacPocket.followed")
        XCTAssertEqual(owner?.assignments, 2, "the owner's own save reads back equal and is not assigned again")
        owner = nil
        defaults.set(5, forKey: "MacPocket.followed")
        withExtendedLifetime(token) {}
    }
}
