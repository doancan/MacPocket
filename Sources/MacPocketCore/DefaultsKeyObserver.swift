import Combine
import Foundation

/// Tells settings listeners when the keys they read change. `UserDefaults` posts `didChangeNotification` for a
/// write to any key, so listeners that reloaded and decoded their settings on each one also ran for every
/// brightness or volume slider step and every page change. Each subscription here names the keys it reads and
/// is called only when one of them holds a different value than at its last call.
///
/// Key-value observing on `UserDefaults` cannot do this: the keys contain dots, which KVO reads as a key path.
/// Like the notification it relies on, this sees writes made by this process.
@MainActor
package final class DefaultsKeyObserver {
    package static let shared = DefaultsKeyObserver()

    private final class Subscription {
        let defaults: UserDefaults
        let keys: [String]
        var values: [String: NSObject]
        let changed: @MainActor () -> Void
        var delivering = false
        var pending = false

        init(defaults: UserDefaults, keys: [String], changed: @escaping @MainActor () -> Void) {
            self.defaults = defaults
            self.keys = keys
            self.changed = changed
            values = Self.read(keys, from: defaults)
        }

        static func read(_ keys: [String], from defaults: UserDefaults) -> [String: NSObject] {
            var values: [String: NSObject] = [:]
            for key in keys {
                if let value = defaults.object(forKey: key) as? NSObject { values[key] = value }
            }
            return values
        }
    }

    private let center: NotificationCenter
    private var subscriptions: [Int: Subscription] = [:]
    private var nextID = 0
    private var observer: NSObjectProtocol?

    package init(center: NotificationCenter = .default) {
        self.center = center
    }

    /// Calls `changed` on the main actor after a write that changes any of `keys` in `defaults`, until the
    /// returned value is cancelled or released.
    package func observe(_ keys: some Sequence<String>, in defaults: UserDefaults = .standard,
                         changed: @escaping @MainActor () -> Void) -> AnyCancellable {
        let id = add(Array(keys), defaults, changed)
        return AnyCancellable { [weak self] in Self.remove(id, from: self) }
    }

    /// The same changes as an async sequence, for a view's `.task`.
    package func changes(of keys: some Sequence<String>, in defaults: UserDefaults = .standard) -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = add(Array(keys), defaults) { continuation.yield() }
        continuation.onTermination = { [weak self] _ in Self.remove(id, from: self) }
        return stream
    }

    package var subscriptionCount: Int { subscriptions.count }

    private func add(_ keys: [String], _ defaults: UserDefaults, _ changed: @escaping @MainActor () -> Void) -> Int {
        nextID += 1
        subscriptions[nextID] = Subscription(defaults: defaults, keys: keys, changed: changed)
        if observer == nil {
            observer = center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.defaultsChanged() }
            }
        }
        return nextID
    }

    /// Cancellation may come from a deinit or a stream ending on another thread.
    private nonisolated static func remove(_ id: Int, from observer: DefaultsKeyObserver?) {
        guard let observer else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated { observer.remove(id) }
        } else {
            Task { @MainActor in observer.remove(id) }
        }
    }

    private func remove(_ id: Int) {
        subscriptions[id] = nil
        guard subscriptions.isEmpty, let observer else { return }
        center.removeObserver(observer)
        self.observer = nil
    }

    private func defaultsChanged() {
        for id in subscriptions.keys.sorted() {
            guard let subscription = subscriptions[id] else { continue }
            deliverIfChanged(subscription)
        }
    }

    /// A listener that writes defaults from its callback is not called again from inside that call; a change it
    /// causes to its own keys is delivered once the call returns.
    private func deliverIfChanged(_ subscription: Subscription) {
        let current = Subscription.read(subscription.keys, from: subscription.defaults)
        guard current != subscription.values else { return }
        subscription.values = current
        guard !subscription.delivering else { subscription.pending = true; return }
        subscription.delivering = true
        defer { subscription.delivering = false }
        repeat {
            subscription.pending = false
            subscription.changed()
        } while subscription.pending
    }
}

extension DefaultsKeyObserver {
    /// Keeps `owner[keyPath: keyPath]` equal to the value stored under `keys`. Settings › Import and Reset write the
    /// preferences directly; an owner that saves its whole in-memory copy on the next change would otherwise write
    /// the older value back over them. Only a value that differs is assigned, so the owner's own save reads back
    /// equal and changes nothing, and a value its stored form normalizes settles after one more save.
    package func follow<Owner: AnyObject, Value: Equatable>(
        _ keys: some Sequence<String>, in defaults: UserDefaults = .standard,
        into owner: Owner, _ keyPath: ReferenceWritableKeyPath<Owner, Value>,
        load: @escaping @MainActor (UserDefaults) -> Value
    ) -> AnyCancellable {
        observe(keys, in: defaults) { [weak owner] in
            guard let owner else { return }
            let stored = load(defaults)
            if owner[keyPath: keyPath] != stored { owner[keyPath: keyPath] = stored }
        }
    }
}
