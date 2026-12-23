import AppKit
import MacPocketCore
import MacPocketSSH
import SwiftUI
import MacPocketUI

/// Settings › Kısayollar: every shortcut MacPocket owns, read from where the app registers or binds them. Global
/// shortcuts are grouped by the tool that sets them, with a way there and a warning when they cannot work; the
/// window's menu shortcuts follow.
struct PocketShortcutSettings: View {
    var model: PocketModel
    @ObservedObject private var modules = PocketModuleRuntime.shared
    @State private var systemShortcuts: [SystemShortcuts.Shortcut] = []

    private static let global = SettingsSearchItem("shortcuts.global", section: "Kısayollar", title: "Her yerde çalışan kısayollar",
                                                   keywords: "global shortcuts hotkeys keyboard klavye kısayol tuş çakışma conflict")
    private static let window = SettingsSearchItem("shortcuts.window", section: "Kısayollar", title: "MacPocket penceresindeki kısayollar",
                                                   keywords: "menu shortcuts window keyboard klavye kısayol menü komut command")
    static let searchItems = [global, window]

    var body: some View {
        let groups = PocketShortcutOverview.groups(entries: globalEntries, system: systemShortcuts)
        Form {
            Section(Self.global.title) {
                Text(groups.isEmpty
                     ? "Şu an açık bir genel kısayol yok. Bir aracın sayfasında kısayol atayınca burada listelenir."
                     : "Bu kısayollar MacPocket arka plandayken de çalışır. Birini değiştirmek için Göster ile atandığı yere git.")
                    .foregroundStyle(.secondary)
                    .settingsSearchAnchor(Self.global)
            }
            ForEach(groups) { group in
                Section {
                    ForEach(group.rows) { row($0) }
                } header: {
                    HStack {
                        Text(group.title)
                        Spacer()
                        Button("Göster") { show(group.destination) }
                            .controlSize(.small)
                            .accessibilityLabel(Text("\(group.title) sayfasını aç"))
                            .help("Kısayolları atandıkları yerde değiştir")
                    }
                }
            }
            Section {
                ForEach(Array(menuRows.enumerated()), id: \.element.title) { index, item in
                    LabeledContent(item.title) { keys(item.keys) }
                        // The section has no row of its own; its first row is where a search for it lands.
                        .settingsSearchAnchor(index == 0 ? Self.window : nil)
                }
            } header: {
                Text(Self.window.title)
            } footer: {
                Text("Pencere kısayolları yalnızca MacPocket öndeyken çalışır ve değiştirilemez.")
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: readSystemShortcuts)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            readSystemShortcuts()
        }
    }

    private func row(_ row: PocketShortcutOverview.Row) -> some View {
        LabeledContent {
            keys(row.keys)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                if let problem = row.problem {
                    Label {
                        Text(problem).foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .font(.caption)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func keys(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary)
    }

    /// The registered global shortcuts, plus SSH Quick Connect, which its own package registers.
    private var globalEntries: [PocketShortcutRegistry.Entry] {
        var entries = Array(PocketShortcutRegistry.shared.entries.values)
        if modules.available.contains(.ssh), let ssh = SSHRuntime.quickConnectShortcut {
            entries.append(.init(owner: .sshQuickConnect,
                                 combo: KeyCombo(keyCode: UInt16(clamping: ssh.keyCode), modifiers: .init(eventFlags: ssh.modifiers)),
                                 registered: true))
        }
        return entries
    }

    private var menuRows: [(title: String, keys: String)] {
        let menu = PocketMenuShortcut.allCases
            .filter { $0 != .commandBar || modules.available.contains(.commandBar) }
            .map { ($0.title, $0.keyboardShortcut.displayName) }
        let settings = [(String(localized: "Ayarlar"), "⌘,")]
        let pages = PocketPage.allCases.compactMap { page -> (String, String)? in
            guard let key = page.menuShortcutKey,
                  ModuleVisibility.isVisible(owners: page.owners, available: modules.available) else { return nil }
            return (page.localizedTitle, "⌘" + String(key))
        }
        return (menu + settings + pages).map { (title: $0.0, keys: $0.1) }
    }

    private func readSystemShortcuts() {
        systemShortcuts = SystemShortcuts.enabled(in: SystemShortcuts.readStored())
    }

    private func show(_ destination: CatalogTarget) {
        model.open(destination)
        model.openMainWindow?()
    }
}

/// The overview's rows: shortcuts grouped by the page or tool that sets them, with what keeps one from working.
enum PocketShortcutOverview {
    struct Row: Identifiable, Equatable {
        let id: String
        let title: String
        let keys: String
        let problem: String?
    }

    struct Group: Identifiable {
        let title: String
        let destination: CatalogTarget
        let rows: [Row]
        var id: String { title }
    }

    @MainActor
    static func groups(entries: [PocketShortcutRegistry.Entry], system: [SystemShortcuts.Shortcut]) -> [Group] {
        let clashes = ShortcutClashes.find(entries.filter(\.registered).map { ($0.id, $0.combo) }, system: system)
        let titles = Dictionary(entries.map { ($0.id, $0.owner.title) }) { first, _ in first }
        let byDestination = Dictionary(grouping: entries) { $0.owner.destination.overviewTitle }
        return byDestination.map { title, entries in
            let rows = entries.sorted { ($0.owner.order, $0.owner.title) < ($1.owner.order, $1.owner.title) }.map { entry in
                Row(id: entry.id, title: entry.owner.title, keys: KeyComboPresentation.displayName(entry.combo),
                    problem: problem(entry, clash: clashes[entry.id], titles: titles))
            }
            return Group(title: title, destination: entries[0].owner.destination, rows: rows)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private static func problem(_ entry: PocketShortcutRegistry.Entry, clash: ShortcutClash?, titles: [String: String]) -> String? {
        guard entry.registered else { return String(localized: "macOS bu kısayolu kabul etmedi; başka bir uygulama kullanıyor olabilir.") }
        switch clash {
        case .sharedWith(let others):
            let names = others.compactMap { titles[$0] }.joined(separator: ", ")
            return String(localized: "Aynı tuşlar: \(names)")
        case .system(let id):
            return String(localized: "macOS’un “\(systemShortcutName(id))” kısayoluyla aynı")
        case nil:
            return nil
        }
    }

    /// Names of the macOS shortcuts people most often collide with; the rest are named generically.
    static func systemShortcutName(_ id: Int) -> String {
        switch id {
        case 28, 29, 30, 31, 184: String(localized: "Ekran Görüntüsü")
        case 32, 34: String(localized: "Mission Control")
        case 33, 35: String(localized: "Uygulama Pencereleri")
        case 36, 37: String(localized: "Masaüstünü Göster")
        case 52: String(localized: "Dock’u Gizle veya Göster")
        case 60, 61: String(localized: "Giriş Kaynağı")
        case 64: "Spotlight"
        case 65: String(localized: "Finder Araması")
        case 79, 80, 81, 82: String(localized: "Alanlar Arasında Geç")
        case 118...133: String(localized: "Masaüstüne Geç")
        case 160: "Launchpad"
        case 163: String(localized: "Bildirim Merkezi")
        default: String(localized: "Klavye Kısayolları")
        }
    }
}

extension CatalogTarget {
    /// The name of the page or tool a shortcut is set on.
    var overviewTitle: String {
        switch self {
        case .tool(let tool): tool.localizedTitle
        case .page(let page): page.localizedTitle
        default: String(localized: "Diğer")
        }
    }
}

extension KeyCombo.Modifiers {
    init(eventFlags: NSEvent.ModifierFlags) {
        self = []
        if eventFlags.contains(.control) { insert(.control) }
        if eventFlags.contains(.option) { insert(.option) }
        if eventFlags.contains(.command) { insert(.command) }
        if eventFlags.contains(.shift) { insert(.shift) }
    }
}
