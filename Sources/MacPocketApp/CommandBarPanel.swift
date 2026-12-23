import AppKit
import MacPocketCore
import MacPocketShared
import MacPocketUI
import SwiftUI

private final class CommandBarWindow: OverlayPanel {
    var onResign: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func resignKey() { super.resignKey(); onResign?() }
}

@MainActor
final class CommandBarPanelController {
    private unowned let service: CommandBarService
    private var window: CommandBarWindow?
    private var keyMonitor: Any?
    var isVisible: Bool { window?.isVisible == true }
    #if DEBUG
    private(set) var diagnosticResign: [String: Bool]?
    #endif

    init(service: CommandBarService) { self.service = service }

    func show() {
        #if DEBUG
        diagnosticResign = nil
        #endif
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main else { return }
        let window = self.window ?? makeWindow()
        self.window = window
        window.contentView = NSHostingView(rootView: CommandBarView(service: service).pocketAppearanceRoot())
        let area = screen.visibleFrame
        let size = NSSize(width: min(700, area.width - 32), height: min(520, area.height - 32))
        window.setFrame(NSRect(x: area.midX - size.width / 2, y: min(area.maxY - size.height - 16, area.midY - size.height * 0.25),
                               width: size.width, height: size.height), display: true)
        window.makeKeyAndOrderFront(nil)
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return consumed ? nil : event
        }
    }

    /// Key events posted by assistive input (Accessibility Keyboard, Switch Control, scripting) arrive
    /// without a window and are delivered to the key window; they belong to the panel when the panel is the
    /// key window.
    static func targetsPanel(eventWindow: NSWindow?, keyWindow: NSWindow?, panel: NSWindow?) -> Bool {
        guard let panel else { return false }
        return (eventWindow ?? keyWindow) === panel
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard Self.targetsPanel(eventWindow: event.window, keyWindow: NSApp.keyWindow, panel: window) else { return false }
        // Input methods keep ownership of Return and arrows while composing marked text.
        if let editor = window?.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        if event.keyCode == 53 { service.close(); return true }
        let responder = window?.firstResponder
        guard responder is NSTextView || responder is NSTextField || responder === window else { return false }

        switch Self.command(keyCode: event.keyCode, modifiers: event.modifierFlags) {
        case .close?: service.close()
        case .move(let offset)?:
            service.move(by: offset)
            // Focus stays in the search field, so VoiceOver does not read the row by itself.
            if let row = service.selectedRow { AccessibilityNotification.Announcement(row.spoken).post() }
        case .run(let way)?: service.executeSelected(way)
        case .runResult(let index)?: service.execute(resultAt: index)
        case nil: return false
        }
        return true
    }

    enum KeyCommand: Equatable {
        case close, move(Int), run(CommandBarService.Way), runResult(Int)
    }

    /// Number-row key codes for 1–9: the same physical keys on every layout.
    private static let digitKeyCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    /// What a key does in the panel; nil leaves it to the search field (⌘A, ⌘C and typing).
    static func command(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> KeyCommand? {
        let held = modifiers.intersection([.command, .option, .control, .shift])
        switch keyCode {
        case 53: return .close
        case 125: return .move(1)
        case 126: return .move(-1)
        case 36, 76:
            switch held {
            case .option: return .run(.plainText)
            case .command: return .run(.reveal)
            default: return .run(.standard)
            }
        default:
            guard held == .command, let index = digitKeyCodes.firstIndex(of: keyCode) else { return nil }
            return .runResult(index)
        }
    }

    func close() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        window?.onResign = nil
        window?.endEditing(for: nil)
        window?.makeFirstResponder(nil)
        window?.orderOut(nil)
        window?.contentView = nil
        window?.onResign = { [weak self] in self?.resigned() }
    }

    private func resigned() {
        #if DEBUG
        diagnosticResign = ["appActive": NSApp.isActive, "windowVisible": window?.isVisible == true]
        #endif
        service.close()
    }

    private func makeWindow() -> CommandBarWindow {
        let window = CommandBarWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.title = String(localized: "Komut Çubuğu")
        window.onResign = { [weak self] in self?.resigned() }
        return window
    }

    #if DEBUG
    var diagnosticWindow: NSWindow? { window }
    var diagnosticResources: [String: Int] { ["keyMonitor": keyMonitor == nil ? 0 : 1, "visiblePanel": isVisible ? 1 : 0] }
    #endif
}

struct CommandBarView: View {
    @ObservedObject var service: CommandBarService
    @State private var focusRequest = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: PocketSpacing.m) {
                Image(systemName: "magnifyingglass").glassLegibleSecondary().accessibilityHidden(true)
                CommandSearchInput(text: $service.query, focusRequest: focusRequest)
                    .frame(height: 28)
                if service.loading { ProgressView().controlSize(.small).accessibilityLabel("Sonuçlar yükleniyor") }
                Button { service.close() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).accessibilityLabel("Komut Çubuğu’nu kapat")
            }
            .padding(PocketSpacing.l)
            Divider()
            HStack {
                Text("Komut Çubuğu").font(.headline)
                Spacer()
                Picker("Sonuç türü", selection: $service.kind) {
                    Text("Tümü").tag(CommandSearchEntry.Kind?.none)
                    ForEach(CommandSearchEntry.Kind.allCases, id: \.self) { kind in Text(kind.localizedTitle).tag(Optional(kind)) }
                }
                .labelsHidden().fixedSize()
                .accessibilityLabel("Sonuç türü")
                    .pocketMenuPicker()
            }
            .padding(.horizontal, PocketSpacing.l).padding(.vertical, PocketSpacing.s)
            if let message = service.message {
                Text(verbatim: message).font(.callout).glassLegibleSecondary()
                    .padding(.horizontal, PocketSpacing.l).textSelection(.enabled)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(service.results) { row in
                            resultRow(row).id(row.id)
                        }
                        if service.results.isEmpty, !service.loading {
                            ContentUnavailableView {
                                Label("Sonuç bulunamadı", systemImage: "magnifyingglass")
                            } description: {
                                Text("Başka bir sözcük dene veya sonuç türünü Tümü yap.")
                            } actions: {
                                Button("Aramayı Temizle") { service.query = ""; service.kind = nil; focusRequest += 1 }
                            }
                            .padding(.top, PocketSpacing.l)
                        }
                    }
                    .padding(.horizontal, PocketSpacing.s).padding(.bottom, PocketSpacing.s)
                }
                .onChange(of: service.selectedID) { _, id in if let id { proxy.scrollTo(id, anchor: .center) } }
            }
            Divider()
            HStack {
                Text(Self.keyHint(for: service.selectedRow?.target, pastesPlainText: service.selectedRow?.pastesPlainText ?? false)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: PocketSpacing.m)
                Text("\(service.results.count) sonuç")
            }
            .font(.caption).glassLegibleSecondary().padding(PocketSpacing.m)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A floating panel over other apps: Liquid Glass, not a material. No clip: the results scroll inside the
        // header and footer, and a clip over scrolling content renders it offscreen.
        .adaptiveGlass(.regular, in: RoundedRectangle(cornerRadius: LiquidGlass.panelRadius, style: .continuous))
    }

    /// The keys that do something on the selected row.
    static func keyHint(for target: CommandBarService.Entry.Target?, pastesPlainText: Bool) -> LocalizedStringKey {
        switch target {
        case .clipboard where !pastesPlainText: "↩ yapıştır · ⌘1–9 hızlı seç · esc kapat"
        case .clipboard: "↩ yapıştır · ⌥↩ düz metin · ⌘1–9 hızlı seç · esc kapat"
        case .application: "↩ aç · ⌘↩ Finder’da göster · ⌘1–9 hızlı seç · esc kapat"
        case nil: "esc kapat"
        default: "↑↓ gezin · ↩ çalıştır · ⌘1–9 hızlı seç · esc kapat"
        }
    }

    private func resultRow(_ row: CommandBarService.Entry) -> some View {
        HStack(spacing: 0) {
            Button { service.execute(row) } label: {
                HStack(spacing: PocketSpacing.m) {
                    Image(systemName: row.symbol).font(.title3).frame(width: 28).foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: row.search.title).font(.body).lineLimit(1)
                        Text(verbatim: row.search.subtitle).font(.caption).glassLegibleSecondary().lineLimit(1)
                    }
                    Spacer(minLength: PocketSpacing.s)
                    Text(row.search.kind.localizedTitle).font(.caption).glassLegibleSecondary()
                }
                .padding(.vertical, PocketSpacing.s).padding(.horizontal, PocketSpacing.m)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: row.spokenTitle ?? row.search.title))
            .accessibilityHint(Text(verbatim: row.search.subtitle))
            .accessibilityAddTraits(service.selectedID == row.id ? .isSelected : [])
            .help(row.search.title + "\n" + row.search.subtitle)
            if row.canRemember {
                Button { service.togglePin(row) } label: {
                    Image(systemName: service.pinned.contains(row.id) ? "pin.fill" : "pin")
                }
                .buttonStyle(.borderless).padding(.trailing, PocketSpacing.m)
                .accessibilityLabel(service.pinned.contains(row.id) ? Text("“\(row.search.title)” sabitlemesini kaldır") : Text("“\(row.search.title)” komutunu sabitle"))
            }
        }
        .background(service.selectedID == row.id ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: PocketRadius.small))
    }
}

extension CommandSearchEntry.Kind {
    var localizedTitle: String {
        switch self {
        case .tool: String(localized: "Araçlar")
        case .action: String(localized: "İşlemler")
        case .application: String(localized: "Uygulamalar")
        case .window: String(localized: "Pencereler")
        case .clipboard: String(localized: "Pano")
        case .setting: String(localized: "Ayarlar")
        }
    }
}

struct CommandBarSettingsView: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [shortcutItem, searchesApplications, searchesWindows, searchesClipboard]
    private static let shortcutItem = SettingsSearchItem("commandBar.shortcut", section: "Kısayol ve kullanım", title: "Global kısayol",
                                                         keywords: "shortcut hotkey")
    private static let searchesApplications = SettingsSearchItem("commandBar.applications", section: "Arama kaynakları",
                                                                 title: "Uygulamaları ara", keywords: "apps")
    private static let searchesWindows = SettingsSearchItem("commandBar.windows", section: "Arama kaynakları",
                                                            title: "Açık pencereleri ara", keywords: "windows")
    private static let searchesClipboard = SettingsSearchItem("commandBar.clipboard", section: "Arama kaynakları",
                                                              title: "Pano geçmişini ara", keywords: "clipboard history")

    @ObservedObject private var service = CommandBarService.shared
    @AppStorage("MacPocket.commandBar.applications") private var applications = true
    @AppStorage("MacPocket.commandBar.windows") private var windows = true
    @AppStorage("MacPocket.commandBar.clipboard") private var clipboard = true

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Komut Çubuğu", subtitle: "Araçlarını, uygulamalarını ve pencerelerini tek aramadan aç; pano geçmişini kullan.", icon: "command") {
                Button("Komut Çubuğu’nu Aç") { service.show() }
            }
            Form {
                Section {
                    LabeledContent(Self.shortcutItem.title) {
                        KeyComboRecorder(combo: $service.shortcut, allowsClearing: true, recording: { service.recordingShortcut = $0 })
                    }
                    .settingsSearchAnchor(Self.shortcutItem)
                    if service.shortcut != nil, !service.shortcutRegistered {
                        Text("Kısayol kaydedilemedi. Başka bir uygulama kullanıyor olabilir; farklı bir kısayol seç.")
                            .foregroundStyle(.secondary)
                    }
                    Text("Parlaklık 40 veya uyanık tut 30 dk yazarak doğrudan komut çalıştırabilirsin. Parlaklık, imlecin bulunduğu harici ekrana uygulanır.")
                        .foregroundStyle(.secondary)
                    Text("1920*1080, %17 of 2450, 12,5 km kaç mil veya 3,2 GB in MiB yazınca sonuç ilk satırda görünür; ↩ sonucu kopyalar.")
                        .foregroundStyle(.secondary)
                    Text("⌘1–⌘9 listedeki sonucu çalıştırır. Pano öğesinde ⌥↩ düz metin yapıştırır, uygulamada ⌘↩ onu Finder’da gösterir.")
                        .foregroundStyle(.secondary)
                } header: { Text("Kısayol ve kullanım") }
                Section {
                    Toggle(Self.searchesApplications.title, isOn: $applications)
                        .settingsSearchAnchor(Self.searchesApplications)
                    Toggle(Self.searchesWindows.title, isOn: $windows)
                        .settingsSearchAnchor(Self.searchesWindows)
                    Toggle(Self.searchesClipboard.title, isOn: $clipboard)
                        .settingsSearchAnchor(Self.searchesClipboard)
                    Text("Pano geçmişi yalnız modülü açıksa görünür. Arama içeriği kaydedilmez; son kullanılan komutların kimlikleri ve sabitlenenler bu Mac’te tutulur.")
                        .foregroundStyle(.secondary)
                    Button("Son Kullanılanları Temizle") { service.clearRecent() }
                } header: { Text("Arama kaynakları") }
            }
            .pocketFormPage()
            // Sits on the page backdrop like the rest of the window, not on an opaque sheet.
            .scrollContentBackground(.hidden)
        }
        .pocketPage()
    }
}

private struct CommandSearchInput: NSViewRepresentable {
    @Binding var text: String
    var focusRequest: Int

    func makeCoordinator() -> Coordinator { Coordinator(text: $text, focusRequest: focusRequest) }

    func makeNSView(context: Context) -> SearchField {
        let field = SearchField()
        field.delegate = context.coordinator
        field.isEditable = true
        field.isSelectable = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.font = NSFont.preferredFont(forTextStyle: .title3)
        field.placeholderString = String(localized: "Araç, uygulama, pencere veya pano öğesi ara…")
        field.setAccessibilityLabel(String(localized: "Komut ara"))
        field.setAccessibilityIdentifier("command.search")
        return field
    }

    func updateNSView(_ field: SearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = text
        }
        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            field.requestFocus()
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var focusRequest: Int
        init(text: Binding<String>, focusRequest: Int) { self.text = text; self.focusRequest = focusRequest }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            text.wrappedValue = field.stringValue
        }
    }

    final class SearchField: NSTextField {
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); requestFocus() }
        func requestFocus() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, window.isVisible else { return }
                window.initialFirstResponder = self
                window.makeFirstResponder(self)
            }
        }
    }
}
