import AppKit
import MacPocketCore
import MacPocketMenuBarOrganizer
import MacPocketUI
import SwiftUI

extension MenuBarItemGroup {
    var title: LocalizedStringKey {
        switch self {
        case .visible: "Görünür"
        case .hidden: "Gizli"
        case .alwaysHidden: "Hep gizli"
        }
    }

    var symbol: String {
        switch self {
        case .visible: "eye"
        case .hidden: "eye.slash"
        case .alwaysHidden: "eye.trianglebadge.exclamationmark"
        }
    }

    var summary: LocalizedStringKey {
        switch self {
        case .visible: "Her zaman menü çubuğunda."
        case .hidden: "Düğmeye tıklayınca, kısayolla ya da listeden açınca görünür."
        case .alwaysHidden: "Hiç görünmez; yalnız MacPocket listesinden açılır."
        }
    }

    var emptyText: LocalizedStringKey {
        switch self {
        case .visible: "Görünür simge yok."
        case .hidden: MenuBarOrganizerGroups.supportsDragReorder
            ? "Henüz gizli simge yok. Bir satırı buraya sürükle ya da grubunu Gizli yap."
            : "Henüz gizli simge yok. Bir simgenin grubunu Gizli yap."
        case .alwaysHidden: "Hiç görünmesini istemediğin simgeleri buraya taşı."
        }
    }

    /// Order only means something where the items are on the bar at some point.
    var isOrdered: Bool { self != .alwaysHidden }
}

/// The Simgeler tab: toolbar, notes and the three group cards.
struct MenuBarOrganizerItemsTab: View {
    @ObservedObject var service: MenuBarOrganizerService
    @State private var search = ""
    @AppStorage("MacPocket.menuBarOrganizer.orderNoteDismissed") private var orderNoteDismissed = false

    private var matching: [ManagedMenuBarItem] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return service.items.filter { query.isEmpty || "\($0.title) \($0.application)".localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        if !service.permissionGranted {
            PocketEmptyState(title: "Simgeleri görmek için izin gerekli", systemImage: "lock",
                             detail: "Erişilebilirlik izni olmadan menü çubuğu simgeleri okunamaz.") {
                Button("İzin Ver…") { WindowCatalog.requestAccessibilityPermission() }.buttonStyle(.pocketPrimary)
            }
        } else {
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                toolbar
                notes
                content
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var toolbar: some View {
        HStack(spacing: PocketSpacing.s) {
            PocketSearchField("Simge ara…", text: $search).frame(maxWidth: 320)
            if service.changingVisibility {
                ProgressView().controlSize(.small)
                Text("Menü çubuğu güncelleniyor…").font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: PocketSpacing.s)
            Button { Task { await service.refresh() } } label: {
                HStack(spacing: PocketSpacing.xs) {
                    if service.scanning { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
                    Text("Listeyi Yenile")
                }
            }
            .disabled(service.scanning)
            MenuBarOrganizerRevealButton(service: service)
        }
    }

    @ViewBuilder private var notes: some View {
        if !service.enabled, service.isAvailable {
            PocketMessage("Düzenleyici kapalı; bütün simgeler görünür. Grupların korunuyor.", tone: .neutral)
        }
        if !orderNoteDismissed {
            HStack(spacing: PocketSpacing.m) {
                PocketMessage("Sıralarken MacPocket simgeyi menü çubuğunda ⌘ ile sürükler: imleç bir an kendiliğinden hareket eder. Bu sırada fareye dokunma.",
                              tone: .neutral)
                Button("Anladım") { orderNoteDismissed = true }.buttonStyle(.borderless)
            }
        }
        if let error = service.error {
            HStack(spacing: PocketSpacing.m) {
                PocketMessage(error, tone: .warning)
                Button("Yeniden Dene") { service.retryVisibility() }.fixedSize()
            }
        }
        if let itemError = service.itemError {
            HStack(spacing: PocketSpacing.m) {
                PocketMessage(itemError, tone: .warning)
                Button("Listeyi Yenile") { Task { await service.refresh() } }.fixedSize().disabled(service.scanning)
            }
        }
        if !service.unansweredApps.isEmpty {
            // The header's Listeyi Yenile reads them again.
            PocketMessage("Zamanında yanıt vermeyen uygulamalar: \(service.unansweredApps.formatted(.list(type: .and).locale(pocketLocale))). Simgeleri son okunan hâliyle listeleniyor.",
                          tone: .neutral)
        }
        if let failure = service.moveFailure {
            HStack(spacing: PocketSpacing.m) {
                PocketMessage(failure, tone: .warning)
                Button("Yeniden Dene") { service.retryLastMove() }.fixedSize().disabled(service.movingItemID != nil)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if !service.scanned && service.items.isEmpty {
            if service.scanning {
                ScrollView { skeleton }
            } else {
                PocketEmptyState(title: "Menü çubuğu simgesi bulunamadı", systemImage: "menubar.rectangle",
                                 detail: "Simgesi olan bir uygulama açınca burada görünür.") {
                    Button("Listeyi Yenile") { Task { await service.refresh() } }
                }
            }
        } else if service.items.isEmpty {
            PocketEmptyState(title: "Menü çubuğu simgesi bulunamadı", systemImage: "menubar.rectangle",
                             detail: "Simgesi olan bir uygulama açınca burada görünür.") {
                Button("Listeyi Yenile") { Task { await service.refresh() } }
            }
        } else if matching.isEmpty {
            Text("“\(search)” ile eşleşen simge yok.").foregroundStyle(.secondary)
        } else {
            ScrollView {
                MenuBarOrganizerGroups(service: service, items: matching, reorderable: search.isEmpty)
                    .padding(.bottom, PocketSpacing.l)
            }
        }
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            ForEach(MenuBarItemGroup.allCases, id: \.self) { group in
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    PocketSectionHeader(group.title, icon: group.symbol)
                    ForEach(0..<3, id: \.self) { _ in
                        HStack(spacing: PocketSpacing.m) {
                            RoundedRectangle(cornerRadius: 4).frame(width: 20, height: 20)
                            Text(verbatim: "Placeholder application")
                            Spacer()
                        }
                        .frame(minHeight: 36)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .pocketCard()
            }
        }
        .redacted(reason: .placeholder)
        .accessibilityLabel("Simgeler okunuyor…")
    }
}

/// The three group cards in one reorder container, so a row can be dropped into another group.
struct MenuBarOrganizerGroups: View {
    @ObservedObject var service: MenuBarOrganizerService
    let items: [ManagedMenuBarItem]
    /// Off while searching: a filtered list can't express a position on the bar.
    let reorderable: Bool

    private func rows(_ group: MenuBarItemGroup) -> [ManagedMenuBarItem] {
        items.filter { service.settings.group(of: $0.bundleID) == group }
    }

    var body: some View {
        let iconsPerApp = Dictionary(grouping: items, by: \.bundleID).mapValues(\.count)
        if #available(macOS 27, *) {
            reorderableGroups(iconsPerApp: iconsPerApp)
        } else {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                ForEach(MenuBarItemGroup.allCases, id: \.self) { group in
                    let rows = rows(group)
                    card(group, rows: rows) { rowList(group, rows: rows, iconsPerApp: iconsPerApp) }
                }
            }
        }
    }

    /// Drag to reorder needs the macOS 27 reorder container. On macOS 26 rows move with the arrow buttons and
    /// the group menu, so no drag handle is drawn there.
    nonisolated static var supportsDragReorder: Bool {
        if #available(macOS 27, *) { true } else { false }
    }

    /// The container and its reorderable rows are built together, so nothing sits between them on macOS 27.
    @available(macOS 27, *)
    private func reorderableGroups(iconsPerApp: [String: Int]) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            ForEach(MenuBarItemGroup.allCases, id: \.self) { group in
                let rows = rows(group)
                card(group, rows: rows) { rowList(group, rows: rows, iconsPerApp: iconsPerApp).reorderable(collectionID: group) }
            }
        }
        .reorderContainer(for: ManagedMenuBarItem.self, in: MenuBarItemGroup.self) { difference in
            apply(difference)
        }
    }

    private func card(_ group: MenuBarItemGroup, rows: [ManagedMenuBarItem], @ViewBuilder rowViews: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader(group.title, icon: group.symbol) {
                Text(rows.count.formatted()).monospacedDigit()
                    .accessibilityLabel(Text("\(rows.count) simge"))
            }
            Text(group.summary).font(.subheadline).foregroundStyle(.secondary)
            if rows.isEmpty {
                Text(group.emptyText).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            }
            VStack(spacing: 0) {
                rowViews()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
        .disabled(!service.enabled && service.isAvailable)
    }

    private func rowList(_ group: MenuBarItemGroup, rows: [ManagedMenuBarItem], iconsPerApp: [String: Int]) -> some DynamicViewContent<[ManagedMenuBarItem]> {
        ForEach(rows) { item in
            VStack(spacing: 0) {
                if item.id != rows.first?.id { Divider() }
                MenuBarOrganizerRow(service: service, item: item, group: group,
                                    previous: neighbour(of: item, in: rows, offset: -1), next: neighbour(of: item, in: rows, offset: 1),
                                    siblings: iconsPerApp[item.bundleID] ?? 1,
                                    showsHandle: Self.supportsDragReorder && reorderable && group.isOrdered)
            }
        }
    }

    private func neighbour(of item: ManagedMenuBarItem, in rows: [ManagedMenuBarItem], offset: Int) -> ManagedMenuBarItem? {
        guard reorderable, let index = rows.firstIndex(where: { $0.id == item.id }), rows.indices.contains(index + offset) else { return nil }
        let other = rows[index + offset]
        return other.isPlaceholder || item.isPlaceholder ? nil : other
    }

    @available(macOS 27, *)
    private func apply(_ difference: ReorderDifference<ManagedMenuBarItem.ID, MenuBarItemGroup>) {
        guard let sourceID = difference.sources.first, let source = items.first(where: { $0.id == sourceID }) else { return }
        let destination = difference.destination.collectionID
        if service.settings.group(of: source.bundleID) != destination {
            guard service.canHide(source.bundleID), service.isAvailable else { return }
            service.setGroup(destination, for: source.bundleID)
            return
        }
        guard reorderable, destination.isOrdered else { return }
        let members = rows(destination).filter { !$0.isPlaceholder && $0.id != source.id }
        switch difference.destination.position {
        case .before(let id):
            if let anchor = members.first(where: { $0.id == id }) { service.move(source, .before, relativeTo: anchor) }
        case .end:
            if let anchor = members.last { service.move(source, .after, relativeTo: anchor) }
        }
    }
}

/// One menu bar item. Clicking the name opens it; the group menu moves its whole app.
struct MenuBarOrganizerRow: View {
    @ObservedObject var service: MenuBarOrganizerService
    let item: ManagedMenuBarItem
    let group: MenuBarItemGroup
    let previous: ManagedMenuBarItem?
    let next: ManagedMenuBarItem?
    let siblings: Int
    let showsHandle: Bool

    private var moving: Bool { service.movingItemID == item.id }
    private var canMove: Bool { service.movingItemID == nil && !service.changingVisibility }
    private var hideable: Bool { service.canHide(item.bundleID) }

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            if showsHandle {
                Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            openButton
            badges
            if moving {
                ProgressView().controlSize(.small)
                Text("Taşınıyor…").font(.callout).foregroundStyle(.secondary)
                Button("Vazgeç") { service.cancelMove() }.keyboardShortcut(.cancelAction).controlSize(.small)
            } else {
                groupPicker
                if group.isOrdered { moveButtons }
            }
        }
        .frame(minHeight: 36)
        .padding(.vertical, PocketSpacing.xxs)
        .contextMenu { contextMenu }
    }

    private var openButton: some View {
        Button { service.open(item) } label: {
            HStack(spacing: PocketSpacing.m) {
                PocketAppIcon(url: item.applicationURL, size: 20)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(verbatim: item.title).lineLimit(1).truncationMode(.middle)
                    if item.title != item.application {
                        Text(verbatim: item.application).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: PocketSpacing.s)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(item.application): \(item.title) simgesini aç"))
        .accessibilityActions { accessibilityActions }
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: .down) { press in
            guard press.modifiers.isSuperset(of: [.option, .command]) else { return .ignored }
            if press.key == .leftArrow { moveEarlier() } else { moveLater() }
            return .handled
        }
    }

    @ViewBuilder private var badges: some View {
        if !hideable {
            PocketStatusBadge(text: "Gizlenemez", systemImage: "lock")
                .help("Apple sistem simgeleri ve MacPocket gizlenemez.")
        }
        if siblings > 1 {
            PocketStatusBadge(text: "\(siblings) simge")
                .help("Bu uygulamanın simgeleri birlikte gizlenir.")
        }
    }

    private var groupBinding: Binding<MenuBarItemGroup> {
        Binding(get: { service.settings.group(of: item.bundleID) }, set: { service.setGroup($0, for: item.bundleID) })
    }

    private var groupPicker: some View {
        Picker(selection: groupBinding) {
            ForEach(MenuBarItemGroup.allCases, id: \.self) { Text($0.title).tag($0) }
        } label: {
            Text("\(item.application) grubu")
        }
        .labelsHidden()
        .pocketMenuPicker()
        .fixedSize()
        .disabled(!hideable || !service.isAvailable || service.changingVisibility)
        .help(hideable ? Text("\(item.application) grubu") : Text("Apple sistem simgeleri ve MacPocket gizlenemez."))
    }

    private var moveButtons: some View {
        HStack(spacing: 0) {
            iconButton("chevron.left", label: "Sola taşı", enabled: previous != nil, action: moveEarlier)
            iconButton("chevron.right", label: "Sağa taşı", enabled: next != nil, action: moveLater)
        }
    }

    private func iconButton(_ symbol: String, label: LocalizedStringKey, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: symbol).labelStyle(.iconOnly).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled || !canMove || !service.permissionGranted)
        .help(label)
        .accessibilityLabel(label)
    }

    private func moveEarlier() {
        guard let previous, canMove else { return }
        service.move(item, .before, relativeTo: previous)
    }

    private func moveLater() {
        guard let next, canMove else { return }
        service.move(item, .after, relativeTo: next)
    }

    @ViewBuilder private var accessibilityActions: some View {
        if group.isOrdered, previous != nil { Button("Sola taşı", action: moveEarlier) }
        if group.isOrdered, next != nil { Button("Sağa taşı", action: moveLater) }
        if hideable && service.isAvailable {
            if group != .visible { Button("Görünür yap") { service.setGroup(.visible, for: item.bundleID) } }
            if group != .hidden { Button("Gizle") { service.setGroup(.hidden, for: item.bundleID) } }
            if group != .alwaysHidden { Button("Hep gizle") { service.setGroup(.alwaysHidden, for: item.bundleID) } }
        }
    }

    @ViewBuilder private var contextMenu: some View {
        Button("Aç") { service.open(item) }
        if group.isOrdered {
            Button("Sola Taşı", action: moveEarlier).disabled(previous == nil || !canMove)
            Button("Sağa Taşı", action: moveLater).disabled(next == nil || !canMove)
        }
        if hideable && service.isAvailable {
            Picker("Grup", selection: groupBinding) {
                ForEach(MenuBarItemGroup.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }
        if let url = item.applicationURL {
            Divider()
            Button("Uygulamayı Finder’da Göster") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }
}
