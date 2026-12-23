import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI
import UniformTypeIdentifiers

struct DockPreviewSettingsView: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [
        enabled, openDelay, closeDelay, currentSpace, previewSize, windowOrder, minimized, thumbnails, live, keyboardHints,
        middleClick, excluded]
    private static let enabled = SettingsSearchItem("dockPreview.enabled", section: "Davranış", title: "Dock pencere önizlemelerini aç",
                                                    keywords: "window previews")
    private static let openDelay = SettingsSearchItem("dockPreview.openDelay", section: "Davranış", title: "Açılma gecikmesi",
                                                      keywords: "hover delay milliseconds")
    private static let closeDelay = SettingsSearchItem("dockPreview.closeDelay", section: "Davranış", title: "Kapanma gecikmesi",
                                                       keywords: "delay milliseconds")
    private static let currentSpace = SettingsSearchItem("dockPreview.currentSpace", section: "Davranış",
                                                         title: "Yalnız geçerli masaüstünün pencereleri", keywords: "space desktop")
    private static let previewSize = SettingsSearchItem("dockPreview.size", section: "Görünüm", title: "Önizleme boyutu", keywords: "size")
    private static let windowOrder = SettingsSearchItem("dockPreview.order", section: "Görünüm", title: "Pencere sırası",
                                                        keywords: "sort sıralama")
    private static let minimized = SettingsSearchItem("dockPreview.minimized", section: "Görünüm", title: "Küçültülmüş pencereleri göster",
                                                      keywords: "minimized")
    private static let thumbnails = SettingsSearchItem("dockPreview.thumbnails", section: "Pencere görselleri",
                                                       title: "Pencere görsellerini göster", keywords: "thumbnails küçük resim")
    private static let live = SettingsSearchItem("dockPreview.live", section: "Pencere görselleri",
                                                 title: "Panel açıkken görselleri yenile", keywords: "live refresh canlı")
    private static let keyboardHints = SettingsSearchItem("dockPreview.hints", section: "Klavye ve fare",
                                                          title: "Kartlarda klavye ipuçlarını göster", keywords: "keyboard hints")
    private static let middleClick = SettingsSearchItem("dockPreview.middleClick", section: "Klavye ve fare",
                                                        title: "Orta tıklama pencereyi kapatır", keywords: "middle click close")
    private static let excluded = SettingsSearchItem("dockPreview.excluded", section: "", title: "Hariç tutulan uygulamalar",
                                                     keywords: "exclude ignore apps yok say")

    @ObservedObject private var service = DockPreviewService.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                PocketPageHeading(title: "Dock Önizlemeleri", subtitle: "Dock simgesinde bekle; uygulamanın pencerelerini gör, seç ve yerleştir.", icon: "dock.rectangle")
                Form {
                    behavior
                    appearance
                    images
                    keyboardAndMouse
                    permissions
                    exclusions
                }
                .pocketFormPage()
                // Sits on the page backdrop like the rest of the window, not on an opaque sheet.
                .scrollContentBackground(.hidden)
            }
            .padding(PocketSpacing.page)
        }
        .onAppear { service.updatePermissions() }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var behavior: some View {
        Section {
            Toggle(Self.enabled.title, isOn: $service.settings.enabled)
                .accessibilityLabel(Self.enabled.title)
                .accessibilityIdentifier("dock-preview.enabled")
                .settingsSearchAnchor(Self.enabled)
            LabeledContent(Self.openDelay.title) {
                Stepper("\(service.settings.hoverDelayMilliseconds) ms", value: $service.settings.hoverDelayMilliseconds,
                        in: DockPreviewSettings.delayRange, step: 50)
                    .accessibilityLabel(Self.openDelay.title)
                    .accessibilityValue("\(service.settings.hoverDelayMilliseconds) ms")
            }
            .settingsSearchAnchor(Self.openDelay)
            LabeledContent(Self.closeDelay.title) {
                Stepper("\(service.settings.hideDelayMilliseconds) ms", value: $service.settings.hideDelayMilliseconds,
                        in: DockPreviewSettings.delayRange, step: 50)
                    .accessibilityLabel(Self.closeDelay.title)
                    .accessibilityValue("\(service.settings.hideDelayMilliseconds) ms")
            }
            .settingsSearchAnchor(Self.closeDelay)
            Toggle(Self.currentSpace.title, isOn: $service.settings.currentSpaceOnly)
            .settingsSearchAnchor(Self.currentSpace)
        } header: {
            Text("Davranış")
        } footer: {
            Text("Dock’un alt, sol ve sağ konumu izlenir. Panele geçerken Dock gizlense de önizleme açık kalır.")
        }
    }

    private var appearance: some View {
        Section {
            LabeledContent(Self.previewSize.title) {
                Picker(Self.previewSize.title, selection: $service.settings.previewSize) {
                    ForEach(DockPreviewSize.allCases, id: \.self) { size in Text(size.title).tag(size) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }
            .settingsSearchAnchor(Self.previewSize)
            Picker(Self.windowOrder.title, selection: $service.settings.windowOrder) {
                ForEach(DockPreviewWindowOrder.allCases, id: \.self) { order in Text(order.title).tag(order) }
            }
            .pocketMenuPicker()
            .settingsSearchAnchor(Self.windowOrder)
            Toggle(Self.minimized.title, isOn: $service.settings.showMinimized)
            .settingsSearchAnchor(Self.minimized)
        } header: {
            Text("Görünüm")
        } footer: {
            if !service.settings.showMinimized {
                Text("Küçültülmüş pencereler listede yer almaz; Dock’taki küçük resimlerinden açılabilir.")
            } else if service.settings.windowOrder == .creation {
                Text("Gözlem açıkken oluşturulan pencereler eskiden yeniye sıralanır. Önceden açık olanlar ve tarihi alınamayanlar sonda son kullanım sırasıyla gösterilir.")
            }
        }
    }

    private var images: some View {
        Section {
            Toggle(Self.thumbnails.title, isOn: $service.settings.thumbnails)
                .settingsSearchAnchor(Self.thumbnails)
            Toggle(Self.live.title, isOn: $service.settings.live)
                .disabled(!service.settings.thumbnails)
                .settingsSearchAnchor(Self.live)
        } header: {
            Text("Pencere görselleri")
        } footer: {
            Text("Yalnız görünür kartlar yakalanır. Görseller bellekte tutulur ve panel kapanınca bırakılır. Küçültülmüş veya yakalanamayan pencerelerde uygulama simgesi gösterilir.")
        }
    }

    private var keyboardAndMouse: some View {
        Section {
            Toggle(Self.keyboardHints.title, isOn: $service.settings.keyboardHints)
                .settingsSearchAnchor(Self.keyboardHints)
            Toggle(Self.middleClick.title, isOn: $service.settings.middleClickCloses)
            .settingsSearchAnchor(Self.middleClick)
        } header: {
            Text("Klavye ve fare")
        } footer: {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text("Panel klavye odağındayken (panele tıkladıktan sonra): 1–9 pencereye geçer, oklar seçer, ⌘W kapatır, M küçültür, Esc paneli kapatır.")
                Text("Trackpad’de üç parmakla dokunma Orta tıklama olarak ayarlıysa o da pencereyi kapatır.")
            }
        }
    }

    private var permissions: some View {
        Section("İzinler") {
            DockPermissionRow(title: "Erişilebilirlik", granted: service.trusted,
                              detail: "Dock simgelerini okumak ve pencere işlemleri için gerekli.",
                              request: { service.requestAccessibility() },
                              settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
            if service.settings.thumbnails {
                DockPermissionRow(title: "Ekran Kaydı", granted: service.captureAllowed,
                                  detail: "Pencere görselleri için. İzin yokken başlık ve uygulama simgesi gösterilir.",
                                  request: { WindowPreviewProvider.requestPermission(); service.updatePermissions() },
                                  settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
            }
            if service.monitorFailed {
                PocketMessage("Fare izleyicisi başlatılamadı. Önizlemeyi kapatıp yeniden açmayı dene.", tone: .warning)
            }
            Button("İzin Durumunu Yenile") { service.updatePermissions() }
        }
    }

    private var exclusions: some View {
        Section {
            if service.settings.excludedPaths.isEmpty { Text("Tüm uygulamalar dahil.").foregroundStyle(.secondary) }
            ForEach(service.settings.excludedPaths, id: \.self) { path in
                let url = URL(fileURLWithPath: path)
                let name = url.deletingPathExtension().lastPathComponent
                HStack(spacing: PocketSpacing.s) {
                    PocketAppIcon(url: url, size: 18)
                    Text(name).lineLimit(1).truncationMode(.middle).help(path)
                    Spacer()
                    Button { service.settings.excludedPaths.removeAll { $0 == path } } label: {
                        Image(systemName: "minus.circle").frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help("Hariç tutmayı kaldır: \(name)")
                    .accessibilityLabel("Hariç tutmayı kaldır: \(name)")
                }
            }
            Button("Uygulama Ekle…") { chooseApplication() }
        } header: {
            Text(Self.excluded.title).settingsSearchAnchor(Self.excluded)
        }
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.begin { response in
            guard response == .OK else { return }
            MainActor.assumeIsolated {
                service.settings = panel.urls.reduce(service.settings) { $0.excluding($1) }
            }
        }
    }
}

/// A permission row in the Form, following the Window Switcher permission card: state icon, badge, purpose and an
/// "İzin Ver" menu while the permission is missing.
private struct DockPermissionRow: View {
    let title: LocalizedStringKey
    let granted: Bool
    let detail: LocalizedStringKey
    let request: () -> Void
    let settingsURL: String

    var body: some View {
        HStack(alignment: .top, spacing: PocketSpacing.m) {
            Image(systemName: granted ? "checkmark.seal.fill" : "lock.fill")
                .font(.title3).foregroundStyle(granted ? PocketTheme.disk : .orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                HStack {
                    Text(title).font(.headline)
                    PocketStatusBadge(text: granted ? "Verildi" : "Gerekli", tone: granted ? .success : .warning)
                }
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: PocketSpacing.s)
            if !granted {
                Menu("İzin Ver") {
                    Button("İzin İste", action: request)
                    Button("Sistem Ayarlarını Aç") { if let url = URL(string: settingsURL) { NSWorkspace.shared.open(url) } }
                }
                .fixedSize()
            }
        }
        .accessibilityElement(children: .contain)
    }
}

extension DockPreviewSize {
    var title: String {
        switch self {
        // Structured keys: "Orta" alone is already the Wi-Fi and battery quality word ("Fair").
        case .small: String(localized: "dockPreview.size.small", defaultValue: "Küçük")
        case .medium: String(localized: "dockPreview.size.medium", defaultValue: "Orta")
        case .large: String(localized: "dockPreview.size.large", defaultValue: "Büyük")
        }
    }
}

extension DockPreviewWindowOrder {
    var title: String {
        switch self {
        case .recent: String(localized: "Son kullanılan önce")
        case .title: String(localized: "Ada göre (A–Z)")
        case .creation: String(localized: "Açılış sırasına göre")
        }
    }
}
