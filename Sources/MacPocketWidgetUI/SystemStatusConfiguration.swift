import AppIntents
import MacPocketShared
import WidgetKit

// The titles below are the keys of Resources/Widget/en.lproj. The system reads them from the extension's App Intents
// metadata, so they stay literals. Raw values are stored with each widget a person configured: never rename one.

/// What one place in the widget shows.
public enum SystemStatusSlot: String, AppEnum {
    case automatic, processor, memory, disk, battery, network, temperature, fan, keepAwake, uptime, nothing

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Ölçüm"
    public static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .automatic: DisplayRepresentation(title: "Otomatik", image: .init(systemName: "sparkles")),
        .processor: DisplayRepresentation(title: "İşlemci", image: .init(systemName: "cpu")),
        .memory: DisplayRepresentation(title: "Bellek", image: .init(systemName: "memorychip")),
        .disk: DisplayRepresentation(title: "Boş Disk Alanı", image: .init(systemName: "internaldrive")),
        .battery: DisplayRepresentation(title: "Pil", image: .init(systemName: "battery.100percent")),
        .network: DisplayRepresentation(title: "Ağ", image: .init(systemName: "network")),
        .temperature: DisplayRepresentation(title: "Sıcaklık", image: .init(systemName: "thermometer.medium")),
        .fan: DisplayRepresentation(title: "Fan", image: .init(systemName: "fan")),
        .keepAwake: DisplayRepresentation(title: "Uyanık Tut", image: .init(systemName: "cup.and.saucer")),
        .uptime: DisplayRepresentation(title: "Çalışma Süresi", image: .init(systemName: "clock")),
        .nothing: DisplayRepresentation(title: "Boş", image: .init(systemName: "minus")),
    ]

    var reading: SystemStatusReading? { SystemStatusReading(rawValue: rawValue) }
}

public enum SystemStatusLook: String, AppEnum {
    case ring, bar, trend, number

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Görünüm"
    public static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .ring: DisplayRepresentation(title: "Halka", image: .init(systemName: "circle.dashed")),
        .bar: DisplayRepresentation(title: "Çubuk", image: .init(systemName: "chart.bar.xaxis")),
        .trend: DisplayRepresentation(title: "Eğilim Grafiği", image: .init(systemName: "chart.xyaxis.line")),
        .number: DisplayRepresentation(title: "Sayı", image: .init(systemName: "number")),
    ]
}

/// Orange and red are left out: they mean a warning.
public enum SystemStatusAccent: String, AppEnum {
    case automatic, blue, teal, purple, pink, graphite

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Vurgu Rengi"
    public static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .automatic: "Otomatik", .blue: "Mavi", .teal: "Turkuaz", .purple: "Mor", .pink: "Pembe", .graphite: "Grafit",
    ]
}

/// Edit Widget. Every widget keeps its own copy, so two on the desktop can differ. A size offers only the places it has.
public struct SystemStatusConfigurationIntent: WidgetConfigurationIntent {
    public static let title: LocalizedStringResource = "Mac Durumu"
    public static let description = IntentDescription("Gösterilecek ölçümleri, sıralarını, görünümü ve vurgu rengini seç.")

    @Parameter(title: "1. Ölçüm", default: .automatic) public var first: SystemStatusSlot
    @Parameter(title: "2. Ölçüm", default: .automatic) public var second: SystemStatusSlot
    @Parameter(title: "3. Ölçüm", default: .automatic) public var third: SystemStatusSlot
    @Parameter(title: "4. Ölçüm", default: .automatic) public var fourth: SystemStatusSlot
    @Parameter(title: "5. Ölçüm", default: .automatic) public var fifth: SystemStatusSlot
    @Parameter(title: "6. Ölçüm", default: .automatic) public var sixth: SystemStatusSlot
    @Parameter(title: "Görünüm", default: .ring) public var look: SystemStatusLook
    @Parameter(title: "Vurgu Rengi", default: .automatic) public var accent: SystemStatusAccent

    public static var parameterSummary: some ParameterSummary {
        Switch(.widgetFamily) {
            Case(.systemSmall) {
                Summary { \.$first; \.$second; \.$third; \.$look; \.$accent }
            }
            Case(.systemMedium) {
                Summary { \.$first; \.$second; \.$third; \.$fourth; \.$look; \.$accent }
            }
            DefaultCase {
                Summary { \.$first; \.$second; \.$third; \.$fourth; \.$fifth; \.$sixth; \.$look; \.$accent }
            }
        }
    }

    public init() {}

    var slots: [SystemStatusSlot] { [first, second, third, fourth, fifth, sixth] }
}
