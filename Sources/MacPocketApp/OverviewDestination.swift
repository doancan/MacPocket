import Foundation

/// Where each Overview tile leads. The click action and the name shown in its help text come from one place, so
/// the two cannot drift: the tile called "İşlemci" opens "Sistem İzleme", "Bağlantı" opens "Ağ Yönetimi" and
/// "Hızlı Ayarlar" opens "İstatistik Çubuğu", and people could not tell from the title.
enum OverviewDestination: CaseIterable {
    case cpu, gpu, memory, disk, network, connection, power, system, keepAwake, clipboard, applications, quickSettings

    @MainActor func open(in navigation: PocketNavigation) {
        switch self {
        case .cpu, .gpu: navigation.open(PerformanceTab.cpu)
        case .memory, .system: navigation.open(PerformanceTab.overview)
        case .disk: navigation.open(DiskManagerTab.overview)
        case .network: navigation.open(NetworkTab.traffic)
        case .connection: navigation.open(NetworkTab.diagnosis)
        case .power, .keepAwake: navigation.select(.power)
        case .clipboard: navigation.open(.clipboard)
        case .applications: navigation.select(.applications)
        // The tile is mostly the stats bar's modules; its quick actions menu still opens Hızlı İşlemler itself.
        case .quickSettings: navigation.openMenuBar()
        }
    }

    /// The page (or tool) it opens, as the window's title names it.
    var pageName: String {
        switch self {
        case .cpu, .gpu, .memory, .system: PocketPage.performance.localizedTitle
        case .disk: PocketPage.diskManager.localizedTitle
        case .network, .connection: PocketPage.network.localizedTitle
        case .power, .keepAwake: PocketPage.power.localizedTitle
        case .clipboard: PocketTool.clipboard.localizedTitle
        case .applications: PocketPage.applications.localizedTitle
        case .quickSettings: PocketPage.menuBar.localizedTitle
        }
    }
}
