import AppKit
import MacPocketCore
import SwiftUI

/// Where a release note's "Aç" button goes, keyed by the note's English area (`areaKey`, the same in every
/// language). An explicit list: an area that was renamed or removed simply gets no button.
enum WhatsNewLink: Equatable {
    case page(PocketPage)
    /// A Tools catalog id, a Network tab or a Disk Manager tab, routed by `PocketModel.openCatalogTool`.
    case catalog(String)
    case taskManager

    static func destination(forArea areaKey: String) -> WhatsNewLink? {
        areas[areaKey.lowercased()]
    }

    /// Lower-cased English area labels as the changelog writes them, with the variants older entries used.
    private static let areas: [String: WhatsNewLink] = [
        "overview": .page(.overview),
        "system monitor": .page(.performance), "system monitoring": .page(.performance),
        "task manager": .taskManager, "forgotten processes": .taskManager,
        "power center": .page(.power), "keep awake": .catalog("keep-awake"),
        "stats bar": .page(.menuBar),
        "disk manager": .page(.diskManager), "disk cleaner": .catalog("system-data"), "space map": .catalog("space-lens"),
        "applications": .page(.applications), "apps": .page(.applications),
        "tools": .page(.tools),
        "network": .page(.network), "local network": .catalog("local-network"), "wi-fi": .catalog("wifi"),
        "connection diagnostics": .catalog("connection-diagnosis"),
        "ssh manager": .page(.ssh),
        "benchmark": .page(.benchmark),
        "everyday tools": .catalog("practical-tools"), "practical tools": .catalog("practical-tools"),
        "menu bar organizer": .catalog("menu-bar-organizer"),
        "dock previews": .catalog("dock-preview"),
        "file shelf": .catalog("shelf"), "shelf": .catalog("shelf"),
        "command bar": .catalog("command-bar"),
        "quick actions": .catalog("quick-actions"),
        "maintenance": .catalog("maintenance"),
        "startup items": .catalog("startup-items"),
        "power schedule": .catalog("power-schedule"),
        "usb & thunderbolt": .catalog("peripherals"), "usb and thunderbolt": .catalog("peripherals"),
        "hidden settings": .catalog("hidden-settings"),
        "app freezer": .catalog("freezer"),
        "display settings": .catalog("displays"), "displays": .catalog("displays"),
        "screenshot": .catalog("screenshot"),
        "screen recording": .catalog("recorder"),
        "grab from screen": .catalog("screen-grab"),
        "volume mixer": .catalog("mixer"),
        "sound output": .catalog("audio"), "audio output": .catalog("audio"),
        "mouse": .catalog("mouse"),
        "trackpad": .catalog("trackpad"),
        "display brightness": .catalog("brightness"), "brightness": .catalog("brightness"),
        "close protection": .catalog("quit-guard"),
        "clipboard history": .catalog("clipboard"), "clipboard": .catalog("clipboard"),
        "window layout": .catalog("window-layout"),
        "window switcher": .catalog("window-switcher"),
        "screen cleaning": .catalog("screen-cleaning"),
    ]

    @MainActor
    func open(in model: PocketModel) {
        switch self {
        case .page(let page): model.navigation.select(page)
        case .catalog(let id): model.openCatalogTool(id)
        case .taskManager: model.navigation.open(PerformanceTab.processes)
        }
        model.openMainWindow?()
    }
}

/// The Yenilikler window's root; reads the model in a view body so the list follows `prepareWindow(since:)`.
struct WhatsNewWindow: View {
    let model: PocketModel
    var whatsNew = WhatsNewModel.shared

    var body: some View {
        WhatsNewView(releases: whatsNew.releases) { link in link.open(in: model) }
    }
}

/// The Yenilikler window: the running release in full, earlier ones (since the version the person had)
/// collapsed below. Built from the bundled notes, so it works offline and in both languages.
struct WhatsNewView: View {
    let releases: [ReleaseNotes.Release]
    /// Opens a note's destination in the main window; nil hides the "Aç" buttons (images for review).
    var open: ((WhatsNewLink) -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            if let latest = releases.first {
                ScrollView {
                    VStack(alignment: .leading, spacing: PocketSpacing.xl) {
                        header(latest)
                        WhatsNewReleaseBody(release: latest, open: open)
                        if releases.count > 1 { earlier(Array(releases.dropFirst())) }
                    }
                    .padding(PocketSpacing.xl)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                PocketEmptyState(title: "Sürüm notları bu kopyada yok", systemImage: "doc.text.magnifyingglass",
                                 detail: "Tüm değişiklik geçmişini web’de okuyabilirsin.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footer
        }
        .frame(minWidth: 480, idealWidth: 560, minHeight: 420, idealHeight: 640)
        .onExitCommand { dismiss() }
    }

    private func header(_ release: ReleaseNotes.Release) -> some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().interpolation(.high)
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(String(localized: "MacPocket \(release.version) yenilikleri"))
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                if let day = release.day() {
                    Text(day.formatted(date: .long, time: .omitted)).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func earlier(_ releases: [ReleaseNotes.Release]) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: PocketSpacing.xl) {
                ForEach(releases) { release in
                    VStack(alignment: .leading, spacing: PocketSpacing.m) {
                        Text(verbatim: release.day().map { "\(release.version) · \($0.formatted(date: .long, time: .omitted))" } ?? release.version)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        WhatsNewReleaseBody(release: release, open: open)
                    }
                }
            }
            .padding(.top, PocketSpacing.m)
        } label: {
            Label("Önceki sürümler", systemImage: "clock.arrow.circlepath").font(.headline)
        }
    }

    private var footer: some View {
        HStack(spacing: PocketSpacing.m) {
            Link(destination: PocketLinks.changelog) {
                Label("Tüm değişiklik geçmişi", systemImage: "arrow.up.right.square")
            }
            Spacer(minLength: PocketSpacing.m)
            Button("Tamam") { dismiss() }
                .buttonStyle(.pocketPrimary)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, PocketSpacing.xl)
        .padding(.vertical, PocketSpacing.m)
    }
}

/// Each changelog section has its own heading in the Yenilikler window: new, improved, changed and removed are
/// different things and are never merged. The switches are exhaustive, so a new section needs a heading to build.
extension ReleaseNotes.SectionKind {
    /// The headed sections in display order; `.fixed` is the only one left out, folded at the end instead.
    static let whatsNewHeadings: [Self] = [.security, .features, .improved, .changed, .removed]

    var whatsNewTitle: LocalizedStringKey {
        switch self {
        case .security: "Güvenlik"
        case .features: "Yeni"
        case .improved: "İyileştirilen"
        case .changed: "Değişen"
        case .removed: "Kaldırılan"
        case .fixed: "Düzeltilen"
        }
    }

    var whatsNewIcon: String {
        switch self {
        case .security: "lock.shield"
        case .features: "sparkles"
        case .improved: "arrow.up.circle"
        case .changed: "arrow.triangle.2.circlepath"
        case .removed: "minus.circle"
        case .fixed: "wrench.adjustable"
        }
    }
}

/// One release's notes in the changelog's sections: security first, then new, improved, changed and removed,
/// and the fixes folded away.
private struct WhatsNewReleaseBody: View {
    let release: ReleaseNotes.Release
    let open: ((WhatsNewLink) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            ForEach(ReleaseNotes.SectionKind.whatsNewHeadings, id: \.self) { kind in
                group(kind.whatsNewTitle, icon: kind.whatsNewIcon, items: release.items([kind]))
            }
            let fixes = release.items([.fixed])
            if !fixes.isEmpty {
                DisclosureGroup {
                    rows(fixes).padding(.top, PocketSpacing.s)
                } label: {
                    Label(String(localized: "\(fixes.count) düzeltme"), systemImage: ReleaseNotes.SectionKind.fixed.whatsNewIcon)
                        .font(.headline)
                }
            }
        }
    }

    @ViewBuilder
    private func group(_ title: LocalizedStringKey, icon: String, items: [ReleaseNotes.Item]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                PocketSectionHeader(title, icon: icon)
                rows(items)
            }
        }
    }

    private func rows(_ items: [ReleaseNotes.Item]) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                // One change can take several lines with the same area; the link goes on the first only.
                let startsArea = index == 0 || items[index - 1].areaKey != item.areaKey
                WhatsNewItemRow(item: item, open: startsArea ? open : nil)
            }
        }
    }
}

/// One change as a dashed list line: "– Area: what changed", with a quiet "Aç" link when the area has a page
/// and `open` is given.
private struct WhatsNewItemRow: View {
    let item: ReleaseNotes.Item
    let open: ((WhatsNewLink) -> Void)?

    private var link: WhatsNewLink? { WhatsNewLink.destination(forArea: item.areaKey) }

    /// The area in semibold, then the note; one text so it wraps and selects as a sentence.
    private var line: AttributedString {
        var area = AttributedString(item.area)
        area.inlinePresentationIntent = .stronglyEmphasized
        return area + AttributedString(": " + item.text)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
            Text(verbatim: "–").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(line)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            if let link, let open {
                Button("Aç") { open(link) }
                    .buttonStyle(.link)
                    .accessibilityLabel(String(localized: "\(item.area) aç"))
            }
        }
        .font(.callout)
    }
}

/// The Overview card after an update that did not open the window (installed on quit, started at login).
struct WhatsNewOverviewCard: View {
    let card: WhatsNewCard
    let show: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            PocketIconTile(symbol: "sparkles", tint: PocketTheme.accent, size: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(String(localized: "MacPocket \(card.version) yenilikleri")).font(.headline)
                Text("Bu sürümde neler değiştiğine ve nerede olduğuna göz at.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: PocketSpacing.m)
            Button("Göster", action: show).buttonStyle(.pocketPrimary)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.callout.weight(.semibold)).frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Kapat")
            .accessibilityLabel("Kapat")
        }
        .pocketCard(padding: PocketSpacing.m)
    }
}

/// Opens the Yenilikler window; one place for the menu, Settings and the Overview card.
@MainActor
func showWhatsNew(since: String?, openWindow: OpenWindowAction) {
    WhatsNewModel.shared.prepareWindow(since: since)
    openWindow(id: "whats-new")
    NSApp.activate(ignoringOtherApps: true)
}
