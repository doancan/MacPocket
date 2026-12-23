import AppIntents
import AppKit
import MacPocketCore

/// The pages Shortcuts, Spotlight and Siri can open. A separate enum (not `PocketPage`) so its identifiers
/// stay stable for saved shortcuts whatever the app renames.
enum PocketPageIntentValue: String, AppEnum {
    case overview, performance, power, menuBar, diskManager, cleanup, storage, applications, tools, network, connectionDiagnosis, ssh, benchmark, developer
    case taskManager, homebrew

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "MacPocket Sayfası"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .overview: DisplayRepresentation(title: "Genel Bakış", image: .init(systemName: "square.grid.2x2.fill")),
        .performance: DisplayRepresentation(title: "Sistem İzleme", image: .init(systemName: "waveform.path.ecg")),
        .power: DisplayRepresentation(title: "Güç Merkezi", image: .init(systemName: "bolt.fill")),
        .menuBar: DisplayRepresentation(title: "İstatistik Çubuğu", image: .init(systemName: "menubar.rectangle")),
        .diskManager: DisplayRepresentation(title: "Disk Yöneticisi", image: .init(systemName: "internaldrive.fill")),
        // Now Disk Yöneticisi's tabs; kept so saved shortcuts keep working.
        .cleanup: DisplayRepresentation(title: "Temizlik", image: .init(systemName: "sparkles")),
        .storage: DisplayRepresentation(title: "Disk Analizi", image: .init(systemName: "internaldrive.fill")),
        .applications: DisplayRepresentation(title: "Uygulamalar", image: .init(systemName: "app.badge.fill")),
        .tools: DisplayRepresentation(title: "Araçlar", image: .init(systemName: "wrench.and.screwdriver.fill")),
        .network: DisplayRepresentation(title: "Ağ Yönetimi", image: .init(systemName: "network")),
        .connectionDiagnosis: DisplayRepresentation(title: "Bağlantı Tanılama", image: .init(systemName: "stethoscope")),
        .ssh: DisplayRepresentation(title: "SSH Yöneticisi", image: .init(systemName: "server.rack")),
        .benchmark: DisplayRepresentation(title: LocalizedStringResource("Page.benchmark", defaultValue: "Performans"), image: .init(systemName: "gauge.with.dots.needle.67percent")),
        .developer: DisplayRepresentation(title: "Geliştirici", image: .init(systemName: "chevron.left.forwardslash.chevron.right")),
        .taskManager: DisplayRepresentation(title: "Görev Yöneticisi", image: .init(systemName: "list.bullet.rectangle")),
        .homebrew: DisplayRepresentation(title: "Homebrew", image: .init(systemName: "mug")),
    ]

    /// The modules the page belongs to; with all of them off, the intent opens Settings › Modules instead.
    var owners: Set<PocketModule> {
        switch self {
        case .network, .connectionDiagnosis: PocketPage.network.owners
        case .ssh: PocketPage.ssh.owners
        case .benchmark: PocketPage.benchmark.owners
        case .developer, .homebrew: PocketPage.developer.owners
        case .taskManager: PocketPage.performance.owners
        case .overview, .performance, .power, .menuBar, .diskManager, .cleanup, .storage, .applications, .tools: []
        }
    }

    /// Brings the main window forward on the page, or on Settings › Modules when its modules are off.
    @MainActor func show(in model: PocketModel) {
        guard model.navigation.admits(owners) else { return }
        open(in: model.navigation)
        model.openMainWindow?()
        NSApp.activate(ignoringOtherApps: true)
    }

    @MainActor func open(in navigation: PocketNavigation) {
        switch self {
        case .overview: navigation.select(.overview)
        case .performance: navigation.select(.performance)
        case .power: navigation.select(.power)
        case .menuBar: navigation.select(.menuBar)
        case .diskManager: navigation.select(.diskManager)
        case .cleanup: navigation.open(DiskManagerTab.systemData)
        case .storage: navigation.open(DiskManagerTab.overview)
        case .applications: navigation.select(.applications)
        case .tools: navigation.select(.tools)
        case .network: navigation.select(.network)
        case .connectionDiagnosis: navigation.open(NetworkTab.overview)
        case .ssh: navigation.select(.ssh)
        case .benchmark: navigation.select(.benchmark)
        case .developer: navigation.select(.developer)
        case .taskManager: navigation.open(PerformanceTab.processes)
        case .homebrew: navigation.open(DeveloperTab.homebrew)
        }
    }
}

struct OpenPocketPageIntent: AppIntent {
    static let title: LocalizedStringResource = "MacPocket Sayfası Aç"
    static let description = IntentDescription("MacPocket’i seçilen sayfada açar.")
    static let openAppWhenRun = true

    @Parameter(title: "Sayfa", default: .overview)
    var page: PocketPageIntentValue

    static var parameterSummary: some ParameterSummary { Summary("\(\.$page) sayfasını aç") }

    @MainActor
    func perform() async throws -> some IntentResult {
        page.show(in: PocketApplicationState.shared.model)
        return .result()
    }
}

/// Runs the same measurement as Ağ Yönetimi › Genel Durum and answers in one sentence, without opening the app.
struct DiagnoseConnectionIntent: AppIntent {
    static let title: LocalizedStringResource = "Bağlantıyı Tanıla"
    static let description = IntentDescription("Modemi, interneti ve DNS’i ölçer; sorunun nerede olduğunu söyler. Modeme ve 1.1.1.1’e üçer ping gönderir.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        // The diagnosis belongs to Ağ Yönetimi; with the module off it is not loaded.
        guard PocketModuleRuntime.shared.available.contains(.networkTools) else {
            return .result(value: "", dialog: "Ağ Yönetimi modülü kapalı. Ayarlar › Modüller’den açabilirsin.")
        }
        let model = ConnectionDiagnosisModel.shared
        await model.run()
        guard let measurement = model.measurement else {
            return .result(value: ConnectionVerdict.noLink.rawValue, dialog: "Bağlantı ölçülemedi.")
        }
        let verdict = ConnectionDiagnosis.verdict(measurement)
        let latency = measurement.internet.milliseconds.map { " · " + String(localized: "İnternet \(Int($0.rounded())) ms") } ?? ""
        return .result(value: verdict.rawValue, dialog: IntentDialog(stringLiteral: verdict.spokenSummary + latency))
    }
}

extension ConnectionVerdict {
    /// Plain-string form of `title` for dialogs and notifications.
    var spokenSummary: String {
        switch self {
        case .healthy: String(localized: "Bağlantı sağlıklı")
        case .noLink: String(localized: "Ağa bağlı değilsin")
        case .routerUnreachable: String(localized: "Modeme ulaşılamıyor")
        case .noInternet: String(localized: "Modem çalışıyor, internet yok")
        case .dnsFailing: String(localized: "İnternet var, alan adları çözülemiyor")
        case .weakWiFi: String(localized: "Wi-Fi sinyali zayıf")
        case .slow: String(localized: "Bağlantı yavaş")
        case .signInRequired: String(localized: "Bu ağ oturum açmanı istiyor")
        }
    }
}
