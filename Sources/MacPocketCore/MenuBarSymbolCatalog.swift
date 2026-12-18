import Foundation

/// The SF Symbols offered for a menu bar item's icon: a few for each module first, then categories. Any other
/// symbol name can be typed; the app checks that it exists before using it.
public enum MenuBarSymbolCatalog {
    public enum Category: String, CaseIterable, Identifiable, Sendable {
        case hardware, network, power, weatherAndTime, status, shapes
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .hardware: String(localized: "Donanım")
            case .network: String(localized: "Ağ")
            case .power: String(localized: "Güç ve ısı")
            case .weatherAndTime: String(localized: "Hava ve zaman")
            case .status: String(localized: "Durum")
            case .shapes: String(localized: "Şekiller")
            }
        }

        public var symbols: [String] {
            switch self {
            case .hardware:
                ["cpu", "cpu.fill", "memorychip", "memorychip.fill", "internaldrive", "internaldrive.fill",
                 "externaldrive", "externaldrive.fill", "opticaldiscdrive", "opticaldiscdrive.fill", "server.rack",
                 "cylinder", "cylinder.fill", "cylinder.split.1x2", "archivebox", "archivebox.fill", "square.stack.3d.up",
                 "square.stack.3d.up.fill", "cube", "cube.fill", "display", "macbook", "laptopcomputer", "desktopcomputer",
                 "macmini", "keyboard", "computermouse", "headphones", "airpods", "gamecontroller", "printer",
                 "sdcard", "sdcard.fill", "cable.connector", "externaldrive.connected.to.line.below"]
            case .network:
                ["arrow.up.arrow.down", "arrow.up.arrow.down.circle", "arrow.up.arrow.down.circle.fill", "arrow.down.circle",
                 "arrow.down.circle.fill", "arrow.up.circle", "arrow.up.circle.fill", "arrow.left.arrow.right",
                 "network", "wifi", "wifi.circle", "wifi.circle.fill", "antenna.radiowaves.left.and.right",
                 "dot.radiowaves.left.and.right", "globe", "globe.europe.africa", "globe.europe.africa.fill",
                 "icloud", "icloud.fill", "link", "point.3.connected.trianglepath.dotted", "lock.shield", "lock.shield.fill",
                 "stopwatch", "stopwatch.fill"]
            case .power:
                ["bolt", "bolt.fill", "bolt.circle", "bolt.circle.fill", "battery.100percent", "battery.75percent",
                 "battery.50percent", "battery.25percent", "battery.100percent.bolt", "powerplug", "powerplug.fill",
                 "fan", "fan.fill", "thermometer.low", "thermometer.medium", "thermometer.high", "flame", "flame.fill",
                 "leaf", "leaf.fill", "snowflake", "drop", "drop.fill"]
            case .weatherAndTime:
                ["sun.max", "sun.max.fill", "cloud.sun", "cloud.sun.fill", "cloud", "cloud.fill", "cloud.rain",
                 "cloud.rain.fill", "moon", "moon.fill", "moon.stars", "moon.stars.fill", "clock", "clock.fill", "alarm",
                 "alarm.fill", "timer", "hourglass", "calendar", "cup.and.saucer", "cup.and.saucer.fill", "eye", "eye.fill"]
            case .status:
                ["gauge.with.dots.needle.33percent", "gauge.with.dots.needle.50percent", "gauge.with.dots.needle.67percent",
                 "gauge.with.needle", "gauge.with.needle.fill", "speedometer", "chart.bar", "chart.bar.fill",
                 "chart.xyaxis.line", "chart.line.uptrend.xyaxis", "waveform.path.ecg", "waveform", "stethoscope",
                 "heart", "heart.fill", "bell", "bell.fill", "exclamationmark.triangle", "exclamationmark.triangle.fill",
                 "checkmark.circle", "checkmark.circle.fill", "info.circle", "doc.on.clipboard", "list.bullet",
                 "square.grid.2x2", "square.grid.2x2.fill", "sparkles", "star", "star.fill", "flag", "flag.fill",
                 "tag", "tag.fill", "bookmark", "bookmark.fill"]
            case .shapes:
                ["circle", "circle.fill", "circle.lefthalf.filled", "square", "square.fill", "triangle", "triangle.fill",
                 "diamond", "diamond.fill", "hexagon", "hexagon.fill", "seal", "seal.fill", "capsule", "capsule.fill",
                 "app", "app.fill", "rhombus", "rhombus.fill"]
            }
        }
    }

    /// Symbols that suit `module`, its own first.
    public static func suggestions(for module: MenuBarModule) -> [String] {
        let picks: [String] = switch module {
        case .cpu: ["cpu.fill", "gauge.with.dots.needle.50percent", "speedometer", "waveform.path.ecg", "chart.bar.fill", "square.grid.2x2"]
        case .gpu: ["square.stack.3d.up", "cube", "cube.fill", "display", "sparkles", "chart.bar.fill"]
        case .memory: ["memorychip.fill", "square.stack.3d.up", "chart.bar.fill", "cylinder.split.1x2", "gauge.with.needle"]
        case .disk: ["internaldrive.fill", "externaldrive", "externaldrive.fill", "opticaldiscdrive", "cylinder", "cylinder.fill",
                     "server.rack", "archivebox", "archivebox.fill", "sdcard"]
        case .network: ["arrow.up.arrow.down.circle", "network", "wifi", "antenna.radiowaves.left.and.right", "globe",
                        "globe.europe.africa", "icloud", "arrow.left.arrow.right"]
        case .power: ["bolt", "bolt.circle", "battery.100percent", "powerplug", "fan", "thermometer.medium", "leaf.fill"]
        case .weather: ["sun.max.fill", "cloud", "cloud.rain", "moon.stars", "thermometer.medium", "snowflake"]
        case .aiUsage: ["sparkles", "gauge.with.dots.needle.67percent", "chart.bar.fill", "star.fill"]
        case .awake: ["cup.and.saucer", "eye", "moon", "bolt.fill", "sun.max"]
        case .bluetooth: ["headphones", "airpods", "keyboard", "computermouse", "gamecontroller", "battery.50percent"]
        case .display: ["sun.max", "display", "moon.fill", "circle.lefthalf.filled"]
        case .clock: ["clock", "alarm", "timer", "calendar", "hourglass"]
        case .clipboard: ["list.bullet", "doc.on.clipboard", "tag", "bookmark"]
        case .overview, .health: ["heart.fill", "stethoscope", "waveform.path.ecg", "checkmark.circle", "square.grid.2x2.fill"]
        case .timeline: ["bell", "flag", "list.bullet", "calendar"]
        case .launcher: ["star.fill", "app", "square.grid.2x2", "sparkles"]
        case .sound: ["speaker.wave.3.fill", "hifispeaker.fill", "headphones", "airpodspro", "music.note"]
        }
        var seen = Set<String>()
        return ([module.symbol] + picks).filter { seen.insert($0).inserted }
    }

    /// Every catalog symbol, once.
    public static var all: [String] {
        var seen = Set<String>()
        return Category.allCases.flatMap(\.symbols).filter { seen.insert($0).inserted }
    }

    /// Symbols whose name or category matches `query` (case and diacritics ignored); everything for an empty
    /// query.
    public static func search(_ query: String, in category: Category) -> [String] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return category.symbols }
        if category.title.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil { return category.symbols }
        return matching(needle, in: category.symbols)
    }

    /// The symbols whose name contains every word of `query` ("drive fill" finds "externaldrive.fill").
    public static func matching(_ query: String, in symbols: [String]) -> [String] {
        let words = query.lowercased().split(whereSeparator: { $0 == " " || $0 == "." }).map(String.init)
        return words.isEmpty ? symbols : symbols.filter { name in words.allSatisfy { name.contains($0) } }
    }
}
