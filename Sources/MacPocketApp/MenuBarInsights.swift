import AppKit
import MacPocketCore
import MacPocketProcesses
import Observation
import os
import MacPocketShared

/// The disk trend, the event timeline and the health report behind the menu bar's Overview, Health and
/// Events pages. Fed with every snapshot by the status item controller; persisted to Application Support so
/// the disk forecast and the timeline survive relaunches.
@MainActor @Observable
final class MenuBarInsights {
    static let shared = MenuBarInsights()

    private(set) var history = MetricHistory()
    private(set) var events = SystemEventLog()
    /// Days until the startup disk is full at the pace of the last week; nil while there is no shrinking
    /// trend. Kept with `history`, so the regression runs once per change rather than once per reader.
    private(set) var diskDaysLeft: Double?

    @ObservationIgnored private var detector = SystemEventDetector()
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let logger = Logger(subsystem: "com.doancan.MacPocket", category: "MenuBarInsights")
    /// Every write goes through this queue in order, so an earlier background save can never land after a later
    /// one (such as the save at quit) and put an older history back on disk.
    @ObservationIgnored private let writes = DispatchQueue(label: "com.doancan.MacPocket.menuBarInsights.writes", qos: .utility)

    /// Writes are batched: the history changes every second, and a lost few minutes after a crash is
    /// acceptable.
    private static let saveInterval: TimeInterval = 300

    init(directory: URL? = nil) {
        self.directory = directory ?? PocketIdentity.supportDirectory
        history = load(MetricHistory.self, "metric-history.json") ?? MetricHistory()
        diskDaysLeft = Self.daysUntilFull(history)
        events = load(SystemEventLog.self, "system-events.json") ?? SystemEventLog()
        observeWorkspace()
    }

    func record(_ snapshot: SystemSnapshot) {
        // Recorded into a copy: an in-place mutation would redraw every reader of the trend even when the free
        // space is the same as in the last sample.
        var updated = history
        updated.record(MetricPoint(snapshot))
        if updated != history {
            history = updated
            let days = Self.daysUntilFull(updated)
            if days != diskDaysLeft { diskDaysLeft = days }
        }
        // Appending even nothing writes `events`, which redraws every menu bar item and the open Events views.
        let newEvents = detector.events(from: snapshot)
        if !newEvents.isEmpty { events.append(newEvents, now: snapshot.capturedAt) }
        // abs: after the clock is set back, saving must not pause until it catches up with the last save.
        if abs(snapshot.capturedAt.timeIntervalSince(lastSave)) >= Self.saveInterval { save(now: snapshot.capturedAt) }
    }

    private static func daysUntilFull(_ history: MetricHistory) -> Double? {
        DiskForecast.daysUntilFull(history.points.compactMap { point in point.diskFree.map { (point.date, $0) } })
    }

    func health(_ snapshot: SystemSnapshot, model: PocketModel) -> HealthReport {
        SystemHealth.evaluate(snapshot, busiestProcess: ProcessCPUUsers.busiestName(own: model.processes, otherUsers: model.otherUserProcesses),
                              diskDaysLeft: diskDaysLeft)
    }

    func save(now: Date = Date()) {
        lastSave = now
        let history = history, events = events, directory = directory, logger = logger
        writes.async { Self.write(history: history, events: events, to: directory, logger: logger) }
    }

    /// At quit the write cannot wait for a background task, which the exiting process would cut short. It still
    /// queues behind any save in flight, so the newest history is the one left on disk.
    func saveBeforeQuitting() {
        let history = history, events = events, directory = directory, logger = logger
        writes.sync { Self.write(history: history, events: events, to: directory, logger: logger) }
    }

    private nonisolated static func write(history: MetricHistory, events: SystemEventLog, to directory: URL, logger: Logger) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(history).write(to: directory.appendingPathComponent("metric-history.json"), options: .atomic)
            try JSONEncoder().encode(events).write(to: directory.appendingPathComponent("system-events.json"), options: .atomic)
        } catch {
            logger.error("Saving menu bar insights failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func load<Value: Decodable>(_ type: Value.Type, _ name: String) -> Value? {
        let url = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: Data(contentsOf: url))
        } catch {
            // An unreadable file starts a fresh history rather than blocking the menu bar.
            logger.error("Discarding unreadable \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Sleep, wake and disks come from the workspace, not from snapshots (nothing samples while the Mac
    /// sleeps).
    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        // Only the volume name crosses into the main actor; the notification itself is not Sendable.
        func on(_ name: Notification.Name, _ handle: @escaping @MainActor (_ volume: String?) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                let volume = note.userInfo?[NSWorkspace.localizedVolumeNameUserInfoKey] as? String
                MainActor.assumeIsolated { handle(volume) }
            })
        }
        on(NSWorkspace.willSleepNotification) { [weak self] _ in
            self?.events.append([SystemEvent(date: Date(), kind: .sleep)], now: Date())
            self?.save()
        }
        on(NSWorkspace.didWakeNotification) { [weak self] _ in
            self?.events.append([SystemEvent(date: Date(), kind: .wake)], now: Date())
        }
        on(NSWorkspace.didMountNotification) { [weak self] volume in
            self?.events.append([SystemEvent(date: Date(), kind: .diskMounted, detail: volume)], now: Date())
        }
        on(NSWorkspace.didUnmountNotification) { [weak self] volume in
            self?.events.append([SystemEvent(date: Date(), kind: .diskUnmounted, detail: volume)], now: Date())
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MenuBarInsights.shared.saveBeforeQuitting() }
        })
    }
}
