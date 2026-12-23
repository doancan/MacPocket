import AppKit
import ApplicationServices
import Combine
import MacPocketClipboard
import MacPocketCore
import MacPocketSSH
import MacPocketUI

@MainActor
final class CommandBarService: ObservableObject {
    static let shared = CommandBarService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("CommandBarService")
    #endif

    struct Entry: Identifiable {
        enum Target {
            case tool(String), practical(PracticalTool), quick(QuickAction), application(URL), window(String, owner: pid_t)
            case clipboard(UUID), parameter(ParameterCommand), calculation(CalculatorAnswer), ssh(SSHSection), sshQuickConnect
            case control(CommandBarControl)
            /// A setting by its Settings search id, with the modules its row belongs to.
            case setting(String, owners: Set<PocketModule>)

            /// The modules the result belongs to; results of modules that are off are not offered.
            var owners: Set<PocketModule> {
                switch self {
                case .tool(let id): CatalogTarget.owners(ofCatalogID: id)
                case .ssh, .sshQuickConnect: [.ssh]
                case .clipboard: [.clipboard]
                case .setting(_, let owners): owners
                case .control(let control): control.owners
                case .practical, .quick, .application, .window, .parameter, .calculation: []
                }
            }
        }
        let search: CommandSearchEntry
        let symbol: String
        let target: Target
        var id: String { search.id }
        var canRemember: Bool { id != Self.fromQueryID && ![.window, .clipboard].contains(search.kind) }
        /// Said in place of the title: a copied credential's title still shows a few of its characters.
        var spokenTitle: String?
        /// Whether ⌥↩ pastes something else than ↩: a copied image has no plain text.
        var pastesPlainText = false
        /// What VoiceOver says when the arrow keys reach the row; never the searchable text behind it.
        var spoken: String { [spokenTitle ?? search.title, search.kind.localizedTitle].joined(separator: ", ") }
        /// The row built from the query itself, a parameter command or a calculation: never remembered or pinned.
        static let fromQueryID = "parameter"
    }

    @Published var query = "" { didSet { updateResults(reset: true) } }
    @Published var kind: CommandSearchEntry.Kind? { didSet { updateResults(reset: true) } }
    @Published private(set) var results: [Entry] = []
    @Published var selectedID: String?
    @Published private(set) var loading = false
    @Published private(set) var message: String?
    @Published private(set) var shortcutRegistered = false
    @Published var shortcut: KeyCombo? {
        didSet {
            defaults.set(try? JSONEncoder().encode(shortcut), forKey: Self.shortcutKey)
            registerShortcut()
        }
    }
    var recordingShortcut = false { didSet { registerShortcut() } }
    private(set) var moduleRunning = false
    private weak var model: PocketModel?
    private var entries: [Entry] = []
    /// An entry is built again when the item's text, secret mark or source app changes.
    private struct ClipboardEntrySource: Equatable, Sendable {
        let content: ClipboardContent
        let secret: ClipboardItem.SecretMark?
        let sourceName: String?
    }
    private var clipboardSearches = CommandSearchCache<UUID, ClipboardEntrySource>()
    private var windowCatalog = WindowCatalog()
    private let inventory = ApplicationInventory()
    private var applications: [InstalledApplication] = []
    private var applicationsReadAt = Date.distantPast
    private var refreshTask: Task<Void, Never>?
    private var refreshGeneration = UUID()
    private var previousApplication: NSRunningApplication?
    private lazy var hotKey = PocketGlobalHotKey(owner: .commandBar) { [weak self] in self?.toggle() }
    private lazy var panel = CommandBarPanelController(service: self)
    private(set) var recent: [String]
    @Published private(set) var pinned: Set<String>
    private let defaults: UserDefaults
    private var settingsObservers: [AnyCancellable] = []
    private static let shortcutKey = "MacPocket.commandBar.shortcut"
    private static let recentKey = "MacPocket.commandBar.recent"
    private static let pinnedKey = "MacPocket.commandBar.pinned"

    /// The app uses `shared`; tests pass their own preferences.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        shortcut = Self.storedShortcut(in: defaults)
        recent = Self.storedRecent(in: defaults)
        pinned = Self.storedPinned(in: defaults)
        // Follows Settings › Import and Reset, so the next pin or run does not save the older list over them.
        settingsObservers = [
            DefaultsKeyObserver.shared.follow([Self.shortcutKey], in: defaults, into: self, \.shortcut, load: Self.storedShortcut(in:)),
            DefaultsKeyObserver.shared.follow([Self.recentKey], in: defaults, into: self, \.recent, load: Self.storedRecent(in:)),
            DefaultsKeyObserver.shared.follow([Self.pinnedKey], in: defaults, into: self, \.pinned, load: Self.storedPinned(in:)),
        ]
    }

    private static func storedShortcut(in defaults: UserDefaults) -> KeyCombo? {
        guard let data = defaults.data(forKey: shortcutKey) else { return KeyCombo(keyCode: 49, modifiers: [.option]) }
        return (try? JSONDecoder().decode(KeyCombo?.self, from: data)) ?? nil
    }

    private static func storedRecent(in defaults: UserDefaults) -> [String] { defaults.stringArray(forKey: recentKey) ?? [] }

    private static func storedPinned(in defaults: UserDefaults) -> Set<String> { Set(defaults.stringArray(forKey: pinnedKey) ?? []) }

    func start(model: PocketModel) {
        guard !moduleRunning, PocketModule.commandBar.isAvailable() else { return }
        self.model = model
        moduleRunning = true
        registerShortcut()
    }

    func stopForModule() {
        moduleRunning = false
        close()
        hotKey.unregister()
        shortcutRegistered = false
        model = nil
        applications = []
        clipboardSearches = CommandSearchCache()
        windowCatalog = WindowCatalog()
        applicationsReadAt = .distantPast
    }

    private static func includes(_ source: String) -> Bool {
        UserDefaults.standard.object(forKey: "MacPocket.commandBar." + source) as? Bool ?? true
    }

    func clearRecent() {
        recent = []
        defaults.removeObject(forKey: Self.recentKey)
        updateResults(reset: false)
    }

    private func registerShortcut() {
        guard moduleRunning, !recordingShortcut, let shortcut else {
            hotKey.unregister()
            shortcutRegistered = false
            return
        }
        shortcutRegistered = hotKey.register(shortcut)
    }

    func toggle() { panel.isVisible ? close() : show() }

    /// Whether the app list is read again when the bar opens.
    static func applicationsAreStale(readAt: Date, now: Date) -> Bool { readAt.hasPassed(60, now: now) }

    func show() {
        guard moduleRunning else { return }
        if !panel.isVisible { previousApplication = NSWorkspace.shared.frontmostApplication }
        query = ""
        kind = nil
        message = nil
        refreshGeneration = UUID()
        let generation = refreshGeneration
        entries = builtInEntries()
        updateResults(reset: true)
        panel.show()
        refreshTask?.cancel()
        loading = true
        let includesApplications = Self.includes("applications"), includesWindows = Self.includes("windows")
        // The apps read last time are offered at once, so a quick ⌥Space, a few letters and ↩ finds them; a stale
        // list is read again in the background and swapped in.
        if includesApplications { entries += Self.applicationEntries(applications) }
        updateResults(reset: false)
        let rescan = includesApplications && Self.applicationsAreStale(readAt: applicationsReadAt, now: Date())
        let inventory = inventory, windowCatalog = windowCatalog
        // Dynamic discovery only runs while the palette is open. No polling or window capture is needed.
        refreshTask = Task { [weak self] in
            if let self, refreshGeneration == generation {
                entries += clipboardEntries()
                updateResults(reset: false)
            }
            // The app folders and the windows are read side by side.
            async let scanned: Result<[InstalledApplication], any Error>? = rescan ? await Self.scan(inventory) : nil
            async let windows: WindowCatalogReport? = includesWindows ? windowCatalog.snapshot() : nil
            let found = await scanned
            guard let self, !Task.isCancelled, refreshGeneration == generation else { return }
            switch found {
            case .success(let list)?:
                let cached = Set(Self.applicationEntries(applications).map(\.id))
                applications = list
                applicationsReadAt = Date()
                entries.removeAll { cached.contains($0.id) }
                entries += Self.applicationEntries(list)
            case .failure(let error)?:
                message = error.localizedDescription
            case nil:
                break
            }
            updateResults(reset: false)
            guard let report = await windows, !Task.isCancelled, refreshGeneration == generation else {
                if !Task.isCancelled, refreshGeneration == generation { loading = false }
                return
            }
            if !report.accessibilityGranted { message = String(localized: "Pencere başlıkları ve pencere seçimi için Erişilebilirlik izni gerekir.") }
            entries += report.windows.filter { $0.processID != getpid() && $0.isRealWindow }.map { window in
                Entry(search: .init(id: "window:\(window.id)", title: window.title.isEmpty ? window.application : window.title,
                                    subtitle: window.application, kind: .window), symbol: "macwindow", target: .window(window.id, owner: window.processID))
            }
            loading = false
            updateResults(reset: false)
        }
    }

    private static func scan(_ inventory: ApplicationInventory) async -> Result<[InstalledApplication], any Error> {
        do { return .success(try await inventory.scan()) } catch { return .failure(error) }
    }

    static func applicationEntries(_ applications: [InstalledApplication]) -> [Entry] {
        applications.map { app in
            Entry(search: .init(id: "app:\(app.url.path)", title: app.name, subtitle: app.url.deletingLastPathComponent().path,
                                keywords: app.bundleID, kind: .application), symbol: "app", target: .application(app.url))
        }
    }

    func close() {
        refreshGeneration = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        loading = false
        panel.close()
        entries = []
        results = []
        selectedID = nil
    }

    /// The clipboard history's entries, built after the panel is up: the first opening normalizes up to a thousand
    /// items, later ones only the items that are new or changed.
    private func clipboardEntries() -> [Entry] {
        guard Self.includes("clipboard"), PocketModule.clipboard.isAvailable() else { return [] }
        let history = String(localized: "Pano Geçmişi")
        let items = ClipboardService.shared.history.items.prefix(1000)
        let searches = clipboardSearches.entries(for: items, key: \.id,
                                                  source: { ClipboardEntrySource(content: $0.content, secret: $0.secret, sourceName: $0.sourceName) }) { item in
            CommandSearchEntry(id: "clipboard:\(item.id)", title: item.title,
                               subtitle: history + (item.sourceName.map { " · " + $0 } ?? ""),
                               keywords: String((item.content.plainText ?? "").prefix(CommandSearch.maximumClipboardTextCharacters)), kind: .clipboard)
        }
        return zip(items, searches).map { item, search in
            Entry(search: search, symbol: "doc.on.clipboard", target: .clipboard(item.id), spokenTitle: item.spokenTitle,
                  pastesPlainText: item.content.kind != .image)
        }
    }

    func builtInEntries() -> [Entry] {
        let first = ["screenshot", "window-switcher", "clipboard", "screen-grab", "brightness", "quick-actions"]
        let catalog = HubTool.catalog.enumerated().sorted { a, b in
            let left = first.firstIndex(of: a.element.id) ?? (first.count + a.offset)
            let right = first.firstIndex(of: b.element.id) ?? (first.count + b.offset)
            return left < right
        }.map(\.element)
        var rows = catalog.map { tool in
            Entry(search: .init(id: "tool:\(tool.id)", title: tool.title, subtitle: tool.description,
                                keywords: tool.searchKeywords, kind: .tool), symbol: tool.icon, target: .tool(tool.id))
        }
        rows += PocketSearchTab.all.map { tab in
            Entry(search: .init(id: "tool:\(tab.id)", title: tab.title, subtitle: tab.detail,
                                keywords: tab.keywords + " " + tab.page.localizedTitle, kind: .tool),
                  symbol: tab.symbol, target: .tool(tab.id))
        }
        rows += PracticalTool.allCases.map { tool in
            Entry(search: .init(id: "practical:\(tool.id)", title: tool.localizedTitle, subtitle: tool.detail,
                                keywords: tool.id, kind: .tool), symbol: tool.symbol, target: .practical(tool))
        }
        rows += QuickAction.allCases.map { action in
            Entry(search: .init(id: "action:\(action.id)", title: action.title,
                                subtitle: QuickActionService.asksFirst(action) ? String(localized: "Onaylamak için Hızlı İşlemler’i aç") : action.detail,
                                kind: .action), symbol: action.symbol, target: .quick(action))
        }
        let state = controlState
        rows += CommandBarControl.offered(in: state).map { $0.entry(in: state) }
        rows += SSHSection.allCases.map { section in
            Entry(search: .init(id: "ssh:" + section.rawValue,
                                title: section.localizedTitle, subtitle: String(localized: "SSH Yöneticisi"),
                                keywords: "ssh config host server key known_hosts backup terminal", kind: .tool),
                  symbol: section.icon, target: .ssh(section))
        }
        rows.append(Entry(search: .init(id: "ssh:quick-connect", title: String(localized: "SSH Hızlı Bağlan"),
                                        keywords: "ssh connect terminal", kind: .action),
                          symbol: "terminal", target: .sshQuickConnect))
        rows += PocketSettingsIndex.shared.entries.map { entry in
            Entry(search: entry.search, symbol: entry.symbol, target: .setting(entry.id, owners: entry.item.owners))
        }
        return ModuleVisibility.visible(rows, available: PocketModuleRuntime.shared.available, owners: \.target.owners)
    }

    private var controlState: CommandBarControl.State {
        let recorder = ScreenRecorderService.shared
        return CommandBarControl.State(recorderRunning: recorder.moduleRunning, recording: recorder.isRecording, paused: recorder.isPaused,
                                       recorderBusy: recorder.transitioning || recorder.isSaving, awake: model?.awakeSession)
    }

    /// Settings are found by name: an empty query lists tools and apps, and only the settings that were pinned or
    /// opened before.
    static func offered(_ entries: [Entry], query: String, kind: CommandSearchEntry.Kind?, remembered: Set<String>) -> [Entry] {
        guard kind != .setting, query.allSatisfy(\.isWhitespace) else { return entries }
        return entries.filter { $0.search.kind != .setting || remembered.contains($0.id) }
    }

    private func updateResults(reset: Bool) {
        let searched = Self.offered(entries, query: query, kind: kind, remembered: pinned.union(recent))
        let ordered = CommandSearch.results(searched.map(\.search), query: query, kind: kind, recent: recent, pinned: pinned)
        let map = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        results = ordered.compactMap { map[$0.id] }
        // A validated parameter command or a calculation is an exact answer to the input, even though its title
        // does not match the typed text.
        if kind == nil || kind == .action, let row = queryRow() { results.insert(row, at: 0) }
        if reset || !results.contains(where: { $0.id == selectedID }) { selectedID = results.first?.id }
    }

    private func queryRow() -> Entry? {
        if let parameter = ParameterCommand.parse(query) {
            let title: String
            let symbol: String
            switch parameter {
            case .brightness(let percent): title = String(localized: "Parlaklığı \(pocketPercent(Double(percent))) yap")
            symbol = "sun.max"
            case .keepAwake(let minutes): title = String(localized: "\(minutes) dakika uyanık tut")
            symbol = "cup.and.saucer"
            }
            return Entry(search: .init(id: Entry.fromQueryID, title: title, subtitle: String(localized: "Komutu çalıştır"), kind: .action),
                         symbol: symbol, target: .parameter(parameter))
        }
        guard let answer = CommandCalculator.evaluate(query, locale: pocketLocale) else { return nil }
        return Entry(search: .init(id: Entry.fromQueryID, title: answer.display, subtitle: String(localized: "Sonucu kopyala"), kind: .action),
                     symbol: "equal.circle", target: .calculation(answer))
    }

    func move(by offset: Int) {
        guard !results.isEmpty else { return }
        let index = results.firstIndex { $0.id == selectedID } ?? 0
        selectedID = results[min(max(index + offset, 0), results.count - 1)].id
    }

    func togglePin(_ row: Entry) {
        guard row.canRemember else { return }
        if !pinned.insert(row.id).inserted { pinned.remove(row.id) }
        defaults.set(pinned.sorted(), forKey: Self.pinnedKey)
        updateResults(reset: false)
    }

    /// How ↩ runs a row: ⌥↩ pastes a clipboard row as plain text, ⌘↩ shows an app in Finder. Other rows run
    /// as usual.
    enum Way: Equatable { case standard, plainText, reveal }

    var selectedRow: Entry? { results.first { $0.id == selectedID } }

    func executeSelected(_ way: Way = .standard) {
        guard let row = selectedRow else { return }
        execute(row, way: way)
    }

    /// ⌘1–⌘9: the nth result as listed.
    func execute(resultAt index: Int) {
        guard results.indices.contains(index) else { return }
        execute(results[index])
    }

    func execute(_ row: Entry, way: Way = .standard) {
        guard moduleRunning else { return }
        if row.canRemember {
            recent = Array(([row.id] + recent.filter { $0 != row.id }).prefix(30))
            defaults.set(recent, forKey: Self.recentKey)
        }
        close()
        switch row.target {
        case .ssh(let section): SSHRuntime.shared.open(section)
        case .sshQuickConnect: SSHRuntime.shared.showQuickConnect()
        case .tool(let id): openTool(id)
        case .setting(let id, _):
            Self.show(setting: id, in: model) { PocketModuleRuntime.shared.openSettingsWindow() }
        case .practical(let tool):
            PracticalWorkspace.shared.selected = tool
            model?.navigation.open(.practical)
            model?.openMainWindow?()
        case .quick(let action):
            let asks = QuickActionService.shared.request(action) { outcome in
                if let outcome { PocketToast.show(outcome.text, symbol: "info.circle") }
            }
            if asks { openTool("quick-actions") }
        case .application(let url) where way == .reveal:
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .application(let url):
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if let error { Task { @MainActor in PocketToast.show(error.localizedDescription, symbol: "exclamationmark.triangle") } }
            }
        case .window(let id, let owner):
            // A frozen app cannot answer the Accessibility calls that bring its window forward.
            AppFreezerService.shared.thaw(owner)
            Task { do { try await windowCatalog.focus(id) } catch { PocketToast.show(error.localizedDescription, symbol: "exclamationmark.triangle") } }
        case .clipboard(let id):
            guard PocketModule.clipboard.isAvailable(), let item = ClipboardService.shared.history.items.first(where: { $0.id == id }) else { return }
            // The clipboard's own paste: it waits for the previous app to come forward and says why when it can't.
            ClipboardService.shared.paste(item, plain: way == .plainText, into: previousApplication) { problem in
                PocketToast.show(problem, symbol: "exclamationmark.triangle")
            }
        case .parameter(let command): executeParameter(command)
        case .control(let control): run(control)
        case .calculation(let answer):
            // Copy only, whatever the modifier: pasting into the previous app would need Accessibility.
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(answer.copyValue, forType: .string)
            PocketToast.show(String(localized: "Panoya kopyalandı: \(answer.copyValue)"), symbol: "doc.on.doc")
        }
    }

    /// The state may have changed while the bar was open (a recording ended, say); then the row does nothing.
    private func run(_ control: CommandBarControl) {
        guard control.isOffered(in: controlState) else { return }
        let recorder = ScreenRecorderService.shared
        switch control {
        case .startRecording: Task { await recorder.begin() }
        case .stopRecording: Task { await recorder.stop() }
        case .pauseRecording, .resumeRecording: recorder.togglePause()
        case .stopKeepingAwake:
            guard let model else { return }
            Task {
                let outcome = await KeepAwakeIntentRunner.stop(model: model)
                PocketToast.show(outcome.message, symbol: outcome.awake ? "exclamationmark.triangle" : "cup.and.saucer")
            }
        }
    }

    /// Only a setting on a tool page needs the model, for the main window; the Settings window's own do without it.
    static func show(setting id: String, in model: PocketModel?, openSettingsWindow: () -> Void) {
        guard PocketSettingsIndex.shared.entry(id: id)?.settingsPage != nil else { model?.show(setting: id); return }
        PocketSettingsNavigation.shared.show(setting: id)
        openSettingsWindow()
    }

    private func openTool(_ id: String) {
        if id == "shelf", PocketModule.shelf.isAvailable() { ShelfService.shared.show(); return }
        model?.openCatalogTool(id)
        model?.openMainWindow?()
    }

    private func executeParameter(_ command: ParameterCommand) {
        switch command {
        case .keepAwake(let minutes):
            Task {
                await model?.startAwake(duration: Double(minutes) * 60)
                if let error = model?.awakeError { PocketToast.show(error, symbol: "exclamationmark.triangle") }
                else { PocketToast.show(String(localized: "Mac \(minutes) dakika uyanık tutulacak"), symbol: "cup.and.saucer") }
            }
        case .brightness(let percent):
            guard PocketModule.displays.isAvailable() else { openTool("brightness"); return }
            let service = DisplayBrightnessService.shared
            let pointer = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
            let id = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            guard let display = service.displays.first(where: { $0.id == id }) else { openTool("brightness"); return }
            service.setLevel(Double(percent) / 100, for: display.id)
            if let actual = service.displays.first(where: { $0.id == display.id }) {
                PocketToast.show(String(localized: "\(actual.name): \(pocketPercent(actual.level * 100)) parlaklık"), symbol: "sun.max")
            }
        }
    }
}

#if DEBUG
extension CommandBarService {
    var diagnosticPanelWindow: NSWindow? { panel.diagnosticWindow }
    var diagnosticPanelResign: [String: Bool]? { panel.diagnosticResign }
    var moduleDiagnosticResources: [String: Int] {
        panel.diagnosticResources.merging(["discoveryTask": refreshTask == nil ? 0 : 1, "shortcut": shortcutRegistered ? 1 : 0]) { a, _ in a }
    }
}
#endif
