import AppKit
import MacPocketCore
import SwiftUI

/// Tools → Menü Çubuğu Düzenleyici: sort other apps' menu bar items and split them into three groups.
struct MenuBarOrganizerView: View {
    @ObservedObject var service: MenuBarOrganizerService
    @State private var section: Section

    init(service: MenuBarOrganizerService = .shared, section: Section = .items) {
        self.service = service
        _section = State(initialValue: section)
    }

    enum Section: String, CaseIterable, Sendable {
        case items, settings
        var title: LocalizedStringKey { self == .items ? "Simgeler" : "Ayarlar" }
        var symbol: String { self == .items ? "menubar.rectangle" : "slider.horizontal.3" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Menü Çubuğu Düzenleyici",
                              subtitle: "Menü çubuğu simgelerini sırala; uygulamaları görünür, gizli ve hep gizli gruplara ayır.",
                              icon: "menubar.rectangle") {
                Toggle("Menü çubuğu düzenleyiciyi etkinleştir", isOn: Binding(get: { service.enabled }, set: service.setEnabled))
                    .pocketSwitch().labelsHidden()
                    .disabled(!service.isAvailable && !service.enabled)
                    .help("Menü çubuğu düzenleyiciyi etkinleştir")
            } summary: {
                summary
            }
            .pocketPageSections(Section.allCases.map { GlassTab(id: $0, title: $0.title, symbol: $0.symbol) }, selection: $section, label: "Bölüm")
            switch section {
            case .items: MenuBarOrganizerItemsTab(service: service)
            case .settings: MenuBarOrganizerSettingsForm(service: service)
            }
        }
        .pocketPage()
        .task { await service.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in service.refreshPermission() }
    }

    @ViewBuilder private var summary: some View {
        if !service.permissionGranted {
            PocketPermissionCard(title: "Erişilebilirlik", granted: false, detail: "Simgeleri listelemek, açmak ve sıralamak için.",
                                 request: { WindowCatalog.requestAccessibilityPermission() },
                                 settingsURL: PocketPermissionCard.accessibilitySettingsURL)
        }
        if !service.isAvailable {
            PocketMessage("Bu macOS sürümünde menü çubuğu görünürlüğü yönetilemiyor. Simgeleri yine de sıralayabilirsin.", tone: .warning)
        }
        if service.enabled, !service.settings.hidden.isEmpty || !service.settings.alwaysHidden.isEmpty {
            HStack(alignment: .center, spacing: PocketSpacing.m) {
                PocketMessage("Bir simge gizliyken macOS, Odak ve Canlı Etkinlik göstergeleri gibi bazı sistem göstergelerini de gizler; Bildirim Merkezi gibi paneller düzgün açılmayabilir. Gerektiğinde Tümünü Geçici Göster’i kullan.",
                              tone: .neutral)
                // The Simgeler tab's toolbar carries the same button right below.
                if section != .items { MenuBarOrganizerRevealButton(service: service) }
            }
        }
    }
}

/// "Tümünü Geçici Göster" while icons are hidden, "Yeniden Gizle" while a timed reveal runs.
struct MenuBarOrganizerRevealButton: View {
    @ObservedObject var service: MenuBarOrganizerService

    var body: some View {
        Group {
            if service.isTemporarilyRevealed {
                Button { service.endTemporaryReveal() } label: { Label("Yeniden Gizle", systemImage: "eye.slash") }
                    .help("Gizli simgeleri şimdi yeniden gizle")
            } else {
                Button { service.revealAllTemporarily() } label: { Label("Tümünü Geçici Göster", systemImage: "eye") }
                    .help("Bütün simgeleri yeniden gizleme süresi boyunca göster")
            }
        }
        .disabled(!service.enabled || !service.isAvailable || service.changingVisibility)
        .fixedSize()
    }
}
