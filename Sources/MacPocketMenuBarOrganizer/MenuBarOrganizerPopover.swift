import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// The compact list behind the control's right click and the menu bar panel's footer: its job is reaching hidden
/// items, so the hidden groups come first and the visible ones fold away.
package struct MenuBarOrganizerPopover: View {
    @ObservedObject var service: MenuBarOrganizerService
    let openOrganizer: () -> Void
    @State private var search = ""
    @State private var showsVisible = false
    @FocusState private var searchFocused: Bool

    package init(service: MenuBarOrganizerService, openOrganizer: @escaping () -> Void) {
        self.service = service
        self.openOrganizer = openOrganizer
    }

    static let width: CGFloat = 320
    static let maximumHeight: CGFloat = 440
    private static let searchThreshold = 8

    private func rows(_ group: MenuBarItemGroup) -> [ManagedMenuBarItem] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return service.items.filter {
            service.settings.group(of: $0.bundleID) == group && (query.isEmpty || "\($0.title) \($0.application)".localizedCaseInsensitiveContains(query))
        }
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            header
            if !service.permissionGranted {
                Text("Simgeleri listelemek ve açmak için Erişilebilirlik izni ver.").font(.callout).fixedSize(horizontal: false, vertical: true)
                Button("İzin Ver…") { WindowCatalog.requestAccessibilityPermission() }.buttonStyle(.pocketPrimary)
            } else {
                if service.items.count > Self.searchThreshold {
                    PocketSearchField("Simge ara…", text: $search, focus: $searchFocused)
                }
                if let error = service.error { PocketMessage(error, tone: .warning) }
                if let itemError = service.itemError { PocketMessage(itemError, tone: .warning) }
                list
            }
            Divider()
            HStack {
                MenuBarOrganizerRevealButton(service: service)
                Spacer()
                Button("Düzenleyiciyi Aç…", action: openOrganizer).buttonStyle(.borderless).fixedSize()
            }
        }
        .padding(PocketSpacing.m)
        .frame(width: Self.width)
        .frame(maxHeight: Self.maximumHeight)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Menü çubuğu simgeleri")
        // Shown in a popover (system glass): its search field and buttons use fills, not a second glass layer.
        .onGlassSurface()
        .onAppear { searchFocused = service.items.count > Self.searchThreshold }
    }

    private var header: some View {
        HStack(spacing: PocketSpacing.s) {
            Text("Menü Çubuğu").font(.headline).accessibilityAddTraits(.isHeader)
            let count = service.hiddenIconCount
            if service.enabled, count > 0 { PocketStatusBadge(text: "\(count) gizli") }
            if service.scanning { ProgressView().controlSize(.small).accessibilityLabel("Simgeler okunuyor…") }
            Spacer()
            Button(action: openOrganizer) {
                Label("Düzenleyiciyi Aç…", systemImage: "gearshape").labelStyle(.iconOnly)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Düzenleyiciyi Aç…")
            .accessibilityLabel("Düzenleyiciyi Aç…")
        }
    }

    @ViewBuilder private var list: some View {
        let hidden = rows(.hidden), always = rows(.alwaysHidden), visible = rows(.visible)
        if hidden.isEmpty && always.isEmpty && search.isEmpty && service.scanned {
            Text("Gizli simge yok. Simgeleri düzenleyicide gruplara ayır.").font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                section(.hidden, rows: hidden)
                section(.alwaysHidden, rows: always)
                if !visible.isEmpty {
                    DisclosureGroup(isExpanded: $showsVisible) {
                        rowsView(visible)
                    } label: {
                        Text(MenuBarItemGroup.visible.title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    }
                }
            }
        }
        .frame(maxHeight: 300)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func section(_ group: MenuBarItemGroup, rows: [ManagedMenuBarItem]) -> some View {
        if !rows.isEmpty {
            Text(group.title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            rowsView(rows)
        }
    }

    private func rowsView(_ rows: [ManagedMenuBarItem]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { item in
                MenuBarOrganizerCompactRow(service: service, item: item)
            }
        }
    }
}

private struct MenuBarOrganizerCompactRow: View {
    @ObservedObject var service: MenuBarOrganizerService
    let item: ManagedMenuBarItem
    /// Closes the footer's SwiftUI popover; the control's NSPopover is closed by the service.
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            Button { service.open(item); dismiss() } label: {
                HStack(spacing: PocketSpacing.s) {
                    PocketAppIcon(url: item.applicationURL, size: 18)
                    Text(verbatim: item.title).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(item.application): \(item.title) simgesini aç"))
            if service.canHide(item.bundleID), service.isAvailable {
                Menu {
                    Picker("Grup", selection: Binding(get: { service.settings.group(of: item.bundleID) },
                                                      set: { service.setGroup($0, for: item.bundleID) })) {
                        ForEach(MenuBarItemGroup.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: {
                    Label { Text("\(item.application) grubu") } icon: { Image(systemName: "ellipsis") }
                        .labelStyle(.iconOnly).frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(Text("\(item.application) grubu"))
                .accessibilityLabel(Text("\(item.application) grubu"))
            }
        }
    }
}

/// Shown once, next to the control, the first time it appears.
package struct MenuBarOrganizerControlTip: View {
    let dismiss: () -> Void
    let openSettings: () -> Void

    package init(dismiss: @escaping () -> Void, openSettings: @escaping () -> Void) {
        self.dismiss = dismiss
        self.openSettings = openSettings
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            Text("Gizli simgeler burada").font(.headline)
            Text("Gizlediğin simgeleri göstermek ya da yeniden gizlemek için bu düğmeye tıkla. Sağ tıkla tüm simgeleri listele.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Ayarlar…", action: openSettings).buttonStyle(.borderless)
                Spacer()
                Button("Anladım", action: dismiss).buttonStyle(.pocketPrimary).keyboardShortcut(.defaultAction)
            }
        }
        .padding(PocketSpacing.m)
        .frame(width: 280)
    }
}
