import Foundation
import MacPocketShared
import WidgetKit

/// Finds the widget's words and formats its numbers. Tests pass a language; the widget uses its own bundle and locale.
struct SystemStatusText {
    var bundle: Bundle = .main
    var locale: Locale = .autoupdatingCurrent

    func callAsFunction(_ key: String.LocalizationValue) -> String { String(localized: key, bundle: bundle, locale: locale) }

    func percent(_ value: Double) -> String { (value / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale)) }
    func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0)).locale(locale)) }
    func storage(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file, spellsOutZero: false).locale(locale)) }
    func memory(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .memory, spellsOutZero: false).locale(locale)) }
    func rate(_ bytesPerSecond: Double) -> String { self("\(storage(Int64(bytesPerSecond)))/sn") }

    /// 24-hour "HH:mm" in every language, like the app's own clock times.
    func time(_ date: Date) -> String {
        date.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                 locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: .current))
    }

    /// The time, with the day once it is not `now`'s.
    func moment(_ date: Date, now: Date) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) { return time(date) }
        return "\(date.formatted(Date.FormatStyle(locale: locale).day().month(.abbreviated))) \(time(date))"
    }

    func duration(_ seconds: Double, spoken: Bool = false) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds >= 86_400 ? [.days, .hours] : [.hours, .minutes]
        return Duration.seconds(seconds).formatted(.units(allowed: units, width: spoken ? .wide : .narrow).locale(locale))
    }
}

/// One reading, ready to draw: every look takes what it needs from here.
struct SystemStatusItem: Identifiable, Equatable {
    struct Point: Equatable {
        let date: Date
        let value: Double
    }

    /// The course of the last hours, on a scale that keeps small changes small.
    struct Trend: Equatable {
        let points: [Point]
        let range: ClosedRange<Double>
    }

    let reading: SystemStatusReading
    let symbol: String
    let name: String
    /// Nil when this Mac does not have the reading, or it was not taken.
    let value: String?
    let detail: String?
    /// Whether the detail adds a fact, or only completes the value's sentence where there is room for it.
    let detailAddsFact: Bool
    let fraction: Double?
    let level: SystemStatusLevel
    let trend: Trend?
    let spoken: String

    var id: String { reading.rawValue }
}

enum SystemStatusPresentation {
    /// The order an Automatic place is filled in.
    static let automaticOrder: [SystemStatusReading] =
        [.processor, .memory, .disk, .battery, .network, .temperature, .fan, .keepAwake, .uptime]

    static func capacity(of family: WidgetFamily) -> Int {
        switch family {
        case .systemSmall: 3
        case .systemMedium: 4
        default: 6
        }
    }

    /// What the places show, in order. An Automatic place, and one that repeats an earlier choice, takes the next
    /// reading this Mac has and no other place asks for, so the widget looks complete on every Mac before it is edited.
    static func readings(slots: [SystemStatusSlot], capacity: Int, snapshot: SystemStatusSnapshot) -> [SystemStatusReading] {
        let places = slots.prefix(capacity)
        let chosen = Set(places.compactMap(\.reading))
        var automatic = automaticOrder.filter { !chosen.contains($0) && isAvailable($0, in: snapshot) }.makeIterator()
        var shown: [SystemStatusReading] = []
        for place in places where place != .nothing {
            if let reading = place.reading, !shown.contains(reading) {
                shown.append(reading)
            } else if let reading = automatic.next() {
                shown.append(reading)
            }
        }
        return shown
    }

    static func isAvailable(_ reading: SystemStatusReading, in snapshot: SystemStatusSnapshot) -> Bool {
        switch reading {
        case .processor: snapshot.processorPercent != nil
        case .memory: snapshot.memory != nil
        case .disk: snapshot.disk != nil
        case .battery: snapshot.battery != nil
        case .network: snapshot.network != nil
        case .temperature: snapshot.temperature != nil
        case .fan: snapshot.fan != nil
        case .keepAwake: snapshot.keepAwake != nil
        case .uptime: snapshot.uptimeSeconds != nil
        }
    }

    static func item(_ reading: SystemStatusReading, in snapshot: SystemStatusSnapshot, at date: Date, text: SystemStatusText) -> SystemStatusItem {
        let name = name(of: reading, text: text)
        var symbol = symbol(of: reading)
        var value: String?, detail: String?, fraction: Double?, level: SystemStatusLevel?
        var spokenValue: String?
        var detailAddsFact = true
        switch reading {
        case .processor:
            if let percent = snapshot.processorPercent {
                value = text.percent(percent); fraction = percent / 100
                detail = text("kullanılıyor"); detailAddsFact = false
            }
        case .memory:
            if let memory = snapshot.memory {
                value = text.percent(memory.usedFraction * 100); fraction = memory.usedFraction; level = memory.level
                detail = text("\(text.memory(memory.usedBytes)) / \(text.memory(memory.totalBytes))")
            }
        case .disk:
            if let disk = snapshot.disk {
                value = text.storage(disk.freeBytes); fraction = disk.freeFraction; level = disk.level
                detail = text("toplam \(text.storage(disk.totalBytes))")
            }
        case .battery:
            if let battery = snapshot.battery {
                value = text.percent(battery.percent); fraction = battery.percent / 100; level = battery.level
                detail = battery.charging ? text("Şarj oluyor") : text("kaldı")
                detailAddsFact = battery.charging
                symbol = battery.charging ? "battery.100percent.bolt" : "battery.\(Int((battery.percent / 25).rounded()) * 25)percent"
            }
        case .network:
            if let network = snapshot.network {
                value = text.rate(network.receivedBytesPerSecond)
                detail = text("↑ \(text.rate(network.sentBytesPerSecond))")
                spokenValue = text("alma \(text.rate(network.receivedBytesPerSecond)), gönderme \(text.rate(network.sentBytesPerSecond))")
            }
        case .temperature:
            if let temperature = snapshot.temperature {
                value = text.number(temperature.celsius) + "°"; level = temperature.level
                fraction = min(1, max(0, temperature.celsius / 100))
                detail = text("en sıcak sensör")
                spokenValue = text.number(temperature.celsius) + " °C, " + text("en sıcak sensör")
            }
        case .fan:
            if let fan = snapshot.fan {
                value = text.number(fan.rpm); fraction = fan.fraction
                detail = text("devir/dk")
            }
        case .keepAwake:
            if let awake = snapshot.keepAwake {
                let active = awake.isActive(at: date)
                symbol = active ? "cup.and.saucer.fill" : "cup.and.saucer"
                value = active ? text("Açık") : text("Kapalı")
                detail = if active { awake.endsAt.map { text("Bitiş \(text.moment($0, now: date))") } ?? text("Durdurulana kadar") }
                         else { text("Mac uyuyabilir") }
            }
        case .uptime:
            if let seconds = snapshot.uptimeSeconds {
                value = text.duration(seconds); detail = text("açılıştan beri")
                spokenValue = text.duration(seconds, spoken: true)
            }
        }
        let state = level ?? .normal
        let levelText: String? = switch state {
        case .normal: nil
        case .warning: text("Uyarı")
        case .critical: text("Kritik")
        }
        let parts = value.map { [spokenValue ?? [$0, detail].compactMap(\.self).joined(separator: ", "), levelText].compactMap(\.self) }
            ?? [text("Ölçüm yok")]
        return SystemStatusItem(reading: reading, symbol: symbol, name: name, value: value, detail: value == nil ? text("Ölçüm yok") : detail,
                                detailAddsFact: detailAddsFact, fraction: fraction, level: state, trend: trend(of: reading, in: snapshot),
                                spoken: ([name] + parts).joined(separator: ", "))
    }

    /// Two points draw a line; fewer say nothing about a course. Readings without a history have none.
    static func trend(of reading: SystemStatusReading, in snapshot: SystemStatusSnapshot) -> SystemStatusItem.Trend? {
        let value: (SystemStatusSnapshot.Sample) -> Double?
        switch reading {
        case .processor: value = \.processorPercent
        case .memory: value = \.memoryPercent
        case .battery: value = \.batteryPercent
        case .network: value = \.networkBytesPerSecond
        case .temperature: value = \.celsius
        case .disk, .fan, .keepAwake, .uptime: return nil
        }
        let points = snapshot.history.compactMap { sample in value(sample).map { SystemStatusItem.Point(date: sample.date, value: $0) } }
        guard points.count >= 2 else { return nil }
        /// Below this an idle connection's background traffic would fill the chart like a download.
        let quietNetwork = 100_000.0
        let range: ClosedRange<Double> = switch reading {
        case .network: 0...max(quietNetwork, points.map(\.value).max() ?? 0)
        case .temperature: 20...max(100, points.map(\.value).max() ?? 0)
        default: 0...100
        }
        return SystemStatusItem.Trend(points: points, range: range)
    }

    static func name(of reading: SystemStatusReading, text: SystemStatusText) -> String {
        switch reading {
        case .processor: text("İşlemci")
        case .memory: text("Bellek")
        case .disk: text("Boş Alan")
        case .battery: text("Pil")
        case .network: text("Ağ")
        case .temperature: text("Sıcaklık")
        case .fan: text("Fan")
        case .keepAwake: text("Uyanık Tut")
        case .uptime: text("Çalışma Süresi")
        }
    }

    static func symbol(of reading: SystemStatusReading) -> String {
        switch reading {
        case .processor: "cpu"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .battery: "battery.100percent"
        case .network: "network"
        case .temperature: "thermometer.medium"
        case .fan: "fan"
        case .keepAwake: "cup.and.saucer"
        case .uptime: "clock"
        }
    }

    /// Why the readings are not current; nil while they are.
    static func notice(_ freshness: SystemStatusFreshness, text: SystemStatusText) -> String? {
        switch freshness {
        case .current: nil
        case .outdated: text("Güncel değil")
        case .paused: text("Duraklatıldı")
        case .appClosed: text("MacPocket kapalı")
        }
    }
}
