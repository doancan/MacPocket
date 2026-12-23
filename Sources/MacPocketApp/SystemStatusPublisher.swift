import Foundation
import MacPocketCore
import MacPocketShared
import OSLog
import WidgetKit

/// Hands the Mac Status widget the readings the app takes anyway. While no such widget is on the desktop nothing is
/// written and nothing is reloaded; only the last hours' averages are kept, so a new widget starts with a trend.
@MainActor
final class SystemStatusPublisher {
    /// What the publisher asks of the system; tests replace it.
    struct Environment {
        /// Whether the widget is in use; nil when macOS did not answer.
        var isInstalled: @MainActor () async -> Bool?
        var write: @Sendable (SystemStatusSnapshot) async throws -> Void
        var writeNow: @MainActor (SystemStatusSnapshot) throws -> Void
        var reload: @MainActor () -> Void

        static let live = storing(
            isInstalled: {
                guard let widgets = try? await WidgetCenter.shared.currentConfigurations() else { return nil }
                return widgets.contains { $0.kind == SystemStatusSnapshot.widgetKind }
            },
            reload: { WidgetCenter.shared.reloadTimelines(ofKind: SystemStatusSnapshot.widgetKind) },
            store: { try $0.write(to: SystemStatusSnapshot.fileURL) })

        /// `store` puts a snapshot in the widget's file, one after the other: a write on its way when the app quits
        /// ends before the last one, instead of replacing it.
        static func storing(isInstalled: @escaping @MainActor () async -> Bool?, reload: @escaping @MainActor () -> Void,
                            store: @escaping @Sendable (SystemStatusSnapshot) throws -> Void) -> Environment {
            let queue = DispatchQueue(label: "MacPocket.systemStatus.write", qos: .utility)
            return Environment(
                isInstalled: isInstalled,
                write: { snapshot in
                    try await withCheckedThrowingContinuation { continuation in
                        queue.async { continuation.resume(with: Result { try store(snapshot) }) }
                    }
                },
                writeNow: { snapshot in try queue.sync { try store(snapshot) } },
                reload: reload)
        }
    }

    /// How soon a widget added to the desktop is noticed.
    static let installedCheckInterval: TimeInterval = 60
    /// Between reloads the file stays this fresh, for the widget's own refresh.
    static let writeInterval: TimeInterval = 5 * 60

    private let environment: Environment
    private let logger = Logger(subsystem: PocketIdentity.appBundleIdentifier, category: "system-status-widget")
    private var history = SystemStatusHistory()
    private var latest: SystemStatusSnapshot?
    private var installed = false
    private var installedChecked: Date?
    private var written: Date?
    private var shown: SystemStatusSnapshot?
    private var reloaded: Date?

    init(environment: Environment = .live) { self.environment = environment }

    /// Called after each refresh with the readings it took.
    func publish(_ system: SystemSnapshot, awake: AwakeSession?) async {
        let readings = SystemStatusSnapshot(system: system, awake: awake, history: [])
        if latest?.date != readings.date { history.add(readings) }
        var snapshot = readings
        snapshot.history = history.samples
        await deliver(snapshot, now: system.capturedAt)
    }

    /// Called on each tick while monitoring is paused: the widget says so instead of showing old readings as new.
    func pause(now: Date = Date()) async {
        guard var snapshot = latest else { return }
        snapshot.monitoring = .paused
        await deliver(snapshot, now: now)
    }

    /// Called as the app quits, when nothing can be awaited any more.
    func stop() {
        guard installed, var snapshot = latest else { return }
        snapshot.monitoring = .stopped
        do {
            try environment.writeNow(snapshot)
            environment.reload()
        } catch { report(error) }
    }

    private func deliver(_ snapshot: SystemStatusSnapshot, now: Date) async {
        latest = snapshot
        await checkInstalled(now: now)
        guard installed else { return }
        let reloads = SystemStatusReloadPolicy.reloads(from: shown, reloaded: reloaded, to: snapshot, now: now)
        guard reloads || isDue(written, after: Self.writeInterval, now: now) else { return }
        do { try await environment.write(snapshot) } catch {
            report(error)
            return
        }
        written = now
        guard reloads else { return }
        shown = snapshot
        reloaded = now
        environment.reload()
    }

    private func checkInstalled(now: Date) async {
        guard isDue(installedChecked, after: Self.installedCheckInterval, now: now) else { return }
        installedChecked = now
        // Without an answer the widget may be there: keep it supplied.
        let answer = await environment.isInstalled() ?? true
        // A widget that was just added has drawn nothing yet.
        if answer, !installed { shown = nil }
        installed = answer
    }

    private func isDue(_ last: Date?, after interval: TimeInterval, now: Date) -> Bool {
        guard let last else { return true }
        let elapsed = now.timeIntervalSince(last)
        return elapsed >= interval || elapsed < 0
    }

    private func report(_ error: any Error) {
        logger.error("Could not write the widget's readings: \(error.localizedDescription, privacy: .public)")
    }
}
