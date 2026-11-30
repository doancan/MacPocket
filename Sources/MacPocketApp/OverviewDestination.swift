import Foundation

/// Where each Overview tile leads. The click action and the name shown in its help text come from one place, so
/// the two cannot drift: the tile called "İşlemci" opens "Sistem İzleme", "Hızlı Ayarlar" opens "Hızlı İşlemler" and
/// "Temizlik" opens Disk Yöneticisi, and people could not tell from the title.
enum OverviewDestination: CaseIterable {
    case cpu, memory, disk, network, power, system, keepAwake, clipboard, speedTest, cleanup, applications, quickSettings

    @MainActor func open(in navigation: PocketNavigation) {
        switch self {
        case .cpu: navigation.open(PerformanceTab.cpu)
        case .memory, .system: navigation.open(PerformanceTab.overview)
        case .disk: navigation.open(DiskManagerTab.overview)
        case .network: navigation.open(NetworkTab.traffic)
        case .power, .keepAwake: navigation.select(.power)
        case .clipboard: navigation.open(.clipboard)
        case .speedTest: navigation.open(NetworkTab.speedTest)
        case .cleanup: navigation.open(DiskManagerTab.systemData)
        case .applications: navigation.select(.applications)
        case .quickSettings: navigation.open(.quickActions)
        }
    }

    /// The page (or tool) it opens, as the window's title names it.
    var pageName: String {
        switch self {
        case .cpu, .memory, .system: PocketPage.performance.localizedTitle
        case .disk, .cleanup: PocketPage.diskManager.localizedTitle
        case .network, .speedTest: PocketPage.network.localizedTitle
        case .power, .keepAwake: PocketPage.power.localizedTitle
        case .clipboard: PocketTool.clipboard.localizedTitle
        case .applications: PocketPage.applications.localizedTitle
        case .quickSettings: PocketTool.quickActions.localizedTitle
        }
    }
}
