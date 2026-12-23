import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Every setting the Settings search and the Command Bar find, gathered from the items the settings pages list next
/// to their rows. Built on the first search (a static is created when first read), never at launch; titles follow
/// the language chosen at launch.
@MainActor
struct PocketSettingsIndex {
    struct Entry: Identifiable {
        let page: PocketSettingsNavigation.Section
        let item: SettingsSearchItem
        let search: CommandSearchEntry
        var id: String { item.id }

        /// What VoiceOver says when the row is shown: "Genel, Başlangıç, Dock’ta göster" (commas, which it pauses at);
        /// a page is its title.
        var spokenPath: String {
            guard !isPage else { return page.title }
            let section = item.section == page.title ? [] : [item.section]
            return ([page.title] + section + [item.title]).joined(separator: ", ")
        }
        /// The page itself, found by its name.
        var isPage: Bool { item.id == Self.pageID(page) }

        static func pageID(_ page: PocketSettingsNavigation.Section) -> String { "page." + page.searchID }
    }

    static let shared = PocketSettingsIndex(translation: englishTranslation)
    let entries: [Entry]
    private let byID: [String: Entry]

    /// `translation` gives a source key's text in the other language, or nil.
    init(pages: [PocketSettingsNavigation.Section] = PocketSettingsNavigation.Section.allCases, translation: (String) -> String?) {
        let settings = String(localized: "Ayarlar")
        entries = pages.flatMap { page in
            // The page first: its name ranks it above a setting that only mentions it ("kısayol" finds Shortcuts
            // before Text Shortcuts).
            let item = SettingsSearchItem(id: Entry.pageID(page), section: "", title: page.title, keywords: page.searchKeywords)
            return [Entry(page: page, item: item, search: item.searchEntry(page: settings))] + page.searchItems.map { item in
                Entry(page: page, item: item,
                      search: item.searchEntry(page: page.title, translations: item.sourceKeys.compactMap(translation)))
            }
        }
        byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func entry(id: String) -> Entry? { byID[id] }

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

    /// `query` starts the search with text; the window starts with none.
    init(navigation: PocketSettingsNavigation, query: String = "") {
        self.navigation = navigation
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
        navigation.show(setting: id)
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
            Image(systemName: entry.page.symbol)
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
    let willShow: (String) -> Void
    let content: Content
    @ObservedObject private var navigation = PocketSettingsNavigation.shared
    @State private var shown: PocketSettingsNavigation.Highlight?
    @PocketReduceMotion private var reduceMotion

    init(page: PocketSettingsNavigation.Section, willShow: @escaping (String) -> Void = { _ in }, @ViewBuilder content: () -> Content) {
        self.page = page
        self.willShow = willShow
        self.content = content()
    }

    var body: some View {
        ScrollViewReader { proxy in
            content
                .environment(\.settingsSearchHighlight, shown?.id)
                .onChange(of: navigation.highlight, initial: true) { _, highlight in
                    guard let highlight, PocketSettingsIndex.shared.entry(id: highlight.id)?.page == page else { return }
                    navigation.highlight = nil
                    willShow(highlight.id)
                    shown = highlight
                }
                .task(id: shown) {
                    guard let target = shown else { return }
                    AccessibilityNotification.Announcement(target.announcement).post()
                    do {
                        // The page's rows, or those of a cleared filter, lay out first.
                        try await Task.sleep(for: .milliseconds(150))
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo(target.id, anchor: .center) }
                        try await Task.sleep(for: .seconds(3))
                    } catch {
                        return
                    }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) { shown = nil }
                }
        }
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
