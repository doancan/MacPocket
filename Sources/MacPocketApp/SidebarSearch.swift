import MacPocketCore
import SwiftUI

/// Where a sidebar search result leads.
enum SidebarDestination: Hashable {
    case page(PocketPage)
    case tool(String)
}

/// Everything reachable from the sidebar: pages, catalog tools, network tabs and practical tools. Built once;
/// titles follow the app language chosen at launch.
@MainActor
struct SidebarSearchIndex {
    struct Item: Identifiable {
        let entry: CommandSearchEntry
        let symbol: String
        let destination: SidebarDestination
        var id: String { entry.id }

        var owners: Set<PocketModule> {
            switch destination {
            case .page(let page): page.owners
            case .tool(let id): CatalogTarget.owners(ofCatalogID: id)
            }
        }
    }

    static let shared = SidebarSearchIndex()
    let items: [Item]

    private init() {
        var items = PocketPage.allCases.map { page in
            Item(entry: .init(id: "page:" + page.rawValue, title: page.localizedTitle, keywords: page.searchKeywords, kind: .tool),
                 symbol: page.icon, destination: .page(page))
        }
        items += PocketSearchTab.all.map { tab in
            Item(entry: .init(id: "tool:" + tab.id, title: tab.title, subtitle: tab.page.localizedTitle,
                              keywords: tab.keywords + " " + tab.detail, kind: .tool),
                 symbol: tab.symbol, destination: .tool(tab.id))
        }
        items += HubTool.catalog.map { tool in
            Item(entry: tool.searchEntry, symbol: tool.icon, destination: .tool(tool.id))
        }
        self.items = items
    }

    /// Matches among the items whose modules are on.
    func results(for query: String, available: Set<PocketModule> = Set(PocketModule.allCases)) -> [Item] {
        let shown = ModuleVisibility.visible(items, available: available, owners: \.owners)
        let byID = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return CommandSearch.results(shown.map(\.entry), query: query, limit: 30).compactMap { byID[$0.id] }
    }

    /// Where Return in the search field goes: the top result, or nowhere while the field is blank (an empty query
    /// matches everything, so the "top result" would be an arbitrary page).
    func submitDestination(for query: String, available: Set<PocketModule> = Set(PocketModule.allCases)) -> SidebarDestination? {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return results(for: query, available: available).first?.destination
    }
}

/// The tabs of pages that both searches, the sidebar's and the Command Bar's, offer as results: one list, so the two
/// find the same tabs by the same words. `id` is the catalog id that opens the tab.
struct PocketSearchTab {
    let id: String
    let title: String
    let page: PocketPage
    let detail: String
    let keywords: String
    let symbol: String

    @MainActor static var all: [PocketSearchTab] {
        PerformanceTab.allCases.map { .init(id: $0.rawValue, title: $0.localizedTitle, page: .performance, detail: $0.detail,
                                            keywords: $0.searchKeywords, symbol: $0.symbol) }
        + NetworkTab.allCases.map { .init(id: $0.id, title: $0.title, page: .network, detail: $0.detail,
                                          keywords: $0.id + " " + $0.searchKeywords, symbol: $0.symbol) }
        + ApplicationsSection.searchable.map { .init(id: $0.id, title: $0.title, page: .applications, detail: $0.detail,
                                                     keywords: $0.searchKeywords, symbol: $0.symbol) }
        + DiskManagerTab.allCases.map { .init(id: $0.id, title: $0.localizedTitle, page: .diskManager, detail: $0.detail,
                                              keywords: $0.searchKeywords, symbol: $0.symbol) }
        + DeveloperTab.allCases.map { .init(id: $0.id, title: $0.localizedTitle, page: .developer, detail: $0.detail,
                                            keywords: $0.searchKeywords, symbol: $0.symbol) }
    }
}

extension PerformanceTab {
    /// One line for search results.
    var detail: String {
        switch self {
        case .overview: String(localized: "İşlemci, bellek, disk, ağ ve sistemin tek bakışta durumu")
        case .cpu: String(localized: "Çekirdek başına yük, frekans ve işlemci geçmişi")
        case .processes: String(localized: "Çalışan süreçler; en çok işlemci ve bellek kullananları gör, sonlandır")
        }
    }

    /// Words people search with, in both languages, including the tools that became these tabs.
    var searchKeywords: String {
        switch self {
        case .overview: "genel general sistem raporları system reports system monitor sistem izleme bellek memory swap takas"
        case .cpu: "işlem gücü cpu processor işlemci çekirdek core frekans frequency yük load"
        case .processes: "görev yöneticisi task manager activity monitor etkinlik izleme süreç process işlem sonlandır kill force quit zorla çık"
        }
    }
}

extension PocketPage {
    /// Words people search with for a page whose title does not say them, in both languages.
    var searchKeywords: String {
        switch self {
        case .power: "pil battery uyku sleep enerji energy uyanık tut keep awake caffeinate şarj charge"
        case .menuBar: "menü çubuğu menu bar stats bar istatistik"
        case .benchmark: "benchmark performans testi stress test geekbench coremark"
        default: ""
        }
    }
}

/// The result list that replaces the sidebar sections while the search field has text.
struct SidebarSearchResults: View {
    let query: String
    let available: Set<PocketModule>
    let open: (SidebarDestination) -> Void

    var body: some View {
        let results = SidebarSearchIndex.shared.results(for: query, available: available)
        if results.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            Section("Sonuçlar") {
                ForEach(results) { item in
                    Button { open(item.destination) } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: item.entry.title).lineLimit(1)
                                if !item.entry.subtitle.isEmpty {
                                    Text(verbatim: item.entry.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        } icon: {
                            Image(systemName: item.symbol)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
