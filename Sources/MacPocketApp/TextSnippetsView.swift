import AppKit
import MacPocketCore
import MacPocketShared
import MacPocketUI
import SwiftUI
import UniformTypeIdentifiers

/// Tools → Metin Kısayolları: the snippet list beside the editor of the selected one, the try-it field, and the apps
/// no snippet expands in.
struct TextSnippetsView: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [enabled, excluded]
    private static let enabled = SettingsSearchItem("textSnippets.enabled", section: "", title: "Metin kısayollarını aç",
                                                    keywords: "text expansion snippets")
    private static let excluded = SettingsSearchItem("textSnippets.excluded", section: "", title: "Hariç tutulan uygulamalar",
                                                     keywords: "exclude ignore apps yok say")

    @ObservedObject private var service: TextSnippetService
    @ObservedObject private var runtime = PocketModuleRuntime.shared
    @State private var selection: UUID?
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var fileError: String?

    init(service: TextSnippetService = .shared, selection: UUID? = nil) {
        self.service = service
        _selection = State(initialValue: selection)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Metin Kısayolları",
                              subtitle: "Kısa bir tetikleyici yaz; her uygulamada tam metne dönüşsün.",
                              icon: "text.badge.plus") {
                statusBadge
            } summary: {
                summary
            }
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.l) {
                    if !runtime.available.contains(.textSnippets) {
                        PocketModuleOffCard(module: .textSnippets)
                    } else {
                        PocketFeatureSwitchCard(title: Self.enabled.titleKey,
                                                detail: "Yazdığın son birkaç karakter yalnız bellekte tutulur; parola alanlarında, Güvenli Giriş açıkken ve hariç tuttuğun uygulamalarda hiçbir şey yapılmaz.",
                                                isOn: $service.settings.enabled)
                            .settingsSearchAnchor(Self.enabled)
                        library
                        TextSnippetTryField(service: service)
                        TextSnippetAppsCard(apps: $service.settings.excludedApps,
                                            title: Self.excluded.titleKey,
                                            detail: "Bu uygulamalarda hiçbir kısayol açılmaz. Parola yöneticileri her zaman hariçtir.")
                            .settingsSearchAnchor(Self.excluded)
                    }
                }
                .padding(.bottom, PocketSpacing.l)
            }
        }
        .pocketPage()
        .onAppear {
            service.loadLibraryIfNeeded()
            service.configure()
            if selection == nil { selection = service.snippets.first?.id }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pocketFind)) { _ in searchFocused = true }
    }

    // MARK: - Heading

    @ViewBuilder
    private var statusBadge: some View {
        switch service.status {
        case .active:
            PocketStatusBadge(text: "Etkin", systemImage: "checkmark.circle.fill", tone: .success)
        case .needsPermission:
            PocketStatusBadge(text: "İzin bekliyor", systemImage: "lock", tone: .warning)
        case .tapFailed:
            PocketStatusBadge(text: "Başlatılamadı", systemImage: "exclamationmark.triangle.fill", tone: .critical)
        case .noSnippets:
            PocketStatusBadge(text: "Metin kısayolu yok", systemImage: "circle.dashed", tone: .neutral)
        case .off, .moduleOff:
            PocketStatusBadge(text: "Kapalı", systemImage: "circle", tone: .neutral)
        }
    }

    @ViewBuilder
    private var summary: some View {
        if service.status == .needsPermission {
            PocketPermissionCard.accessibility(granted: false, detail: "Yazdığın tetikleyiciyi görmek ve yerine metni yapıştırmak için.")
        }
        if service.status == .tapFailed {
            HStack(spacing: PocketSpacing.m) {
                PocketMessage("Klavye dinlenemedi. Erişilebilirlik iznini kontrol edip yeniden dene.", tone: .critical)
                Button("Yeniden Dene") { service.configure(retryFailedTap: true) }
            }
        }
        if let problem = service.readProblem {
            PocketMessage(problem, tone: .warning).dismissible { service.readProblem = nil }
        }
        if let problem = service.saveProblem {
            PocketMessage(problem, tone: .critical)
        }
        if let fileError {
            PocketMessage(fileError, tone: .critical).dismissible { self.fileError = nil }
        }
        if service.status == .active, let reason = service.lastSkipReason {
            PocketMessage(reason.message, tone: .neutral)
        }
    }

    // MARK: - List and editor

    private var filtered: [TextSnippet] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return service.snippets }
        return service.snippets.filter {
            $0.trigger.localizedStandardContains(query) || $0.title.localizedStandardContains(query)
                || $0.expansion.localizedStandardContains(query)
        }
    }

    private var library: some View {
        HStack(alignment: .top, spacing: PocketSpacing.l) {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                PocketSearchField("Kısayol ara…", text: $search, focus: $searchFocused)
                list
                listActions
            }
            .frame(maxWidth: service.snippets.isEmpty ? .infinity : 300)
            // Without a snippet there is nothing to edit; the empty list takes the whole card.
            if !service.snippets.isEmpty {
                Divider()
                editor
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .frame(minHeight: 420)
        .pocketCard()
    }

    @ViewBuilder
    private var list: some View {
        let rows = filtered
        List(selection: $selection) {
            ForEach(rows) { snippet in
                TextSnippetRow(snippet: snippet, hasError: (service.issues[snippet.id] ?? []).contains(where: \.isError))
                    .tag(snippet.id)
                    .contextMenu {
                        Button("Sil", role: .destructive) { delete([snippet.id]) }
                    }
            }
        }
        .listStyle(.inset)
        .alternatingRowBackgrounds(.disabled)
        .scrollContentBackground(.hidden)
        .frame(minHeight: 320)
        .onDeleteCommand { if let selection { delete([selection]) } }
        .overlay {
            if service.snippets.isEmpty {
                ContentUnavailableView {
                    Label("Henüz kısayol yok", systemImage: "text.badge.plus")
                } description: {
                    Text("Örneğin ;mail yazınca e-posta adresin gelsin.")
                } actions: {
                    Button("Metin Kısayolu Ekle", action: add).buttonStyle(.pocketPrimary)
                }
            } else if rows.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .accessibilityLabel("Metin kısayolları")
    }

    private var listActions: some View {
        HStack(spacing: PocketSpacing.s) {
            Button("Metin Kısayolu Ekle", systemImage: "plus", action: add)
                .labelStyle(.iconOnly)
                .help("Metin kısayolu ekle")
                .disabled(service.libraryLocked || service.snippets.count >= TextSnippetValidation.maximumSnippetCount)
            Button("Seçili Kısayolu Sil", systemImage: "minus") { if let selection { delete([selection]) } }
                .labelStyle(.iconOnly)
                .help("Seçili kısayolu sil")
                .disabled(service.libraryLocked || selection == nil)
            Spacer(minLength: 0)
            Menu("Diğer", systemImage: "ellipsis.circle") {
                Button("İçe Aktar…", systemImage: "square.and.arrow.down", action: importSnippets)
                    .disabled(service.libraryLocked)
                Button("Dışa Aktar…", systemImage: "square.and.arrow.up", action: exportSnippets)
                    .disabled(service.snippets.isEmpty)
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("İçe ve dışa aktar")
        }
        .buttonStyle(.borderless)
        .controlSize(.regular)
    }

    @ViewBuilder
    private var editor: some View {
        if let selection, let snippet = service.snippets.first(where: { $0.id == selection }) {
            TextSnippetEditor(snippet: Binding(get: { service.snippets.first { $0.id == selection } ?? snippet },
                                               set: { service.update($0) }),
                              issues: service.issues[selection] ?? [],
                              title: { id in service.snippets.first { $0.id == id }?.trigger ?? "" })
                .id(selection)
                .disabled(service.libraryLocked)
        } else if !service.snippets.isEmpty {
            PocketEmptyState(title: "Bir kısayol seç", systemImage: "sidebar.left",
                             detail: "Düzenlemek için soldaki listeden bir kısayol seç.")
        }
    }

    private func add() {
        search = ""
        if let id = service.addSnippet() { selection = id }
    }

    private func delete(_ ids: Set<UUID>) {
        let removed = service.snippets.enumerated().filter { ids.contains($0.element.id) }.map { (index: $0.offset, snippet: $0.element) }
        guard !removed.isEmpty else { return }
        let remaining = service.snippets.filter { !ids.contains($0.id) }
        let nextIndex = min(removed[0].index, max(remaining.count - 1, 0))
        service.delete(ids)
        selection = remaining.isEmpty ? nil : remaining[nextIndex].id
        let text = removed.count == 1
            ? String(localized: "\(removed[0].snippet.trigger) silindi.")
            : String(localized: "\(removed.count) kısayol silindi.")
        PocketToast.show(text, symbol: "trash", over: NSApp.keyWindow,
                         action: .init(title: String(localized: "Toast.undo", defaultValue: "Geri Al")) { service.restore(removed) })
    }

    // MARK: - Files

    private func exportSnippets() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = String(localized: "MacPocket Metin Kısayolları") + ".json"
        let window = NSApp.keyWindow
        Task {
            guard await panel.present(attachedTo: window) == .OK, let url = panel.url else { return }
            do {
                try service.exportData().write(to: url, options: .atomic)
                PocketToast.show(String(localized: "\(service.snippets.count) kısayol dışa aktarıldı."), symbol: "square.and.arrow.up", over: window)
            } catch {
                fileError = error.localizedDescription
            }
        }
    }

    private func importSnippets() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        let window = NSApp.keyWindow
        Task {
            guard await panel.present(attachedTo: window) == .OK, let url = panel.url else { return }
            do {
                // The size is checked before reading, so a wrong file is not loaded whole.
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= TextSnippetStore.maximumFileBytes else { throw TextSnippetStoreError.tooLarge }
                let result = try service.importData(Data(contentsOf: url))
                fileError = nil
                if let first = result.library.dropFirst(result.library.count - result.added).first { selection = first.id }
                var message = String(localized: "\(result.added) kısayol eklendi.")
                if result.existing > 0 { message += " " + String(localized: "\(result.existing) kısayol zaten vardı, atlandı.") }
                if result.overLimit > 0 { message += " " + String(localized: "Sınıra ulaşıldı: \(result.overLimit) kısayol eklenmedi.") }
                PocketToast.show(message, symbol: "square.and.arrow.down", over: window)
            } catch {
                fileError = error.localizedDescription
            }
        }
    }
}

extension TextSnippetService.SkipReason {
    var message: String {
        switch self {
        case .secureInput: String(localized: "Son kısayol açılmadı: Güvenli Giriş açıktı (bir parola alanı ya da terminalin güvenli klavye girişi).")
        case .passwordField: String(localized: "Son kısayol açılmadı: imleç bir parola alanındaydı.")
        case .clipboardUnavailable: String(localized: "Son kısayol açılmadı: pano kopyalanamadı. Panoda çok büyük ya da yalnız istenince üretilen bir içerik var.")
        }
    }
}

// MARK: - Row

private struct TextSnippetRow: View {
    let snippet: TextSnippet
    let hasError: Bool

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(verbatim: snippet.displayTitle).lineLimit(1)
                HStack(spacing: PocketSpacing.xs) {
                    Text(verbatim: snippet.trigger)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                    if snippet.useCount > 0 {
                        Text(verbatim: "·").font(.caption)
                        Text("\(snippet.useCount) kez").font(.caption).monospacedDigit()
                    }
                }
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if hasError {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .help("Bu kısayol düzeltilene dek açılmaz")
                    .accessibilityHidden(true)
            } else if !snippet.isEnabled {
                Image(systemName: "pause.circle").foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, PocketSpacing.xxs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: snippet.displayTitle))
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: Text {
        var parts = [String(localized: "Tetikleyici \(snippet.trigger)")]
        if snippet.useCount > 0 { parts.append(String(localized: "\(snippet.useCount) kez kullanıldı")) }
        if hasError { parts.append(String(localized: "Düzeltilmesi gerekiyor")) } else if !snippet.isEnabled { parts.append(String(localized: "Kapalı")) }
        return Text(verbatim: parts.joined(separator: ", "))
    }
}

// MARK: - Editor

private struct TextSnippetEditor: View {
    @Binding var snippet: TextSnippet
    let issues: [TextSnippetIssue]
    /// The trigger of another snippet, for issue texts.
    let title: (UUID) -> String
    @FocusState private var expansionFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.m) {
                Text(verbatim: snippet.displayTitle).font(.title3.weight(.semibold)).lineLimit(1)
                Spacer(minLength: PocketSpacing.s)
                Toggle("Açık", isOn: $snippet.isEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityLabel("Bu kısayolu genişlet")
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: PocketSpacing.m, verticalSpacing: PocketSpacing.s) {
                GridRow {
                    Text("Tetikleyici").gridColumnAlignment(.trailing)
                    TextField("Tetikleyici", text: $snippet.trigger, prompt: Text(verbatim: ";mail"))
                        .font(.body.monospaced())
                        .frame(maxWidth: 240)
                        .accessibilityLabel("Tetikleyici")
                }
                GridRow {
                    Text("Başlık")
                    TextField("Başlık", text: $snippet.title, prompt: Text("İsteğe bağlı"))
                        .frame(maxWidth: 360)
                        .accessibilityLabel("Başlık")
                }
            }
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                Text("Metin")
                TextEditor(text: $snippet.expansion)
                    .font(.body)
                    .focused($expansionFocused)
                    .scrollContentBackground(.hidden)
                    .padding(PocketSpacing.xs)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.75)
                    }
                    .pocketFocusRing(expansionFocused, in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
                    .frame(minHeight: 120, maxHeight: 220)
                    .accessibilityLabel("Metin")
                placeholders
            }
            if !issues.isEmpty {
                VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                    ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                        Label(issue.message(title), systemImage: issue.isError ? "exclamationmark.triangle.fill" : "info.circle")
                            .font(.callout)
                            .foregroundStyle(issue.isError ? Color.orange.readableText : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if snippet.useCount > 0 {
                HStack(spacing: PocketSpacing.xs) {
                    Text("\(snippet.useCount) kez kullanıldı")
                    if let lastUsed = snippet.lastUsed {
                        Text(verbatim: "·")
                        Text("Son kullanım \(lastUsed.formatted(.relative(presentation: .named).locale(pocketLocale)))")
                    }
                }
                .font(.callout).foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
            }
            DisclosureGroup("Bu kısayolun açılmayacağı uygulamalar (\(snippet.excludedApps.count))") {
                TextSnippetAppList(apps: $snippet.excludedApps)
                    .padding(.top, PocketSpacing.xs)
            }
        }
    }

    /// One row when it fits, two rows of two on a narrow window: the buttons never truncate.
    private var placeholders: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: PocketSpacing.xs) {
                Text("Ekle:").font(.callout).foregroundStyle(.secondary)
                placeholderButtons(TextSnippetPlaceholder.allCases)
            }
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                Text("Ekle:").font(.callout).foregroundStyle(.secondary)
                HStack(spacing: PocketSpacing.xs) { placeholderButtons([.date, .time]) }
                HStack(spacing: PocketSpacing.xs) { placeholderButtons([.clipboard, .cursor]) }
            }
        }
    }

    private func placeholderButtons(_ placeholders: [TextSnippetPlaceholder]) -> some View {
        ForEach(placeholders, id: \.self) { placeholder in
            Button { snippet.expansion += placeholder.rawValue } label: {
                Text(verbatim: placeholder.rawValue).font(.callout.monospaced())
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(placeholder.help)
            .accessibilityLabel(Text(verbatim: placeholder.rawValue))
            .accessibilityHint(Text(placeholder.help))
            .fixedSize()
        }
    }
}

extension TextSnippetPlaceholder {
    var help: String {
        switch self {
        case .date: String(localized: "Bugünün tarihi, uygulamanın diline göre")
        case .time: String(localized: "Şimdiki saat, 24 saat biçiminde (17:05)")
        case .clipboard: String(localized: "Panodaki metin")
        case .cursor: String(localized: "Metin eklendikten sonra imlecin duracağı yer")
        }
    }
}

extension TextSnippetIssue {
    func message(_ trigger: (UUID) -> String) -> String {
        switch self {
        case .triggerTooShort: String(localized: "Tetikleyici en az \(TextSnippetValidation.minimumTriggerLength) karakter olmalı.")
        case .triggerTooLong: String(localized: "Tetikleyici en fazla \(TextSnippetValidation.maximumTriggerLength) karakter olabilir.")
        case .triggerHasWhitespace: String(localized: "Tetikleyicide boşluk ya da satır sonu olamaz.")
        case .triggerHasControlCharacters: String(localized: "Tetikleyicide denetim karakteri olamaz.")
        case .emptyExpansion: String(localized: "Metin boş: bu kısayol açılmaz.")
        case .expansionTooLong: String(localized: "Metin en fazla \(TextSnippetValidation.maximumExpansionLength) karakter olabilir.")
        case .duplicate(let other): String(localized: "Aynı tetikleyici başka bir kısayolda da var (\(trigger(other))).")
        case .overlaps(let other): String(localized: "\(trigger(other)) ile çakışıyor: biri ötekinin içinde geçtiği için uzun olan hiç açılamaz. İkisi de düzeltilene dek açılmaz.")
        case .looksLikeWord: String(localized: "Yalnız harflerden oluşuyor: bir sözcük yazarken istemeden açılabilir. Başına ; gibi bir işaret koy.")
        }
    }
}

// MARK: - Try it

/// Expands snippets typed at the end of the field in place, with `TextSnippetTester`: no keyboard tap, no clipboard
/// write and no synthetic key, so it works before expansion is on and without permission.
private struct TextSnippetTryField: View {
    @ObservedObject var service: TextSnippetService
    @State private var text = ""
    @State private var selection: TextSelection?
    /// The text this field just wrote: its own change is not typing, so an expansion that ends with a trigger does not
    /// expand again.
    @State private var written: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Burada dene", icon: "keyboard") {
                if !text.isEmpty { Button("Temizle") { text = "" }.buttonStyle(.borderless) }
            }
            Text("Bir tetikleyici yaz; açık ve sorunsuz kısayollar burada hemen açılır. Bu alan panoya ve diğer uygulamalara dokunmaz.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Deneme alanı", text: $text, selection: $selection, prompt: Text("Örneğin ;mail yaz"), axis: .vertical)
                .lineLimit(3...8)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .accessibilityLabel("Deneme alanı")
                .onChange(of: text) { old, new in expand(old: old, new: new) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private func expand(old: String, new: String) {
        guard new != written else { return }
        written = nil
        let matcher = TextSnippetMatcher(snippets: service.expandable)
        let clipboard = service.expandable.contains { TextSnippetTemplate.usesClipboard($0.expansion) }
            ? NSPasteboard.general.string(forType: .string) : nil
        guard let expansion = TextSnippetTester.expand(old: old, new: new, snippets: service.expandable, matcher: matcher,
                                                       context: .init(date: Date(), locale: pocketLocale, clipboard: clipboard)) else { return }
        written = expansion.text
        text = expansion.text
        let caret = expansion.text.index(expansion.text.startIndex, offsetBy: expansion.caret)
        selection = TextSelection(insertionPoint: caret)
    }
}

// MARK: - Apps

/// The tool-wide excluded apps, in a card.
private struct TextSnippetAppsCard: View {
    @Binding var apps: [String]
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader(title, icon: "app.badge")
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextSnippetAppList(apps: $apps)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}

/// A list of apps by bundle identifier with remove buttons and an "add" button.
private struct TextSnippetAppList: View {
    @Binding var apps: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            ForEach(apps, id: \.self) { bundleID in
                HStack(spacing: PocketSpacing.s) {
                    PocketAppIcon(url: NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID), size: 20)
                    Text(verbatim: Self.name(of: bundleID))
                    Text(verbatim: bundleID).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("\(Self.name(of: bundleID)) uygulamasını listeden çıkar", systemImage: "minus.circle") {
                        apps.removeAll { $0 == bundleID }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
            }
            Button("Uygulama ekle…", systemImage: "plus", action: addApplications)
        }
    }

    private static func name(of bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundleID
    }

    private func addApplications() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        let window = NSApp.keyWindow
        Task {
            guard await panel.present(attachedTo: window) == .OK else { return }
            let ids = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
            for id in ids where !apps.contains(id) { apps.append(id) }
        }
    }
}
