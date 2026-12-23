import Foundation
import MacPocketShared
import WidgetKit

/// Whether the readings may be shown as current.
enum SystemStatusFreshness: Equatable, Sendable {
    case current
    /// No newer reading arrived although one should have: MacPocket crashed, or the clock changed.
    case outdated
    case paused
    case appClosed

    init(snapshot: SystemStatusSnapshot, at date: Date) {
        self = switch snapshot.monitoring {
        case .stopped: .appClosed
        case .paused: .paused
        case .active: SystemStatusProvider.isCurrent(snapshot, at: date) ? .current : .outdated
        }
    }
}

public struct SystemStatusEntry: TimelineEntry {
    public let date: Date
    public let configuration: SystemStatusConfigurationIntent
    public let snapshot: SystemStatusSnapshot?

    public init(date: Date, configuration: SystemStatusConfigurationIntent, snapshot: SystemStatusSnapshot?) {
        self.date = date; self.configuration = configuration; self.snapshot = snapshot
    }
}

/// Reads the file MacPocket keeps up to date while this widget is on the desktop. The widget measures nothing.
public struct SystemStatusProvider: AppIntentTimelineProvider {
    /// The app asks for a reload when something changed; this only catches a request macOS dropped.
    static let refreshInterval: TimeInterval = 30 * 60
    /// Longer than the refresh interval, so an ordinary wait never marks readings as old.
    static let currentFor: TimeInterval = 45 * 60
    /// How far ahead of this Mac's clock a reading may be and still count as taken now.
    private static let clockTolerance: TimeInterval = 60

    private let load: @Sendable () -> SystemStatusSnapshot?

    public init(load: @escaping @Sendable () -> SystemStatusSnapshot? = {
        SystemStatusSnapshot.realHomeFileURL().flatMap { SystemStatusSnapshot.load(fromFile: $0) }
    }) { self.load = load }

    public func placeholder(in context: Context) -> SystemStatusEntry {
        sampleEntry(for: SystemStatusConfigurationIntent(), now: Date())
    }

    public func snapshot(for configuration: SystemStatusConfigurationIntent, in context: Context) async -> SystemStatusEntry {
        snapshotEntry(for: configuration, isPreview: context.isPreview, now: Date())
    }

    public func timeline(for configuration: SystemStatusConfigurationIntent, in context: Context) async -> Timeline<SystemStatusEntry> {
        timeline(for: configuration, now: Date())
    }

    // The context cannot be built outside WidgetKit, so the decisions live here where they can be tested.

    func snapshotEntry(for configuration: SystemStatusConfigurationIntent, isPreview: Bool, now: Date) -> SystemStatusEntry {
        isPreview ? sampleEntry(for: configuration, now: now)
                  : SystemStatusEntry(date: now, configuration: configuration, snapshot: load())
    }

    /// The readings now, and the same ones again at each moment they change meaning without the app's help: when a
    /// Keep Awake session ends, and when they are too old to pass for current ones.
    func timeline(for configuration: SystemStatusConfigurationIntent, now: Date) -> Timeline<SystemStatusEntry> {
        let snapshot = load()
        var dates = [now]
        if let snapshot, snapshot.monitoring == .active, Self.isCurrent(snapshot, at: now) {
            let outdated = snapshot.date.addingTimeInterval(Self.currentFor)
            if let end = snapshot.keepAwake?.endsAt, end > now, end < outdated { dates.append(end) }
            dates.append(outdated)
        }
        return Timeline(entries: dates.map { SystemStatusEntry(date: $0, configuration: configuration, snapshot: snapshot) },
                        policy: .after(now.addingTimeInterval(Self.refreshInterval)))
    }

    static func isCurrent(_ snapshot: SystemStatusSnapshot, at date: Date) -> Bool {
        let age = date.timeIntervalSince(snapshot.date)
        return age >= -clockTolerance && age < currentFor
    }

    /// Example readings for the widget gallery and the placeholder.
    func sampleEntry(for configuration: SystemStatusConfigurationIntent, now: Date) -> SystemStatusEntry {
        let processor: [Double] = [18, 22, 20, 31, 46, 52, 38, 27, 24, 33, 41, 36, 29, 25, 34]
        let history = processor.enumerated().map { index, value in
            SystemStatusSnapshot.Sample(date: now.addingTimeInterval(Double(index - processor.count + 1) * 720), processorPercent: value,
                                        memoryPercent: 55 + value / 8, batteryPercent: 100 - Double(index) * 1.2,
                                        networkBytesPerSecond: value * 30_000, celsius: 42 + value / 3)
        }
        return SystemStatusEntry(date: now, configuration: configuration, snapshot: SystemStatusSnapshot(
            date: now, processorPercent: 34,
            memory: .init(usedBytes: 10_200_547_328, totalBytes: 17_179_869_184, level: .normal),
            disk: .init(freeBytes: 312_000_000_000, totalBytes: 994_000_000_000, level: .normal),
            battery: .init(percent: 83, charging: false, level: .normal),
            network: .init(receivedBytesPerSecond: 1_240_000, sentBytesPerSecond: 86_000),
            temperature: .init(celsius: 53, level: .normal), fan: .init(rpm: 1_480, fraction: 0.25),
            keepAwake: .init(active: false, endsAt: nil), uptimeSeconds: 273_600, history: history))
    }
}
