import AppKit
import ImageIO
import MacPocketCore
import MacPocketScreenshot
import MacPocketUI
import SwiftUI

extension ScreenshotMode {
    var localizedTitle: String { String(localized: titleResource) }

    /// The title before it is resolved, so a search can also find it in the other language.
    var titleResource: LocalizedStringResource {
        switch self {
        case .allInOne: "Hepsi bir arada"
        case .area: "Alan"
        case .window: "Pencere"
        case .fullscreen: "Tam ekran"
        case .previousArea: "Önceki alan"
        case .scrolling: "Kaydırmalı"
        }
    }

    var symbol: String {
        switch self {
        case .allInOne: "camera.viewfinder"
        case .area: "rectangle.dashed"
        case .window: "macwindow"
        case .fullscreen: "display"
        case .previousArea: "arrow.uturn.backward.square"
        case .scrolling: "rectangle.expand.vertical"
        }
    }
}

/// Tools → Ekran Görüntüsü: capture buttons with their shortcuts, after-capture and saving options, and the
/// history.
struct ScreenshotView: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [
        captureDelay, quickCopy, copyToClipboard, overlay, closeAfterDrag, autoClose, shutterSound, format, quality, destination,
        folder
    ]
        + ScreenshotMode.allCases.map(shortcut) + DesktopTidyGroup.searchItems
    private static let captureDelay = SettingsSearchItem("screenshot.delay", section: "", title: "Çekim gecikmesi",
                                                         keywords: "timer countdown zamanlayıcı geri sayım")
    private static let quickCopy = SettingsSearchItem("screenshot.quickCopy", section: "Çekimden sonra", title: "Hızlı kopyala",
                                                      keywords: "clipboard pano")
    private static let copyToClipboard = SettingsSearchItem("screenshot.copy", section: "Çekimden sonra", title: "Panoya kopyala",
                                                            keywords: "clipboard")
    private static let overlay = SettingsSearchItem("screenshot.overlay", section: "Çekimden sonra", title: "Köşede önizleme göster",
                                                    keywords: "thumbnail küçük resim")
    private static let closeAfterDrag = SettingsSearchItem("screenshot.closeAfterDrag", section: "Çekimden sonra",
                                                           title: "Sürükleyince önizlemeyi kapat", keywords: "drag")
    private static let autoClose = SettingsSearchItem("screenshot.autoClose", section: "Çekimden sonra",
                                                      title: "Önizleme kendiliğinden kapansın", keywords: "timeout süre")
    private static let shutterSound = SettingsSearchItem("screenshot.sound", section: "Çekimden sonra", title: "Deklanşör sesi",
                                                         keywords: "shutter sound ses")
    private static let format = SettingsSearchItem("screenshot.format", section: "Kaydetme", title: "Biçim",
                                                   keywords: "png jpg heic dosya türü file format")
    private static let quality = SettingsSearchItem("screenshot.quality", section: "Kaydetme", title: "Kalite",
                                                    keywords: "sıkıştırma compression jpg heic")
    private static let destination = SettingsSearchItem("screenshot.destination", section: "Kaydetme", title: "Kaydetme yeri",
                                                        keywords: "save location nereye")
    private static let folder = SettingsSearchItem("screenshot.folder", section: "Kaydetme", title: "Klasör", keywords: "save folder konum")

    /// The shortcut of a capture button, changed on the button itself.
    private nonisolated static func shortcut(_ mode: ScreenshotMode) -> SettingsSearchItem {
        SettingsSearchItem("screenshot.shortcut." + mode.rawValue, section: "Kısayollar", title: mode.titleResource, keywords: "shortcut hotkey tuş")
    }

    @ObservedObject private var service = ScreenshotService.shared
    @ObservedObject private var pins = ScreenshotService.shared.pins
    // The preflight is a cheap in-process check; starting from it avoids flashing the permission banner.
    @State private var permission = CGPreflightScreenCaptureAccess()

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Ekran Görüntüsü",
                              subtitle: "Alan, pencere ya da tam ekran çek; köşedeki önizlemeden kopyala, kaydet, sürükle ya da işaretle.",
                              icon: "camera.viewfinder")
            if !permission {
                HStack(spacing: PocketSpacing.m) {
                    PocketMessage("Ekran görüntüsü için MacPocket’e Ekran Kaydı izni gerekir.", tone: .warning)
                    Button("İzin ver…") {
                        // Asking also lists MacPocket in System Settings; macOS shows its own prompt only once.
                        guard !CGRequestScreenCaptureAccess() else { return permission = true }
                        NSWorkspace.shared.open(OnboardingPermission.screenRecording.settingsURL())
                    }
                }
            }
            if let message = service.message {
                HStack(alignment: .top) {
                    PocketMessage(message, tone: .warning)
                    Button { service.dismissMessage() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                        .accessibilityLabel("Mesajı kapat")
                }
            }
            if service.busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Ekran görüntüsü işlemi sürüyor…").font(.callout)
                    Spacer()
                    Button("Çekimi İptal Et") { service.cancelCapture() }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.l) {
                    captureHero
                    HStack(alignment: .top, spacing: PocketSpacing.l) {
                        afterCaptureGroup
                        savingGroup
                    }
                    DesktopTidyGroup(service: service)
                    pinnedCaptures
                    historyCard
                }
                .padding(.bottom, PocketSpacing.l)
            }
        }
        .pocketPage()
        .onAppear { permission = CGPreflightScreenCaptureAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permission = CGPreflightScreenCaptureAccess()
        }
    }

    // MARK: Capture

    private var captureHero: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: PocketSpacing.m)], spacing: PocketSpacing.m) {
                ForEach(ScreenshotMode.allCases, id: \.self) { mode in
                    CaptureModeTile(mode: mode, service: service).settingsSearchAnchor(Self.shortcut(mode))
                }
            }
            captureDelayRow
            if let app = service.conflictingApp {
                ScreenshotNotice(symbol: PocketTone.warning.symbol,
                                 text: Text("\(app) açık: ⇧⌘3/4/5 gibi kısayollara o da yanıt verir. MacPocket’i kullanacaksan \(app)’in kısayollarını kapat ya da uygulamadan çık."))
            }
            if !service.failedShortcuts.isEmpty {
                ScreenshotNotice(symbol: PocketTone.warning.symbol,
                                 text: Text("Bazı kısayolları macOS’un kendi ekran görüntüsü kısayolları da kullanıyor. Sistem Ayarları → Klavye → Klavye Kısayolları → Ekran Resimleri’nden kapat ya da başka bir kısayol seç.")) {
                    Button("Klavye Kısayolları…") { NSWorkspace.shared.open(SystemShortcuts.settingsURL) }
                    .controlSize(.small)
                }
            }
        }
        .padding(PocketSpacing.l)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous).fill(PocketTheme.panel)
                RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)
                    .fill(RadialGradient(colors: [Color.blue.opacity(0.13), .clear], center: .topLeading, startRadius: 0, endRadius: 420))
                RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)
                    .fill(RadialGradient(colors: [Color.purple.opacity(0.10), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 380))
            }
        }
        .overlay { RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous).strokeBorder(PocketTheme.line) }
    }

    /// Also reachable per capture: a tile's context menu starts one delayed capture.
    private var captureDelayRow: some View {
        HStack(spacing: PocketSpacing.s) {
            Image(systemName: "timer").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(Self.captureDelay.title)
            Spacer()
            Picker(Self.captureDelay.title, selection: $service.settings.captureDelay) {
                ForEach(ScreenshotDelay.allCases, id: \.self) { delay in
                    if let seconds = delay.seconds { Text("\(seconds) sn").tag(delay) } else { Text("Kapalı").tag(delay) }
                }
            }
            .labelsHidden().fixedSize()
            .pocketMenuPicker()
        }
        .settingsSearchAnchor(Self.captureDelay)
        .help("Menü ya da üzerine gelinen öğe gibi bir durumu çekmek için çekimden önce bekler.")
    }

    // MARK: Settings

    private var afterCaptureGroup: some View {
        SettingsGroup(title: "Çekimden sonra") {
            SettingsRow(symbol: "bolt.fill", color: .pink, title: Self.quickCopy.titleKey) {
                Toggle(Self.quickCopy.title, isOn: $service.settings.quickCopy).labelsHidden()
            }
            .settingsSearchAnchor(Self.quickCopy)
            SettingsRow(symbol: "doc.on.doc.fill", color: .blue, title: Self.copyToClipboard.titleKey,
                        detail: service.settings.quickCopy ? String(localized: "Hızlı kopyalamada hep açık") : nil) {
                Toggle(Self.copyToClipboard.title, isOn: copyBinding).labelsHidden()
            }
            .disabled(service.settings.quickCopy)
            .settingsSearchAnchor(Self.copyToClipboard)
            // Quick copy shows its own brief picture instead of the card, so the card's options go away.
            if !service.settings.quickCopy {
                SettingsRow(symbol: "rectangle.inset.bottomleft.filled", color: .purple, title: Self.overlay.titleKey) {
                    Toggle(Self.overlay.title, isOn: $service.settings.showOverlay).labelsHidden()
                }
                .settingsSearchAnchor(Self.overlay)
                Group {
                    SettingsRow(symbol: "hand.draw.fill", color: .orange, title: Self.closeAfterDrag.titleKey) {
                        Toggle(Self.closeAfterDrag.title, isOn: $service.settings.closeOverlayAfterDrag).labelsHidden()
                    }
                    .settingsSearchAnchor(Self.closeAfterDrag)
                    SettingsRow(symbol: "timer", color: .gray, title: Self.autoClose.titleKey) {
                        Picker(Self.autoClose.title, selection: $service.settings.overlayAutoClose) {
                            Text("Hayır").tag(Int?.none)
                            ForEach([5, 10, 30], id: \.self) { seconds in Text("\(seconds) sn sonra").tag(Int?.some(seconds)) }
                        }
                        .labelsHidden().fixedSize()
                            .pocketMenuPicker()
                    }
                    .settingsSearchAnchor(Self.autoClose)
                }
                .disabled(!service.settings.showOverlay)
            }
            SettingsRow(symbol: "speaker.wave.2.fill", color: .red, title: Self.shutterSound.titleKey) {
                Toggle(Self.shutterSound.title, isOn: $service.settings.playSound).labelsHidden()
            }
            .settingsSearchAnchor(Self.shutterSound)
            Text("Hızlı kopyalamada her çekim panoya kopyalanır, köşede kısa bir süre görünür ve kendiliğinden kapanır; önizleme kartı açılmaz.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, PocketSpacing.m).padding(.vertical, PocketSpacing.s)
        }
    }

    /// Quick copy always copies: the switch shows on while it is, without changing the stored choice.
    private var copyBinding: Binding<Bool> {
        Binding(get: { ScreenshotAfterCapture(service.settings).copiesToClipboard },
                set: { service.settings.copyToClipboard = $0 })
    }

    private var savingGroup: some View {
        SettingsGroup(title: "Kaydetme") {
            SettingsRow(symbol: "photo.fill", color: .indigo, title: Self.format.titleKey) {
                Picker(Self.format.title, selection: $service.settings.format) {
                    Text(verbatim: "PNG").tag(ScreenshotFormat.png)
                    Text(verbatim: "JPG").tag(ScreenshotFormat.jpg)
                    Text(verbatim: "HEIC").tag(ScreenshotFormat.heic)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .settingsSearchAnchor(Self.format)
            if service.settings.format != .png {
                SettingsRow(symbol: "dial.medium.fill", color: .teal, title: Self.quality.titleKey) {
                    HStack {
                        Slider(value: $service.settings.quality, in: 0.5...1).frame(width: 120)
                        Text(service.settings.quality, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                    }
                }
                .settingsSearchAnchor(Self.quality)
            }
            SettingsRow(symbol: "square.and.arrow.down.fill", color: .green, title: Self.destination.titleKey) {
                Picker(Self.destination.title, selection: $service.settings.saveDestination) {
                    Text("Klasöre kaydet").tag(ScreenshotSaveDestination.folder)
                    Text("Her seferinde sor").tag(ScreenshotSaveDestination.ask)
                    Text("Hiç kaydetme").tag(ScreenshotSaveDestination.none)
                }
                .labelsHidden().fixedSize()
                .pocketMenuPicker()
            }
            .settingsSearchAnchor(Self.destination)
            // Also where the preview card's Save and the editor put a capture, whatever the destination.
            SettingsRow(symbol: "folder.fill", color: .blue, title: Self.folder.titleKey,
                        detail: service.folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) {
                HStack(spacing: PocketSpacing.xs) {
                    Button("Değiştir…") { chooseFolder() }
                    Button { NSWorkspace.shared.open(service.folder) } label: { Image(systemName: "arrow.up.forward.app") }
                        .help("Klasörü aç")
                        .accessibilityLabel("Klasörü aç")
                }
            }
            .settingsSearchAnchor(Self.folder)
            Text("Saydam pencere gölgeleri PNG ve HEIC’te korunur; JPG’de beyaz zemine basılır.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, PocketSpacing.m).padding(.vertical, PocketSpacing.s)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = service.folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        service.settings.folder = url.path
    }

    // MARK: History

    private var pinnedCaptures: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("Ekranda Sabitlenenler", icon: "pin")
            Text("Önizlemedeki Sabitle düğmesinden veya geçmişteki menüden görüntüyü sabitle. Sabit görüntüler bu oturumda bellekte tutulur; modül kapanınca kapanır.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if service.latestCapture != nil || service.latestSaved != nil {
                Button("Son Çekimi Sabitle") { Task { await service.pinLatest() } }.disabled(service.busy)
            }
            ForEach(pins.items) { model in
                HStack {
                    Text(verbatim: "\(model.capture.image.width) × \(model.capture.image.height)").monospacedDigit()
                    Spacer()
                    Button("Göster") { pins.show(model.id) }
                    Button("Kapat") { pins.close(model.id) }
                }
            }
            if !pins.items.isEmpty { Button("Tüm Sabitlemeleri Kapat") { pins.closeAll() } }
        }.frame(maxWidth: .infinity, alignment: .leading).pocketCard()
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack {
                Text("Geçmiş").font(.headline)
                Spacer()
                Text("Son 30 gün · \(service.history.entries.count) çekim").font(.subheadline).foregroundStyle(.secondary)
            }
            if service.history.entries.isEmpty {
                VStack(spacing: PocketSpacing.s) {
                    Image(systemName: "photo.on.rectangle.angled").font(.largeTitle).foregroundStyle(.tertiary)
                    Text("Henüz kaydedilmiş ekran görüntüsü yok.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: PocketSpacing.m)], spacing: PocketSpacing.m) {
                    ForEach(service.history.entries) { entry in HistoryTile(entry: entry) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}

// MARK: - Capture tile

private struct CaptureModeTile: View {
    let mode: ScreenshotMode
    @ObservedObject var service: ScreenshotService
    @Environment(\.pocketTint) private var tint
    @State private var hovering = false
    @State private var editingShortcut = false

    private var primary: Bool { mode == .allInOne }

    var body: some View {
        VStack(spacing: PocketSpacing.s) {
            Button { service.capture(mode) } label: {
                VStack(spacing: PocketSpacing.s) {
                    Image(systemName: mode.symbol)
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(primary ? Color.accentColor : .primary)
                        .frame(width: 48, height: 48)
                        .background(PocketTheme.panel, in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                    Text(mode.localizedTitle).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(service.busy)
            .help(Text("\(mode.localizedTitle) çek"))
            let holder = service.shortcutHolders[mode]
            Button { editingShortcut = true } label: { ShortcutCaps(combo: service.settings.shortcuts[mode], holder: holder) }
                .buttonStyle(.plain)
                .help(holder.map { Text("Kısayolu değiştir. \($0.explanation)") } ?? Text("Kısayolu değiştir"))
                .popover(isPresented: $editingShortcut, arrowEdge: .bottom) {
                    ScreenshotShortcutEditor(mode: mode, service: service)
                }
        }
        .padding(.vertical, PocketSpacing.m)
        .padding(.horizontal, PocketSpacing.s)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)
                .fill(primary ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.20), Color.accentColor.opacity(0.08)], startPoint: .top, endPoint: .bottom))
                              : AnyShapeStyle(Color.primary.opacity(hovering ? 0.08 : 0.045)))
        }
        .overlay {
            RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)
                .strokeBorder(primary ? Color.accentColor.opacity(0.35) : PocketTheme.line)
        }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
        .contextMenu {
            ForEach(ScreenshotDelay.allCases.filter { $0 != .off }, id: \.self) { delay in
                if let seconds = delay.seconds { Button("\(seconds) sn gecikmeyle çek") { service.capture(mode, delay: delay) } }
            }
            if service.settings.captureDelay != .off { Button("Hemen çek") { service.capture(mode, delay: .off) } }
        }
    }
}

/// The popover that changes one mode's shortcut: the recorder, and a way back to the keys the mode ships with.
struct ScreenshotShortcutEditor: View {
    let mode: ScreenshotMode
    @ObservedObject var service: ScreenshotService
    /// Image tests show the recorder's states that otherwise need key presses.
    var recorderStatus = KeyComboRecorder.Status()
    @Environment(\.keyComboRecording) private var recordingSupport

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Text("\(mode.localizedTitle) kısayolu").font(.headline)
            KeyComboRecorder(combo: Binding(get: { service.settings.shortcuts[mode] }, set: { service.settings.shortcuts[mode] = $0 }),
                             allowsClearing: true, recording: { service.recordingShortcut = $0 }, noticeAlignment: .leading,
                             initialStatus: recorderStatus)
            Text("Tıkla ve yeni kısayola bas; kapatmak için kayıt sırasında ⌫.").font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let standard = ScreenshotSettings.defaultShortcuts[mode], !service.settings.hasDefaultShortcut(mode) {
                resetButton(to: standard)
            }
        }
        .padding(PocketSpacing.m)
        .frame(width: 260)
        .onGlassSurface()
    }

    /// Another tool may have taken the default keys since; they are not given to two tools at once.
    @ViewBuilder private func resetButton(to standard: KeyCombo) -> some View {
        let keys = KeyComboPresentation.displayName(standard)
        let taker = recordingSupport.toolUsing(standard)
        Divider()
        Button("Varsayılana Döndür (\(keys))") { service.settings.resetShortcut(mode) }
            .disabled(taker != nil)
        if let taker {
            Text("\(keys), \(taker) için kullanılıyor").font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension ScreenshotShortcutHolder {
    /// Who else answers the shortcut, for the warning next to it.
    var explanation: String {
        switch self {
        case .app(let name): String(localized: "Bu kısayolu şu uygulama da kullanıyor: \(name)")
        case .macOS: String(localized: "macOS’un kendi ekran görüntüsü kısayolu da bu tuşları kullanıyor.")
        case .unknown: String(localized: "macOS bu kısayolu kaydetmedi; başka bir uygulama kullanıyor olabilir.")
        }
    }
}

/// A shortcut drawn as keyboard keys, or "Kısayol ekle" when none is set.
private struct ShortcutCaps: View {
    let combo: KeyCombo?
    /// Who else uses the keys, shown as a warning.
    var holder: ScreenshotShortcutHolder?

    var body: some View {
        HStack(spacing: 3) {
            if let combo {
                ForEach(Array(Self.caps(combo.displayName).enumerated()), id: \.offset) { _, cap in
                    Text(verbatim: cap).font(.system(size: 11, weight: .semibold)).frame(minWidth: 16).padding(.horizontal, 4).padding(.vertical, 2)
                        .background(PocketTheme.panel, in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous).strokeBorder(PocketTheme.line) }
                        .shadow(color: .black.opacity(0.08), radius: 0, y: 1)
                }
            } else {
                Text("Kısayol ekle").font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .overlay { RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous).strokeBorder(PocketTheme.line, style: StrokeStyle(lineWidth: 1, dash: [3])) }
            }
            if let holder {
                Image(systemName: PocketTone.warning.symbol).font(.caption).foregroundStyle(PocketTone.warning.color)
                    .accessibilityLabel(holder.explanation)
            }
        }
        .foregroundStyle(.secondary)
    }

    /// "⇧⌘5" → ["⇧", "⌘", "5"]: each modifier its own key, the rest as one.
    static func caps(_ name: String) -> [String] {
        let modifiers: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]
        var caps = name.filter { modifiers.contains($0) }.map(String.init)
        let key = String(name.filter { !modifiers.contains($0) })
        if !key.isEmpty { caps.append(key) }
        return caps
    }
}

private struct ScreenshotNotice<Accessory: View>: View {
    let symbol: String
    let text: Text
    @ViewBuilder var accessory: () -> Accessory

    init(symbol: String, text: Text, @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }) {
        self.symbol = symbol
        self.text = text
        self.accessory = accessory
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
            Image(systemName: symbol).foregroundStyle(PocketTone.warning.color)
            text.font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: PocketSpacing.s)
            accessory()
        }
        .padding(.horizontal, PocketSpacing.m).padding(.vertical, PocketSpacing.s)
        .background(PocketTone.warning.color.opacity(0.12), in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
    }
}

// MARK: - Settings rows (System Settings style)

struct SettingsGroup<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, PocketSpacing.xs)
            VStack(spacing: 0) {
                Group(subviews: content()) { subviews in
                    ForEach(Array(subviews.enumerated()), id: \.offset) { index, subview in
                        if index > 0 { Divider().padding(.leading, 46) }
                        subview
                    }
                }
            }
            .environment(\.settingsSearchRowsFillCard, true)
            .pocketCard(padding: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsRow<Accessory: View>: View {
    let symbol: String
    let color: Color
    let title: LocalizedStringKey
    var detail: String?
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail { Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            }
            Spacer(minLength: PocketSpacing.s)
            accessory().pocketSwitch()
        }
        .padding(.horizontal, PocketSpacing.m)
        .padding(.vertical, 7)
    }
}

// MARK: - History

private struct HistoryTile: View {
    let entry: ScreenshotHistoryEntry
    @State private var thumbnail: NSImage?
    @State private var hovering = false
    @State private var outputTask: Task<Void, Never>?
    @State private var outputBusy = false

    var body: some View {
        // The hover buttons are a mouse shortcut; the context menu and the VoiceOver actions reach every action.
        tile
            .contextMenu {
                Button("Düzenle") { edit() }
                Button("Kopyala") { copy() }
                fileActions
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(entry.date.dayAndTime(date: .abbreviated, time: .shortened)))
            .accessibilityValue(Text(verbatim: "\(entry.pixelWidth) × \(entry.pixelHeight) · \(entry.mode.localizedTitle)"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { edit() }
            .accessibilityAction(named: Text("Kopyala")) { copy() }
            .accessibilityAction(named: Text("Aç")) { open() }
            .accessibilityAction(named: Text("Finder’da Göster")) { reveal() }
            .accessibilityAction(named: Text("Ekranda sabitle")) { pin() }
            .accessibilityAction(named: Text("Geçmişten Kaldır")) { ScreenshotService.shared.removeFromHistory(entry.id) }
    }

    private var tile: some View {
        Color.clear
            .aspectRatio(16 / 11, contentMode: .fit)
            .background(.quaternary)
            .overlay {
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().scaledToFill()
                }
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.date.dayAndTime(date: .abbreviated, time: .shortened)).font(.caption.weight(.semibold))
                        Text(verbatim: "\(entry.pixelWidth) × \(entry.pixelHeight) · \(entry.mode.localizedTitle)").font(.caption2).opacity(0.85)
                    }
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(8)
                }
                .frame(height: 52)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                if hovering {
                    HStack(spacing: 5) {
                        tileButton("pencil", help: "Düzenle") { edit() }
                        tileButton("doc.on.doc", help: "Kopyala") { copy() }
                        Menu { fileActions } label: {
                            Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 24, height: 24).background(.black.opacity(0.55), in: Circle())
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .help("Diğer işlemler")
                        .accessibilityLabel("Diğer işlemler")
                    }
                    .padding(6)
                    .disabled(outputBusy)
                    .transition(.opacity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous).strokeBorder(PocketTheme.line) }
        .contentShape(RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onTapGesture(count: 2) { edit() }
        .task(id: entry.path) { thumbnail = await Self.loadThumbnail(entry.path) }
        .onDisappear { outputTask?.cancel() }
        .overlay { if outputBusy { ProgressView().padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous)) } }
        .help(entry.path)
    }

    @ViewBuilder private var fileActions: some View {
        Button("Aç") { open() }
        Button("Finder’da Göster") { reveal() }
        ShareLink("Paylaş…", item: URL(fileURLWithPath: entry.path))
        Divider()
        Button("Ekranda sabitle") { pin() }.disabled(ScreenshotService.shared.busy || outputBusy)
        Button("Geçmişten Kaldır") { ScreenshotService.shared.removeFromHistory(entry.id) }
    }

    private func open() { NSWorkspace.shared.open(URL(fileURLWithPath: entry.path)) }
    private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)]) }

    private func tileButton(_ symbol: String, help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(.black.opacity(0.55), in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func edit() {
        perform { capture in ScreenshotEditor.open(capture, service: .shared) }
    }
    private func pin() {
        perform { capture in _ = ScreenshotService.shared.pin(capture) }
    }

    private func copy() {
        perform { capture in
            let data = try await ScreenshotAsyncOutput.encode(capture.image, format: .png, quality: 1, scale: Double(capture.scale))
            try Task.checkCancellation()
            guard ScreenshotService.shared.moduleRunning else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setData(data, forType: .png)
            PocketToast.show(String(localized: "Panoya kopyalandı"), symbol: "doc.on.doc")
        }
    }

    private func perform(_ operation: @escaping @MainActor (ScreenshotCapture) async throws -> Void) {
        guard !outputBusy, ScreenshotService.shared.moduleRunning, !ScreenshotService.shared.busy else { return }
        outputBusy = true
        let entry = entry
        outputTask = Task {
            defer { outputBusy = false; outputTask = nil }
            do {
                let capture = try await ScreenshotAsyncOutput.load(entry)
                try Task.checkCancellation()
                guard ScreenshotService.shared.moduleRunning else { return }
                try await operation(capture)
            } catch is CancellationError {} catch {
                PocketToast.show(String(localized: "Görüntü dışa aktarılamadı: \(error.localizedDescription)"), symbol: "exclamationmark.triangle")
            }
        }
    }

    private static func loadThumbnail(_ path: String) async -> NSImage? {
        await Task.detached {
            guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                              kCGImageSourceThumbnailMaxPixelSize: 480,
                                                                              kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
            else { return nil }
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }.value
    }
}
