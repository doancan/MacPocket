import MacPocketCore
import MacPocketGhostty
import MacPocketHomebrew
import MacPocketUI
import SwiftUI

extension DeveloperTab {
    var subtitle: LocalizedStringKey {
        switch self {
        case .storageLocation: "Geliştirici araçlarının büyük klasörleri hangi diskte, gör ve yönet."
        case .simulators: "iOS simülatörlerini başlat, kapat, sıfırla; uygulama verisini aç, bağlantı ve bildirim gönder."
        case .projects: "Projelerinin git durumu, build klasörleri ve çalışan yerel sunucuları."
        case .containers: "Docker, OrbStack ve Colima konteynerlerini compose projesine göre gör; başlat, durdur ve son günlüklerini oku."
        case .toolchain: "Hangi Xcode ve Swift’in seçili olduğu, yeni bir kabuğun PATH’i ve komutların nereden çalıştığı."
        case .homebrew: "Homebrew paketlerini güncelle, kaldır ve servislerini yönet; bakım komutlarını önce önizle."
        case .ghostty: "Ghostty terminalinin config’ini görsel olarak oluştur, denetle ve geliştir."
        }
    }

    /// One line for search results.
    var detail: String {
        switch self {
        case .storageLocation: String(localized: "Xcode, Docker ve paket önbelleklerinin bulunduğu disk")
        case .simulators: String(localized: "iOS simülatörleri: başlat, kapat, deep link, push, temiz durum çubuğu")
        case .projects: String(localized: "Git dalları, push edilmemiş işler, worktree’ler ve build klasörleri")
        case .containers: String(localized: "Docker konteynerleri: durum, portlar, CPU, bellek, başlat, durdur ve günlükler")
        case .toolchain: String(localized: "Kurulu Xcode’lar, xcode-select, Swift sürümü ve PATH denetimi")
        case .homebrew: String(localized: "Homebrew paketleri, güncellemeler, servisler ve bakım")
        case .ghostty: String(localized: "Ghostty config düzenleyicisi: tema, yazı tipi, kısayollar, denetim ve yedekler")
        }
    }

    /// Words people search for, in both languages.
    var searchKeywords: String {
        switch self {
        case .storageLocation: "depolama yeri storage location harici disk external drive derived data xcode docker önbellek cache"
        case .simulators: "simülatör simulator simctl ios iphone ipad cihaz device deep link openurl push bildirim notification durum çubuğu status bar"
        case .projects: "proje project git dal branch worktree commit push build klasör folder localhost port"
        case .containers: "konteyner container docker compose orbstack colima image imaj servis service başlat start durdur stop yeniden başlat restart günlük log logs"
        case .toolchain: "araç zinciri toolchain xcode xcode-select command line tools komut satırı araçları swift sürüm version path ortam environment which homebrew brew nvm asdf mise pyenv rbenv node python ruby java"
        case .homebrew: "homebrew brew paket package formül formula cask güncelleme upgrade outdated servis service doctor cleanup temizlik autoremove pin sabitle kaldır uninstall"
        case .ghostty: "ghostty terminal config yapılandırma ayar settings tema theme yazı tipi font kısayol keybind shortcut quick terminal hızlı terminal catppuccin"
        }
    }
}

extension GhosttyConfigModel {
    /// The app's Ghostty tab state: a draft survives leaving the page.
    static let shared = GhosttyConfigModel()
}

/// Geliştirici: the tools a developer reaches for every day, one tab per job.
struct DeveloperView: View {
    let model: PocketModel
    @ObservedObject private var navigation: PocketNavigation
    @State private var simulators = SimulatorPanelModel()
    @State private var projects = ProjectsBoardModel()
    @State private var toolchain = ToolchainModel()
    @State private var containers = ContainersModel()

    init(model: PocketModel) {
        self.model = model
        navigation = model.navigation
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "\(PocketPage.developer.localizedTitle)", subtitle: navigation.developerTab.subtitle,
                              icon: PocketPage.developer.icon) {
                accessory
            }
            .pocketPageSections(DeveloperTab.allCases.map { GlassTab(id: $0, title: $0.localizedTitle, symbol: $0.symbol) },
                                selection: Binding(get: { navigation.developerTab }, set: { navigation.open($0) }), label: "Bölüm")
            switch navigation.developerTab {
            case .storageLocation: DeveloperStorageLocationView()
            case .simulators: DeveloperSimulatorsView(model: simulators)
            case .projects:
                DeveloperProjectsView(model: projects) { [model] server in
                    let result = await LocalServerStopping.stop(server, force: false, model: model)
                    return (result.outcome, result.status)
                }
            case .containers: DeveloperContainersView(model: containers)
            case .toolchain: DeveloperToolchainView(model: toolchain)
            case .homebrew: DeveloperHomebrewView(model: HomebrewModel.shared)
            case .ghostty: DeveloperGhosttyView(model: .shared)
            }
        }
        .pocketPage()
    }

    @ViewBuilder private var accessory: some View {
        switch navigation.developerTab {
        case .simulators: DeveloperSimulatorsActions(model: simulators)
        case .projects: DeveloperProjectsActions(model: projects)
        case .containers: DeveloperContainersActions(model: containers)
        case .toolchain: DeveloperToolchainActions(model: toolchain)
        case .homebrew: DeveloperHomebrewActions(model: HomebrewModel.shared)
        case .ghostty: DeveloperGhosttyActions(model: .shared)
        case .storageLocation: EmptyView()
        }
    }
}
