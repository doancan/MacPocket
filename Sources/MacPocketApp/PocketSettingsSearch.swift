import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Every setting the Settings search and the Command Bar find, gathered from the items the settings pages and the
/// tool pages list next to their rows. Built on the first search (a static is created when first read), never at launch; titles follow
/// the language chosen at launch.
@MainActor
struct PocketSettingsIndex {
    struct Entry: Identifiable {
        /// Where the row is: a page of the Settings window, or a page of the main window.
        enum Place: Equatable {
            case settings(PocketSettingsNavigation.Section)
            case tool(CatalogTarget)
        }
        let place: Place
        /// The place's names, outermost first: "Fare", "Kaydırma".
        let placeTitles: [String]
        let item: SettingsSearchItem
        let search: CommandSearchEntry
        var id: String { item.id }

        var settingsPage: PocketSettingsNavigation.Section? {
            if case .settings(let page) = place { page } else { nil }
        }
        var toolPage: CatalogTarget? {
            if case .tool(let page) = place { page } else { nil }
        }
        var symbol: String {
            switch place {
            case .settings(let page): page.symbol
            case .tool(let page): page.settingsSymbol
            }
        }

        /// What VoiceOver says when the row is shown: "Genel, Başlangıç, Dock’ta göster" (commas, which it pauses at);
        /// a page is its title.
        var spokenPath: String {
            guard !isPage else { return item.title }
            let section = item.section.isEmpty || item.section == placeTitles.last ? [] : [item.section]
            return (placeTitles + section + [item.title]).joined(separator: ", ")
        }
        /// The page itself, found by its name.
        var isPage: Bool { settingsPage.map(Self.pageID) == item.id }

        static func pageID(_ page: PocketSettingsNavigation.Section) -> String { "page." + page.searchID }
    }

    static let shared = PocketSettingsIndex(translation: englishTranslation)
    let entries: [Entry]
    private let byID: [String: Entry]

    /// `translation` gives a source key's text in the other language, or nil.
    init(pages: [PocketSettingsNavigation.Section] = PocketSettingsNavigation.Section.allCases,
         toolPages: [CatalogTarget] = CatalogTarget.settingsPages, translation: (String) -> String?) {
        func entry(_ item: SettingsSearchItem, at place: Entry.Place, titles: [String]) -> Entry {
            let search = item.searchEntry(page: titles.joined(separator: SettingsSearchItem.pathSeparator),
                                          translations: item.sourceKeys.compactMap(translation))
            return Entry(place: place, placeTitles: titles, item: item, search: search)
        }
        let settings = String(localized: "Ayarlar")
        entries = pages.flatMap { page in
            // The page first: its name ranks it above a setting that only mentions it ("kısayol" finds Shortcuts
            // before Text Shortcuts).
            let item = SettingsSearchItem(id: Entry.pageID(page), section: "", title: page.title, keywords: page.searchKeywords)
            return [Entry(place: .settings(page), placeTitles: [page.title], item: item, search: item.searchEntry(page: settings))]
                + page.searchItems.map { entry($0, at: .settings(page), titles: [page.title]) }
        } + toolPages.flatMap { page in
            page.searchItems.map { entry($0, at: .tool(page), titles: page.settingsTitles) }
        }
        byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func entry(id: String) -> Entry? { byID[id] }

    /// The shown row to mark when the setting's own row is not on its page (another setting or missing hardware hides
    /// it): the closest one of its section, those before it first since they usually switch it on; then the closest on
    /// the page; then the page's heading.
    func nearestRow(to id: String, shown: Set<String>) -> String? {
        guard let entry = byID[id] else { return nil }
        let page = entries.filter { $0.place == entry.place }
        guard let index = page.firstIndex(where: { $0.id == id }) else { return nil }
        let closest = page[..<index].reversed() + page[(index + 1)...]
        let candidates = closest.filter { shown.contains($0.id) }
        return (candidates.first { $0.item.section == entry.item.section } ?? candidates.first)?.id
            ?? (shown.contains(SettingsSearchItem.pageAnchorID) ? SettingsSearchItem.pageAnchorID : nil)
    }

    /// The entries whose modules are on.
    func available(_ modules: Set<PocketModule>) -> [Entry] {
        ModuleVisibility.visible(entries, available: modules, owners: \.item.owners)
    }

    /// Matches for a typed query, best first; none while the query is blank.
    func results(for query: String, available modules: Set<PocketModule>) -> [Entry] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let shown = available(modules)
        let bySearchID = Dictionary(shown.map { ($0.search.id, $0) }, uniquingKeysWith: { first, _ in first })
        return CommandSearch.results(shown.map(\.search), query: query, limit: Self.resultLimit).compactMap { bySearchID[$0.id] }
    }

    private static let resultLimit = 50

    /// A Turkish source key's English text from the app's English table; nil when the table has none (in tests there
    /// is no table) or the text is the key itself.
    nonisolated static func englishTranslation(_ key: String) -> String? {
        guard let text = englishTable?.localizedString(forKey: key, value: nil, table: nil), text != key else { return nil }
        return text
    }

    private nonisolated static let englishTable = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:))
}

/// The keyboard selection among search results: ↓ and ↑ move it, Return opens it.
enum PocketSettingsSearchSelection {
    /// The selected id among `ids`: the remembered one while it is still a result, otherwise the first.
    static func current(_ remembered: String?, in ids: [String]) -> String? {
        guard let remembered, ids.contains(remembered) else { return ids.first }
        return remembered
    }

    /// The id `offset` rows from the current one, stopping at the first and the last.
    static func moved(_ remembered: String?, by offset: Int, in ids: [String]) -> String? {
        guard let selected = current(remembered, in: ids), let index = ids.firstIndex(of: selected) else { return nil }
        return ids[min(max(index + offset, 0), ids.count - 1)]
    }
}

/// The Settings sidebar: the pages, or while the search field has text, the settings it finds.
struct PocketSettingsSidebar: View {
    @ObservedObject var navigation: PocketSettingsNavigation
    @ObservedObject private var modules = PocketModuleRuntime.shared
    @State private var query: String
    @State private var selectedResult: String?
    /// Opens a found setting by its id, in this window or on its tool page.
    private let show: (String) -> Void

    /// `query` starts the search with text; the window starts with none.
    init(navigation: PocketSettingsNavigation, query: String = "", show: @escaping (String) -> Void) {
        self.navigation = navigation
        self.show = show
        _query = State(initialValue: query)
    }

    private enum Row: Hashable {
        case page(PocketSettingsNavigation.Section)
        case result(String)
    }

    var body: some View {
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let results = PocketSettingsIndex.shared.results(for: query, available: modules.available)
        let ids = results.map(\.id)
        let selected = PocketSettingsSearchSelection.current(selectedResult, in: ids)
        List(selection: selection(searching ? selected.map(Row.result) : .page(navigation.section))) {
            if !searching {
                ForEach(PocketSettingsNavigation.Section.allCases, id: \.self) { page in
                    Label(page.title, systemImage: page.symbol).tag(Row.page(page))
                }
            } else if results.isEmpty {
                ContentUnavailableView {
                    Label("Sonuç yok", systemImage: "magnifyingglass")
                } description: {
                    Text("“\(query)” ile eşleşen ayar yok.")
                }
            } else {
                Section("Sonuçlar") {
                    ForEach(results) { entry in
                        // A button: the list reports no click on the row that is already selected, and the first
                        // result always is.
                        Button { open(entry.id) } label: { PocketSettingsSearchResultRow(entry: entry) }
                            .buttonStyle(.plain)
                            .tag(Row.result(entry.id))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $query, placement: .sidebar, prompt: Text("Ayarlarda ara"))
        .onSubmit(of: .search) {
            if let selected { open(selected) }
        }
        // A new query starts from its best result.
        .onChange(of: query) { selectedResult = nil }
        .background {
            SettingsSearchKeyMonitor(isActive: !ids.isEmpty) { offset in
                selectedResult = PocketSettingsSearchSelection.moved(selectedResult, by: offset, in: ids)
                // Focus stays in the field, so VoiceOver does not read the row by itself.
                if let entry = selectedResult.flatMap(PocketSettingsIndex.shared.entry) {
                    AccessibilityNotification.Announcement(entry.spokenPath).post()
                }
            }
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 215, max: 260)
        .toolbar(removing: .sidebarToggle)
    }

    /// Without a query the sidebar selects the open page; with one it selects the result ↓/↑ reached. Clicking a
    /// result opens it.
    private func selection(_ current: Row?) -> Binding<Row?> {
        Binding { current } set: { row in
            switch row {
            case .page(let page)?: navigation.section = page
            case .result(let id)?: open(id)
            case nil: break
            }
        }
    }

    private func open(_ id: String) {
        selectedResult = id
        show(id)
    }
}

extension PocketModel {
    /// Opens the page of a setting found by a search and marks the setting there: a page of the Settings window, or the
    /// main window on the tool and tab that have it. Unknown ids open nothing.
    func show(setting id: String) {
        guard let entry = PocketSettingsIndex.shared.entry(id: id) else { return }
        if let page = entry.toolPage {
            // A tool whose module is off opens too and says so. The Stats Bar has no page for a module that is off,
            // so its items lead to the module's switch like every other link.
            if case .menuBar = page {
                guard navigation.admits(page.owners) else { return }
                open(page)
            } else {
                navigation.showingOffModules { open(page) }
            }
            openMainWindow?()
        }
        PocketSettingsNavigation.shared.show(setting: id)
    }
}

/// A result: the setting, and under it the page and section it is on.
private struct PocketSettingsSearchResultRow: View {
    let entry: PocketSettingsIndex.Entry

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: entry.item.title).lineLimit(2)
                Text(verbatim: entry.search.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        } icon: {
            Image(systemName: entry.symbol)
        }
        .help(Text(verbatim: entry.search.subtitle + SettingsSearchItem.pathSeparator + entry.item.title))
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// A settings page that scrolls to and marks the row a search result or a link opened.
struct PocketSettingsPage<Content: View>: View {
    let page: PocketSettingsNavigation.Section
    /// Runs before the row is shown, with its id; a page clears what could hide the row (a filter).
    var willShow: (String) -> Void = { _ in }
    @ViewBuilder let content: Content

    var body: some View {
        SettingsSearchReveal(accepts: { $0.settingsPage == page }, willShow: willShow) { content }
    }
}

/// Scrolls to and marks the row a search result or a link opened on the page inside: a settings page, or the main
/// window's page.
struct SettingsSearchReveal<Content: View>: View {
    /// While false the request waits: the main window's page is rebuilt when the window opens.
    var isActive = true
    /// Whether the entry's row is on the page inside.
    let accepts: (PocketSettingsIndex.Entry) -> Bool
    var willShow: (String) -> Void = { _ in }
    @ViewBuilder let content: Content
    @ObservedObject private var navigation = PocketSettingsNavigation.shared
    @State private var request: Request?
    /// The row that is marked: the setting's own, or the nearest one shown.
    @State private var marked: String?
    @State private var rows = SettingsSearchRows()
    @PocketReduceMotion private var reduceMotion

    private struct Request: Equatable {
        let target: SettingsSearchTarget
        let highlight: PocketSettingsNavigation.Highlight
    }

    private struct Trigger: Equatable {
        let highlight: PocketSettingsNavigation.Highlight?
        let isActive: Bool
    }

    var body: some View {
        ScrollViewReader { proxy in
            content
                .environment(\.settingsSearchHighlight, marked)
                .environment(\.settingsSearchTarget, request?.target)
                .environment(\.settingsSearchRows, rows)
                .onChange(of: Trigger(highlight: navigation.highlight, isActive: isActive), initial: true) { _, trigger in
                    guard trigger.isActive else { return clear() }
                    guard let highlight = trigger.highlight,
                          let entry = PocketSettingsIndex.shared.entry(id: highlight.id), accepts(entry) else { return }
                    navigation.highlight = nil
                    guard !highlight.isExpired() else { return }
                    willShow(highlight.id)
                    marked = nil
                    request = Request(target: SettingsSearchTarget(id: highlight.id), highlight: highlight)
                }
                .task(id: request) {
                    guard let request else { return }
                    AccessibilityNotification.Announcement(request.highlight.announcement).post()
                    do {
                        try await reveal(request.target.id, with: proxy)
                    } catch {
                        // Another request took over and clears the mark, or the page went away (`onDisappear`).
                        return
                    }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) { marked = nil }
                    self.request = nil
                }
                // A request left behind would run again when the window opens next.
                .onDisappear(perform: clear)
        }
    }

    private func clear() {
        marked = nil
        request = nil
    }

    /// Marks the row, or the nearest shown one while the row is missing. A page that is still loading gets its rows
    /// later, so the row, and until it is there a nearer one, is looked for a little longer.
    private func reveal(_ id: String, with proxy: ScrollViewProxy) async throws {
        func mark(_ row: String) {
            marked = row
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo(row, anchor: .center) }
        }
        // The page's rows, or those of a cleared filter, lay out first.
        try await Task.sleep(for: .milliseconds(150))
        var standIn: String?
        for attempt in 0..<30 {
            if rows.ids.contains(id) {
                mark(id)
                try await Task.sleep(for: .seconds(3))
                return
            }
            // A list that builds only the rows in view builds this one when it is scrolled to.
            proxy.scrollTo(id, anchor: .center)
            if attempt >= 4, let nearest = PocketSettingsIndex.shared.nearestRow(to: id, shown: rows.ids), nearest != standIn {
                mark(nearest)
                if standIn == nil {
                    AccessibilityNotification.Announcement(String(localized: "Bu ayar şu anda gösterilmiyor; en yakın bölüm işaretlendi.")).post()
                }
                standIn = nearest
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        // One found on the last tries stays long enough to be seen.
        if standIn != nil { try await Task.sleep(for: .seconds(1)) }
    }
}

/// ↓ and ↑ in the sidebar's search field move the selection among the results, as in System Settings. The field is
/// AppKit's and SwiftUI key handlers do not see its keys, so a local monitor reads them while it is being edited.
/// The Settings window has no other search field.
private struct SettingsSearchKeyMonitor: NSViewRepresentable {
    var isActive: Bool
    var move: (Int) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        context.coordinator.install()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isActive = isActive
        context.coordinator.move = move
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator {
        weak var view: NSView?
        var isActive = false
        var move: (Int) -> Void = { _ in }
        private var monitor: Any?

        func install() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let consumed = MainActor.assumeIsolated { self?.handle(event) ?? false }
                return consumed ? nil : event
            }
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard isActive, let window = view?.window, event.window === window,
                  let editor = window.firstResponder as? NSTextView, editor.delegate is NSSearchField,
                  // Input methods keep the arrows while composing.
                  !editor.hasMarkedText(),
                  let offset = Self.offset(keyCode: event.keyCode, modifiers: event.modifierFlags) else { return false }
            move(offset)
            return true
        }

        /// ↓ is one row down, ↑ one up; with a modifier the field keeps the key (⇧↑ selects text).
        static func offset(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Int? {
            guard modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return nil }
            switch keyCode {
            case 125: return 1
            case 126: return -1
            default: return nil
            }
        }
    }
}
