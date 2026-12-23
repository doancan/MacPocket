import AppKit
import MacPocketShared
import SwiftUI
import Testing
import WidgetKit
@testable import MacPocketWidgetUI

@Suite struct SystemStatusSnapshotTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private var full: SystemStatusSnapshot {
        SystemStatusSnapshot(
            date: now, processorPercent: 34, memory: .init(usedBytes: 8, totalBytes: 16, level: .normal),
            disk: .init(freeBytes: 5, totalBytes: 100, level: .critical), battery: .init(percent: 15, charging: true, level: .warning),
            network: .init(receivedBytesPerSecond: 1_000, sentBytesPerSecond: 20), temperature: .init(celsius: 53, level: .normal),
            fan: .init(rpm: 1_480, fraction: 0.25), keepAwake: .init(active: true, endsAt: now.addingTimeInterval(600)), uptimeSeconds: 273_600,
            history: [.init(date: now, processorPercent: 1, memoryPercent: 2, batteryPercent: 3, networkBytesPerSecond: 4, celsius: 5)])
    }

    private func edited(_ change: (inout [String: Any]) -> Void) throws -> SystemStatusSnapshot? {
        var object = try #require(JSONSerialization.jsonObject(with: full.encoded()) as? [String: Any])
        change(&object)
        return SystemStatusSnapshot.decoded(from: try JSONSerialization.data(withJSONObject: object))
    }

    @Test func theFileTheAppWritesIsExactlyWhatTheWidgetReads() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "status-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "system-status.json")
        #expect(SystemStatusSnapshot.load(fromFile: file) == nil)
        try full.write(to: file)
        #expect(SystemStatusSnapshot.load(fromFile: file) == full)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["system-status.json"])
    }

    /// The file is readable by every program of the user. A new key here needs a look at what it gives away.
    @Test func theFileHoldsTheseKeysAndNoOthers() throws {
        var keys: Set<String> = []
        func collect(_ value: Any, path: String) {
            if let object = value as? [String: Any] {
                for (key, value) in object { collect(value, path: path.isEmpty ? key : "\(path).\(key)") }
            } else if let list = value as? [Any] {
                for value in list { collect(value, path: path) }
            } else {
                keys.insert(path)
            }
        }
        collect(try JSONSerialization.jsonObject(with: full.encoded()), path: "")
        #expect(keys == [
            "version", "date", "monitoring", "processorPercent", "memory.usedBytes", "memory.totalBytes", "memory.level",
            "disk.freeBytes", "disk.totalBytes", "disk.level", "battery.percent", "battery.charging", "battery.level",
            "network.receivedBytesPerSecond", "network.sentBytesPerSecond", "temperature.celsius", "temperature.level", "fan.rpm", "fan.fraction",
            "keepAwake.active", "keepAwake.endsAt", "uptimeSeconds", "history.date", "history.processorPercent", "history.memoryPercent",
            "history.batteryPercent", "history.networkBytesPerSecond", "history.celsius",
        ])
    }

    @Test func anUnreadableFileIsNoSnapshot() throws {
        let data = try full.encoded()
        #expect(SystemStatusSnapshot.decoded(from: Data()) == nil)
        #expect(SystemStatusSnapshot.decoded(from: data.prefix(data.count / 2)) == nil)
        #expect(SystemStatusSnapshot.decoded(from: Data(repeating: 0x20, count: SystemStatusSnapshot.maximumFileBytes) + data) == nil, "too large")
        #expect(SystemStatusSnapshot.decoded(from: Data(#"{"version":1,"date":"2027-01-15T08:00:00Z","processorPercent":NaN}"#.utf8)) == nil)
        #expect(try edited { $0["version"] = 2 } == nil, "a newer MacPocket may mean something else by the same keys")
        #expect(try edited { $0["memory"] = "full" } == nil)
        #expect(try edited { _ in } == full)
    }

    @Test func anImpossibleValueIsLeftOutAndTheOthersStay() throws {
        let snapshot = try #require(try edited {
            $0["processorPercent"] = 140
            $0["memory"] = ["usedBytes": 10, "totalBytes": 0]
            $0["disk"] = ["freeBytes": 200, "totalBytes": 100]
            $0["battery"] = ["percent": -1, "charging": false]
            $0["temperature"] = ["celsius": 900]
            $0["fan"] = ["rpm": 1_200, "fraction": 7]
            $0["uptimeSeconds"] = -5
        })
        #expect(snapshot.processorPercent == nil && snapshot.memory == nil && snapshot.disk == nil && snapshot.battery == nil)
        #expect(snapshot.temperature == nil && snapshot.uptimeSeconds == nil)
        #expect(snapshot.fan == .init(rpm: 1_200, fraction: nil))
        #expect(snapshot.network == full.network)
    }

    @Test func aReadingThatIsNotANumberDoesNotStopTheFile() throws {
        let snapshot = SystemStatusSnapshot(date: now, processorPercent: .nan, network: .init(receivedBytesPerSecond: .infinity, sentBytesPerSecond: 0),
                                            temperature: .init(celsius: 50, level: nil))
        let read = try #require(SystemStatusSnapshot.decoded(from: snapshot.encoded()))
        #expect(read.processorPercent == nil && read.network == nil && read.temperature?.celsius == 50)
    }

    @Test func aLongHistoryKeepsItsNewestPoints() throws {
        var snapshot = full
        snapshot.history = (0..<100).map {
            .init(date: now.addingTimeInterval(Double($0)), processorPercent: Double($0), memoryPercent: nil, batteryPercent: nil,
                  networkBytesPerSecond: nil, celsius: nil)
        }
        let history = try #require(SystemStatusSnapshot.decoded(from: snapshot.encoded())).history
        #expect(history.count == SystemStatusSnapshot.maximumSamples && history.last?.processorPercent == 99)
    }

    @Test func aTapLeadsBackToItsReadingInTheSameAppOnly() throws {
        let release = "com.doancan.MacPocket", dev = "com.doancan.MacPocket.dev"
        for reading in SystemStatusReading.allCases {
            let url = try #require(SystemStatusLink.url(for: reading, bundleIdentifier: dev))
            #expect(SystemStatusLink.destination(of: url, bundleIdentifier: dev) == .reading(reading))
            #expect(SystemStatusLink.destination(of: url, bundleIdentifier: release) == nil)
        }
        let overview = try #require(SystemStatusLink.url(for: nil, bundleIdentifier: release))
        #expect(SystemStatusLink.destination(of: overview, bundleIdentifier: release) == .overview)
        let unknown = try #require(URL(string: "\(release)://system-status/gravity"))
        #expect(SystemStatusLink.destination(of: unknown, bundleIdentifier: release) == .overview)
        for address in ["file:///tmp/a.rar", "\(release)://other/disk", "https://system-status/disk"] {
            #expect(SystemStatusLink.destination(of: try #require(URL(string: address)), bundleIdentifier: release) == nil)
        }
    }
}

@MainActor
@Suite struct SystemStatusWidgetTests {
    private let now = SystemStatusRenderTests.now
    private var sample: SystemStatusSnapshot { SystemStatusRenderTests.sample }

    private func timeline(_ snapshot: SystemStatusSnapshot?) -> Timeline<SystemStatusEntry> {
        SystemStatusProvider(load: { snapshot }).timeline(for: SystemStatusConfigurationIntent(), now: now)
    }

    // MARK: Places

    private func readings(_ slots: [SystemStatusSlot], _ family: WidgetFamily = .systemLarge, in snapshot: SystemStatusSnapshot? = nil) -> [SystemStatusReading] {
        SystemStatusPresentation.readings(slots: slots, capacity: SystemStatusPresentation.capacity(of: family), snapshot: snapshot ?? sample)
    }

    @Test func anUneditedWidgetIsFullInEverySize() {
        let slots = SystemStatusConfigurationIntent().slots
        #expect(slots == Array(repeating: .automatic, count: 6))
        #expect(readings(slots, .systemSmall) == [.processor, .memory, .disk])
        #expect(readings(slots, .systemMedium) == [.processor, .memory, .disk, .battery])
        #expect(readings(slots) == [.processor, .memory, .disk, .battery, .network, .temperature])
    }

    @Test func aMacWithoutABatteryShowsTheNextReadingInstead() {
        var desktop = sample
        desktop.battery = nil
        #expect(readings([.automatic, .automatic, .automatic, .automatic], .systemMedium, in: desktop) == [.processor, .memory, .disk, .network])
    }

    @Test func chosenReadingsKeepTheirPlacesAndAutomaticOnesFillTheRest() {
        #expect(readings([.fan, .automatic, .processor, .automatic, .nothing, .uptime]) == [.fan, .memory, .processor, .disk, .uptime])
        #expect(readings([.disk, .disk, .disk], .systemSmall) == [.disk, .processor, .memory], "a repeated choice shows something new")
        #expect(readings([.nothing, .nothing, .nothing], .systemSmall).isEmpty)
        #expect(readings([.automatic, .automatic, .automatic, .processor], .systemSmall) == [.processor, .memory, .disk],
                "a place this size does not have holds nothing back")
    }

    @Test func aChosenReadingTheMacDoesNotHaveSaysSo() {
        var fanless = sample
        fanless.fan = nil
        #expect(readings([.fan], in: fanless) == [.fan])
        let item = SystemStatusPresentation.item(.fan, in: fanless, at: now, text: SystemStatusText(locale: Locale(identifier: "tr")))
        #expect(item.value == nil && item.fraction == nil && item.spoken == "Fan, Ölçüm yok")
    }

    // MARK: Time

    @Test func readingsStopPassingForCurrentWithoutTheAppsHelp() {
        let entries = timeline(sample).entries
        #expect(entries.map(\.date) == [now, now.addingTimeInterval(SystemStatusProvider.currentFor)])
        #expect(entries.map { SystemStatusFreshness(snapshot: sample, at: $0.date) } == [.current, .outdated])
        #expect(String(describing: timeline(sample).policy)
            == String(describing: TimelineReloadPolicy.after(now.addingTimeInterval(SystemStatusProvider.refreshInterval))))
    }

    @Test func aKeepAwakeSessionEndsOnTimeInTheWidget() throws {
        var awake = sample
        let end = now.addingTimeInterval(600)
        awake.keepAwake = .init(active: true, endsAt: end)
        let entries = timeline(awake).entries
        #expect(entries.map(\.date) == [now, end, now.addingTimeInterval(SystemStatusProvider.currentFor)])
        let text = SystemStatusText(locale: Locale(identifier: "tr"))
        #expect(SystemStatusPresentation.item(.keepAwake, in: awake, at: now, text: text).value == "Açık")
        #expect(SystemStatusPresentation.item(.keepAwake, in: awake, at: end, text: text).value == "Kapalı")
    }

    @Test func oldFutureAndStoppedReadingsAreNeverCurrent() {
        func freshness(_ offset: TimeInterval, _ monitoring: SystemStatusSnapshot.Monitoring = .active) -> SystemStatusFreshness {
            SystemStatusFreshness(snapshot: SystemStatusSnapshot(date: now.addingTimeInterval(offset), monitoring: monitoring), at: now)
        }
        #expect(freshness(0) == .current && freshness(-44 * 60) == .current)
        #expect(freshness(-45 * 60) == .outdated && freshness(-86_400) == .outdated)
        #expect(freshness(3_600) == .outdated, "the clock was set back")
        #expect(freshness(0, .paused) == .paused && freshness(0, .stopped) == .appClosed)
        var closed = sample
        closed.monitoring = .stopped
        #expect(timeline(closed).entries.count == 1)
    }

    @Test func withoutAFileNothingIsInventedAndOnlyTheGalleryShowsAnExample() {
        #expect(timeline(nil).entries.map(\.snapshot) == [nil])
        let provider = SystemStatusProvider(load: { nil }), configuration = SystemStatusConfigurationIntent()
        #expect(provider.snapshotEntry(for: configuration, isPreview: false, now: now).snapshot == nil)
        #expect(provider.snapshotEntry(for: configuration, isPreview: true, now: now).snapshot != nil)
    }

    // MARK: Words and charts

    @Test func everyReadingIsSpokenWithItsWarning() throws {
        let text = try SystemStatusRenderTests.text("en"), busy = SystemStatusRenderTests.busy
        func spoken(_ reading: SystemStatusReading) -> String { SystemStatusPresentation.item(reading, in: busy, at: now, text: text).spoken }
        #expect(spoken(.processor) == "CPU, 100%, in use")
        #expect(spoken(.memory) == "Memory, 97%, 62 GB of 64 GB, Warning")
        #expect(spoken(.disk) == "Free Space, 18.4 GB, of 494 GB, Critical")
        #expect(spoken(.network) == "Network, receiving 112.4 MB/s, sending 24.8 MB/s")
        #expect(spoken(.temperature) == "Temperature, 101 °C, hottest sensor, Critical")
        #expect(spoken(.uptime) == "Uptime, 3 days, 4 hours")
    }

    @Test func theWidgetSpeaksEnglishThroughout() throws {
        let english = try SystemStatusRenderTests.text("en"), turkish = SystemStatusText(locale: Locale(identifier: "en_US"))
        for reading in SystemStatusReading.allCases where reading != .fan {
            #expect(SystemStatusPresentation.name(of: reading, text: english) != SystemStatusPresentation.name(of: reading, text: turkish))
        }
        for reading in SystemStatusReading.allCases {
            let detail = SystemStatusPresentation.item(reading, in: SystemStatusRenderTests.busy, at: now, text: english).detail
            let original = SystemStatusPresentation.item(reading, in: SystemStatusRenderTests.busy, at: now, text: turkish).detail
            #expect(detail != original, "\(reading)")
        }
        for freshness in [SystemStatusFreshness.outdated, .paused, .appClosed] {
            #expect(SystemStatusPresentation.notice(freshness, text: english) != SystemStatusPresentation.notice(freshness, text: turkish))
        }
    }

    @Test func clockTimesAre24HourInEveryLanguage() throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 17, minute: 5)))
        for language in ["tr", "en"] {
            let text = try SystemStatusRenderTests.text(language)
            #expect(text.moment(date, now: date) == "17:05")
            #expect(text.moment(date, now: date.addingTimeInterval(86_400)).hasSuffix(" 17:05"))
        }
    }

    @Test func aTrendNeedsTwoPointsAndBreaksWhereTheMacSlept() throws {
        var snapshot = sample
        snapshot.history = Array(sample.history.prefix(1))
        #expect(SystemStatusPresentation.trend(of: .processor, in: snapshot) == nil)
        #expect(SystemStatusPresentation.trend(of: .disk, in: sample) == nil)
        func point(_ minutes: Double) -> SystemStatusItem.Point { .init(date: now.addingTimeInterval(minutes * 60), value: 1) }
        #expect(SystemStatusTrendChart.runs([point(0), point(5), point(90), point(95), point(100)]).map(\.count) == [2, 3])
    }

    @Test func textStaysReadableInBothAppearances() throws {
        func luminance(_ color: Color, over background: Double, dark: Bool) throws -> Double {
            let host = NSHostingView(rootView: Rectangle().fill(color).background(Color(white: background)).frame(width: 8, height: 8))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = NSRect(x: 0, y: 0, width: 8, height: 8)
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let pixel = try #require(bitmap.colorAt(x: 4, y: 4)?.usingColorSpace(.sRGB))
            func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(pixel.redComponent) + 0.7152 * linear(pixel.greenComponent) + 0.0722 * linear(pixel.blueComponent)
        }
        // The widget's background in light and dark, and lighter and darker stand-ins for a tinted desktop.
        for (dark, background) in [(false, 0.965), (false, 0.8), (true, 0.14), (true, 0.25)] {
            let surface = try luminance(.clear, over: background, dark: dark)
            var inks = ["primary": SystemStatusInk.primary, "secondary": SystemStatusInk.secondary]
            // Outside full colour, which the other backgrounds stand for, the marks are drawn in the primary ink.
            if [0.965, 0.14].contains(background) {
                inks["warning"] = SystemStatusWarningMark.color(.warning, dark: dark)
                inks["critical"] = SystemStatusWarningMark.color(.critical, dark: dark)
            }
            for (name, ink) in inks {
                let text = try luminance(ink, over: background, dark: dark)
                let contrast = (max(text, surface) + 0.05) / (min(text, surface) + 0.05)
                #expect(contrast >= 4.5, "\(name) on \(background)")
            }
        }
    }
}
