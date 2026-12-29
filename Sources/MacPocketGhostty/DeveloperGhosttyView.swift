import MacPocketCore
import MacPocketShared
import MacPocketUI
import SwiftUI

/// Geliştirici › Ghostty heading buttons.
package struct DeveloperGhosttyActions: View {
    let model: GhosttyConfigModel

    package init(model: GhosttyConfigModel) { self.model = model }

    package var body: some View {
        HStack(spacing: PocketSpacing.s) {
            if model.phase == .loaded {
                Button("Geri Al", systemImage: "arrow.uturn.backward") { model.undo() }
                    .labelStyle(.iconOnly).help("Geri Al").disabled(!model.canUndo)
                Button("Yinele", systemImage: "arrow.uturn.forward") { model.redo() }
                    .labelStyle(.iconOnly).help("Yinele").disabled(!model.canRedo)
                Button("Ghostty’yi Aç", systemImage: "terminal") { model.openGhostty() }
            }
            Button { Task { await model.load() } } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                .disabled(model.phase == .loading || model.isDirty || model.isSaving)
                .help(model.isDirty ? "Önce taslağı kaydet ya da vazgeç" : "Dosyayı yeniden oku")
                .keyboardShortcut("r", modifiers: .command)
        }
    }
}

/// Geliştirici › Ghostty: a visual editor for Ghostty's config. Changes collect in a draft; Save lets Ghostty check
/// them, keeps a backup and applies them to the running app.
package struct DeveloperGhosttyView: View {
    @Bindable var model: GhosttyConfigModel

    package init(model: GhosttyConfigModel) { self.model = model }

    package var body: some View {
        content
            .task { await model.loadIfNeeded() }
            .task(id: model.notice) {
                guard let notice = model.notice, notice.tone == .success else { return }
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, model.notice == notice else { return }
                model.notice = nil
            }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle, .loading:
            PocketProgressRow(message: "Ghostty ayarları okunuyor…")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        case .notInstalled:
            PocketEmptyState(title: "Ghostty kurulu değil", systemImage: "terminal", detail: "Ghostty’yi kurunca config dosyanı buradan oluşturup düzenleyebilirsin.") {
                if let site = URL(string: "https://ghostty.org/download") { Link("İndirme Sayfasını Aç", destination: site) }
                Button("Yeniden Denetle") { Task { await model.load() } }
            }
        case .failed(let message):
            ContentUnavailableView {
                Label("Config okunamadı", systemImage: "exclamationmark.triangle")
            } description: {
                Text(verbatim: message)
            } actions: {
                Button("Yeniden Dene") { Task { await model.load() } }
            }
        case .loaded: editor
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            GlassTabBar(tabs: [
                GlassTab(id: GhosttyConfigModel.Section.overview, title: "Genel Bakış", symbol: "square.grid.2x2"),
                GlassTab(id: .theme, title: "Tema", symbol: "paintpalette"),
                GlassTab(id: .font, title: "Yazı Tipi", symbol: "textformat"),
                GlassTab(id: .behavior, title: "Davranış", symbol: "slider.horizontal.3"),
                GlassTab(id: .keybinds, title: "Kısayollar", symbol: "keyboard"),
                GlassTab(id: .everything, title: "Tüm Ayarlar", symbol: "list.bullet"),
                GlassTab(id: .file, title: "Dosya", symbol: "doc.text"),
            ], selection: $model.section, label: "Ghostty bölümü", tinted: false)
            if let notice = model.notice { PocketMessage(notice.text, tone: notice.tone).dismissible { model.notice = nil } }
            if model.file?.isWritable == false {
                PocketMessage("Bu dosya salt okunur (örneğin Nix ya da home-manager yönetiyor). Ayarları görebilirsin, ama MacPocket değiştiremez.", tone: .warning)
            }
            section.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if model.isDirty { GhosttySaveBar(model: model) }
        }
    }

    @ViewBuilder private var section: some View {
        switch model.section {
        case .overview: GhosttyOverview(model: model)
        case .theme: GhosttyThemeSection(model: model)
        case .font: GhosttyFontSection(model: model)
        case .behavior: GhosttyBehaviorSection(model: model)
        case .keybinds: GhosttyKeybindSection(model: model)
        case .everything: GhosttyAllSettings(model: model)
        case .file: GhosttyFileSection(model: model)
        }
    }
}

/// What a section scrolls: every section except the lists that scroll themselves.
struct GhosttyPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) { content }
                .padding(.bottom, PocketSpacing.l)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Save

/// Stays under every section while the draft differs from the file.
private struct GhosttySaveBar: View {
    let model: GhosttyConfigModel
    @State private var showsChanges = false

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            if !model.saveErrors.isEmpty {
                PocketMessage("Ghostty bu değişiklikleri kabul etmedi; dosyaya yazılmadı.", tone: .warning)
                ForEach(model.saveErrors) { GhosttyDiagnosticText(diagnostic: $0) }
            }
            if model.hasConflict {
                PocketMessage("Dosya sen düzenlerken başka bir programda değişti. Üzerine yazarsan oradaki sürüm yedeklenir.", tone: .warning)
                HStack {
                    Button("Üzerine Yaz") { Task { await model.save(overwritingConflict: true) } }
                    Button("Taslağı Bırak ve Yeniden Oku") {
                        model.discard()
                        Task { await model.load() }
                    }
                }
            }
            HStack(spacing: PocketSpacing.m) {
                Label("Kaydedilmemiş değişiklikler", systemImage: "pencil.circle.fill").font(.callout.weight(.medium))
                Button("\(model.changes.count) satır") { showsChanges.toggle() }
                    .buttonStyle(.link)
                    .popover(isPresented: $showsChanges, arrowEdge: .top) { GhosttyChanges(changes: model.changes) }
                Spacer()
                if model.isSaving { ProgressView().controlSize(.small).accessibilityLabel("Kaydediliyor") }
                Button("Değişikliklerden Vazgeç") { model.discard() }.disabled(model.isSaving)
                Button("Kaydet ve Uygula") { Task { await model.save() } }
                    .buttonStyle(.pocketPrimary)
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!model.canEdit)
            }
        }
        .pocketCard(padding: PocketSpacing.m, radius: PocketRadius.medium)
        .onExitCommand { showsChanges = false }
    }
}

private struct GhosttyChanges: View {
    let changes: [GhosttyConfigModel.Change]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                ForEach(changes) { change in
                    let added = change.kind == .added
                    Text(verbatim: (added ? "+ " : "− ") + change.text)
                        .font(.callout.monospaced())
                        .foregroundStyle(added ? AnyShapeStyle(PocketTone.success.readableTextColor) : AnyShapeStyle(.secondary))
                        .strikethrough(!added)
                        .textSelection(.enabled)
                        .accessibilityLabel(added ? "Eklenen: \(change.text)" : "Silinen: \(change.text)")
                }
            }
            .padding(PocketSpacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 460)
        .frame(maxHeight: 320)
    }
}

struct GhosttyDiagnosticText: View {
    let diagnostic: GhosttyDiagnostic

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
            if let line = diagnostic.line { Text("Satır \(line)").font(.callout).foregroundStyle(.secondary) }
            Text(verbatim: diagnostic.message).font(.callout.monospaced()).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Overview

private struct GhosttyOverview: View {
    let model: GhosttyConfigModel

    var body: some View {
        GhosttyPage {
            GhosttyPreview(model: model, dark: true)
            status
            findings(model.findings.filter { !$0.isSuggestion }, title: "Denetim", icon: "checkmark.shield", isSuggestions: false)
            presets
            findings(model.findings.filter(\.isSuggestion), title: "Öneriler", icon: "lightbulb", isSuggestions: true)
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("Config", icon: "doc.text") {
                if let version = model.installation?.version { Text(verbatim: "Ghostty \(version)").monospacedDigit() }
            }
            if let file = model.file {
                Text(verbatim: (file.url.path as NSString).abbreviatingWithTildeInPath)
                    .font(.callout.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle).help(file.url.path)
                if !file.exists {
                    Text("Henüz config dosyan yok. Aşağıdaki bir başlangıç ayarını seç ya da bölümlerden başla; dosya ilk kayıtta oluşur.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Ayar: \(Set(model.draft.entries.map(\.entry.key)).subtracting(["keybind"]).count) · Kısayol: \(model.draft.keybinds.count)").foregroundStyle(.secondary)
                }
            }
            if model.files.count > 1 {
                Text("Ghostty \(model.files.count) dosya okuyor; aynı ayar için sonraki dosya kazanır. Düzenlenen dosyayı Dosya bölümünden seçebilirsin.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    @ViewBuilder private func findings(_ items: [GhosttyFinding], title: LocalizedStringKey, icon: String, isSuggestions: Bool) -> some View {
        if !(items.isEmpty && isSuggestions), model.file?.exists == true || isSuggestions {
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                PocketSectionHeader(title, icon: icon) {
                    if !isSuggestions, items.filter(\.isFixable).count > 1 {
                        Button("Hepsini Düzelt") { model.fixAll() }.disabled(!model.canEdit)
                    }
                }
                if items.isEmpty { PocketMessage("Config’inde sorun bulunmadı.", tone: .success) }
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider() }
                    GhosttyFindingRow(model: model, finding: item)
                }
            }
            .pocketCard()
        }
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Başlangıç ayarları", icon: "wand.and.stars")
            Text("Taslağına eklenir; adı geçmeyen ayarların ve kısayolların olduğu gibi kalır.").font(.callout).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: PocketSpacing.m)], spacing: PocketSpacing.m) {
                ForEach(GhosttyPreset.allCases) { preset in
                    Button { model.apply(preset) } label: {
                        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                            Label(preset.title, systemImage: preset.symbol).font(.body.weight(.medium))
                            Text(preset.detail).font(.caption).foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(PocketSpacing.m)
                        .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.canEdit)
                }
            }
        }
        .pocketCard()
    }
}

private extension GhosttyPreset {
    var title: LocalizedStringKey {
        switch self {
        case .balanced: "Dengeli"
        case .glass: "Cam"
        case .focus: "Odak"
        case .developer: "Geliştirici araçları"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .balanced: "Açık ve koyu görünüme uyan Catppuccin teması, rahat boşluklar, çubuk imleç."
        case .glass: "Yarı saydam pencere, Liquid Glass bulanıklığı ve TokyoNight teması."
        case .focus: "Başlık ve kaydırma çubuğu yok; geniş boşluk, sabit imleç."
        case .developer: "Seçince kopyalama, 100 MB geçmiş, uzun komut bildirimi, SSH uyumu, sol ⌥ Alt olur."
        }
    }

    var symbol: String {
        switch self {
        case .balanced: "circle.lefthalf.filled"
        case .glass: "square.stack.3d.down.right"
        case .focus: "scope"
        case .developer: "hammer"
        }
    }
}

private struct GhosttyFindingRow: View {
    let model: GhosttyConfigModel
    let finding: GhosttyFinding

    var body: some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            Image(systemName: finding.isSuggestion ? "sparkles" : PocketTone.warning.symbol)
                .foregroundStyle(finding.isSuggestion ? PocketTheme.accent : PocketTone.warning.color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                title.font(.body.weight(.medium))
                detail.font(.callout).foregroundStyle(.secondary)
                if let line = finding.line { Text("Satır \(line)").font(.caption).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: PocketSpacing.m)
            switch finding.kind {
            case .invalid: Button("Dosyada Göster") { model.section = .file }
            case .missingTheme: Button("Tema Seç") { model.section = .theme }
            case .missingFont: Button("Yazı Tipi Seç") { model.section = .font }
            default: Button(finding.isSuggestion ? "Ekle" : "Düzelt") { model.fix(finding) }.disabled(!model.canEdit)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var title: Text {
        switch finding.kind {
        case .invalid: Text("Ghostty bu satırı kabul etmiyor")
        case .smallScrollback(let bytes): Text("Geçmiş yalnızca \(Int64(bytes).formatted(.byteCount(style: .decimal).locale(AppLocale.current)))")
        case .contradictoryFeatures(_, let feature, _): Text("“\(feature)” hem açık hem kapalı yazılmış")
        case .repeated(let key): Text("\(key) birden çok kez yazılmış")
        case .oldName(let key, _): Text("\(key) eski bir ad")
        case .missingTheme(let name): Text("“\(name)” teması bulunamadı")
        case .missingFont(let name): Text("“\(name)” yazı tipi kurulu değil")
        case .repeatedShortcut(let keys): Text("\(keys) iki kez tanımlı")
        case .quickTerminal: Text("Hızlı terminal: ⌘` ile her yerden aç")
        case .commandNotifications: Text("Uzun komut bitince bildirim al")
        case .remoteTerminfo: Text("SSH sunucularında terminal sorunlarını önle")
        }
    }

    private var detail: Text {
        switch finding.kind {
        case .invalid(let message): Text(verbatim: message)
        case .smallScrollback: Text("Bu ayar satır değil bayt sayar, yani eski çıktılar çabuk silinir. Düzeltince Ghostty’nin 50 MB varsayılanı kullanılır.")
        case .contradictoryFeatures(_, _, let wins): Text("Sonuncusu geçerli: \(wins). Düzeltince öteki silinir.")
        case .repeated: Text("Yalnızca son satır geçerli. Düzeltince öncekiler silinir.")
        case .oldName(_, let new): Text("Hâlâ çalışıyor, ama yeni adı \(new).")
        case .missingTheme: Text("Ghostty varsayılan renkleri kullanır.")
        case .missingFont: Text("Ghostty kendi yazı tipini kullanır.")
        case .repeatedShortcut: Text("Yalnızca son tanım çalışır. Düzeltince öncekiler silinir.")
        case .quickTerminal: Text("Ekranın üstünden inen bir terminal ekler. macOS, Ghostty için Erişilebilirlik izni ister.")
        case .commandNotifications: Text("Terminal odakta değilken 15 saniyeden uzun süren komutlar için macOS bildirimi gösterir.")
        case .remoteTerminfo: Text("Uzak sunucuda bozuk silme tuşu ve renkler için Ghostty’nin SSH uyumunu açar.")
        }
    }
}

// MARK: - Behavior

private struct GhosttyBehaviorSection: View {
    let model: GhosttyConfigModel

    var body: some View {
        GhosttyPage {
            ForEach([GhosttySetting.Group.window, .tabs, .quickTerminal, .scrolling, .clipboard, .mouse, .keyboard, .shell, .notifications, .closing]) { group in
                GhosttySettingsCard(model: model, group: group) {
                    if group == .quickTerminal, !model.merged.keybinds.contains(where: { $0.actionName == "toggle_quick_terminal" }) {
                        PocketMessage("Hızlı terminalin kısayolu yok. Genel Bakış’taki öneriden ya da Kısayollar bölümünden ekleyebilirsin.", tone: .accent)
                    }
                }
            }
        }
    }
}
