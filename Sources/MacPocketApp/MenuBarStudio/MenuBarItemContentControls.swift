import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

// MARK: - Parts

/// The icon, label and value switches of one item, as three toggle buttons. Until one is touched the item follows
/// its style; "Stile Göre" goes back to that. The last part of an item without a graphic can't be switched off.
/// A level style's graphic is the item's icon (ADR 0029), so those styles offer only the label and the value.
struct ItemPartsPicker: View {
    @Binding var settings: MenuBarModuleSettings

    var body: some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text("Gösterilenler")
                Text(settings.followsStyleParts ? "Görünüm stiline göre" : "Bu öğe için seçildi")
                    .font(.callout).foregroundStyle(.secondary)
                if settings.style.drawsLevel {
                    Text("Grafik, öğenin simgesidir.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: PocketSpacing.s)
            if !settings.followsStyleParts {
                Button("Stile Göre") { settings.followStyleParts() }
                    .controlSize(.small)
                    .help(Text("Simge, etiket ve değeri yeniden görünüm stili belirler."))
            }
            HStack(spacing: PocketSpacing.xs) {
                if !settings.style.drawsLevel {
                    part("Simge", systemImage: "star.square", \.iconShown)
                }
                part("Etiket", systemImage: "textformat", \.labelShown)
                part("Değer", systemImage: "number", \.valueShown)
            }
            .fixedSize()
        }
    }

    private func part(_ title: LocalizedStringKey, systemImage: String, _ key: WritableKeyPath<MenuBarModuleSettings, Bool>) -> some View {
        let isOn = settings[keyPath: key]
        let parts = settings.effectiveParts
        let onCount = [parts.icon, parts.label, parts.value].filter { $0 }.count
        let isLast = isOn && onCount == 1 && !settings.style.drawsLevel
        return Toggle(isOn: $settings[dynamicMember: key]) {
            Label(title, systemImage: systemImage)
        }
        .toggleStyle(PartChipToggleStyle())
        .disabled(isLast)
        .help(isLast ? Text("Öğe boş kalmasın diye son parça kapatılamaz.") : Text(title))
    }
}

/// A part switch as a chip: filled with the accent and checked while on, outlined while off, so the state reads
/// without relying on color alone.
private struct PartChipToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: PocketSpacing.xs) {
                Image(systemName: configuration.isOn ? "checkmark" : "circle.dashed")
                    .font(.caption.weight(.semibold))
                    .frame(width: 12)
                    .accessibilityHidden(true)
                configuration.label.labelStyle(.titleOnly)
            }
            .padding(.horizontal, PocketSpacing.s)
            .frame(height: 24)
            .foregroundStyle(configuration.isOn ? Color.primary : Color.secondary)
            .background {
                Capsule().fill(configuration.isOn ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.04))
            }
            .overlay {
                Capsule().strokeBorder(configuration.isOn ? Color.accentColor : PocketTheme.line, lineWidth: configuration.isOn ? 1.5 : 1)
            }
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.75)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(configuration.isOn ? "Açık" : "Kapalı"))
        .accessibilityAddTraits(configuration.isOn ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Label

/// The item's own short label. Empty keeps the module's label, shown as the placeholder.
struct ItemLabelField: View {
    @Binding var label: String
    let placeholder: String
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text("Etiket metni")
                Text("En fazla \(MenuBarModuleSettings.maximumLabelLength) karakter; boş bırakınca modülün etiketi kullanılır.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: PocketSpacing.s)
            TextField("Etiket metni", text: $draft, prompt: Text(verbatim: placeholder))
                .textFieldStyle(.roundedBorder)
                .frame(width: 96)
                .focused($focused)
                .onChange(of: draft) { _, typed in
                    let limited = String(typed.prefix(MenuBarModuleSettings.maximumLabelLength))
                    if limited != typed { draft = limited; return }
                    let clean = MenuBarModuleSettings.sanitizedLabel(limited)
                    if clean != label { label = clean }
                }
                .onSubmit { draft = label }
            if !label.isEmpty {
                Button("Modülün Etiketi", systemImage: "arrow.uturn.backward") { label = ""; draft = "" }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help(Text("Modülün etiketine dön"))
            }
        }
        .onAppear { draft = label }
        .onChange(of: label) { _, stored in
            // Reset, import or another window changed it: follow unless the field is being typed in.
            if !focused, MenuBarModuleSettings.sanitizedLabel(draft) != stored { draft = stored }
        }
    }
}

// MARK: - Symbol

/// The item's icon: a button showing the current symbol that opens the symbol picker.
struct ItemSymbolButton: View {
    @Binding var symbol: String
    let module: MenuBarModule
    /// The symbol drawn while no custom one is chosen.
    let moduleSymbol: String
    @State private var picking = false

    private var shown: String {
        symbol.isEmpty ? moduleSymbol : (MenuBarRenderer.existingSymbol(symbol) ?? moduleSymbol)
    }

    var body: some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text("Simge")
                Group {
                    if symbol.isEmpty {
                        Text("Modülün simgesi; duruma göre değişebilir.")
                    } else if MenuBarRenderer.existingSymbol(symbol) == nil {
                        Text("“\(symbol)” bu macOS’ta yok; modülün simgesi çiziliyor.")
                    } else {
                        Text(verbatim: symbol)
                    }
                }
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: PocketSpacing.s)
            Button { picking.toggle() } label: {
                HStack(spacing: PocketSpacing.xs) {
                    Image(systemName: shown).frame(width: 20)
                    Text("Seç…")
                }
            }
            .accessibilityLabel(Text("Simge seç"))
            .accessibilityValue(Text(verbatim: shown))
            .popover(isPresented: $picking, arrowEdge: .bottom) {
                SymbolPicker(selection: $symbol, module: module, moduleSymbol: moduleSymbol) { picking = false }
            }
            if !symbol.isEmpty {
                Button("Modülün Simgesi", systemImage: "arrow.uturn.backward") { symbol = "" }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help(Text("Modülün simgesine dön"))
            }
        }
    }
}

/// A dense, searchable grid of symbols: suggestions for the module first, then categories. Arrow keys move
/// through the grid, Return picks; a typed name that exists in SF Symbols can be used as well.
struct SymbolPicker: View {
    @Binding var selection: String
    let module: MenuBarModule
    let moduleSymbol: String
    let close: () -> Void
    @State private var query = ""
    /// Position in `flat` of the keyboard highlight: a suggested symbol is also listed in its category, so the
    /// position, not the name, says which cell it is.
    @State private var highlighted: Int?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case search, grid }
    private static let columns = 10
    private static let cell: CGFloat = 28

    private struct Section: Identifiable {
        let id: String
        let title: String
        let symbols: [String]
        /// Position of the first symbol in `flat`.
        var offset = 0
    }

    private var sections: [Section] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var result: [Section] = []
        let suggested = MenuBarSymbolCatalog.matching(needle, in: MenuBarSymbolCatalog.suggestions(for: module))
        if !suggested.isEmpty { result.append(Section(id: "suggested", title: String(localized: "Bu modül için"), symbols: suggested)) }
        for category in MenuBarSymbolCatalog.Category.allCases {
            let symbols = MenuBarSymbolCatalog.search(needle, in: category)
            if !symbols.isEmpty { result.append(Section(id: category.id, title: category.title, symbols: symbols)) }
        }
        var offset = 0
        for index in result.indices {
            result[index].offset = offset
            offset += result[index].symbols.count
        }
        return result
    }

    /// Every shown symbol in reading order, for keyboard movement.
    private var flat: [String] { sections.flatMap(\.symbols) }

    /// A typed name that is a real symbol but not in the lists.
    private var typedSymbol: String? {
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard MenuBarPreferences.isValidSymbolName(name), !MenuBarSymbolCatalog.all.contains(name),
              MenuBarRenderer.existingSymbol(name) != nil else { return nil }
        return name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            TextField("Simge ara", text: $query, prompt: Text("Ara ya da SF Symbol adı yaz"))
                .textFieldStyle(.roundedBorder)
                .focused($focus, equals: .search)
                // An empty search picks nothing: choosing the module's own symbol would freeze its state symbol.
                .onSubmit {
                    guard !query.trimmingCharacters(in: .whitespaces).isEmpty, let name = typedSymbol ?? flat.first else { return }
                    pick(name)
                }
                .onKeyPress(.downArrow) {
                    if highlighted == nil, !flat.isEmpty { highlighted = 0 }
                    focus = .grid
                    return .handled
                }
            if let name = typedSymbol {
                Button { pick(name) } label: {
                    Label { Text("“\(name)” kullan") } icon: { Image(systemName: name) }
                }
                .buttonStyle(.borderless)
            }
            grid
            HStack {
                Button("Modülün Simgesi") { pick("") }
                    .disabled(selection.isEmpty)
                Spacer()
                Text(verbatim: highlightedName ?? (selection.isEmpty ? moduleSymbol : selection))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .controlSize(.small)
        }
        .padding(PocketSpacing.m)
        .frame(width: CGFloat(Self.columns) * Self.cell + CGFloat(Self.columns - 1) * PocketSpacing.xxs + PocketSpacing.m * 2 + 14)
        .onAppear { focus = .search }
    }

    private var grid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if sections.isEmpty {
                    Text("Eşleşen simge yok.").font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 80)
                }
                LazyVStack(alignment: .leading, spacing: PocketSpacing.s) {
                    ForEach(sections) { section in
                        Text(verbatim: section.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.cell), spacing: PocketSpacing.xxs), count: Self.columns),
                                  alignment: .leading, spacing: PocketSpacing.xxs) {
                            ForEach(Array(section.symbols.enumerated()), id: \.element) { index, name in
                                SymbolCell(name: name, selected: name == selection,
                                           highlighted: focus == .grid && highlighted == section.offset + index, side: Self.cell) { pick(name) }
                                    .id(section.offset + index)
                            }
                        }
                    }
                }
                .padding(.trailing, PocketSpacing.xs)
            }
            .frame(height: 300)
            .focusable()
            .focusEffectDisabled()
            .focused($focus, equals: .grid)
            .onMoveCommand { direction in move(direction, proxy: proxy) }
            .onKeyPress(.return) {
                guard let name = highlightedName else { return .ignored }
                pick(name)
                return .handled
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Simgeler"))
        }
    }

    private var highlightedName: String? {
        let symbols = flat
        return highlighted.flatMap { symbols.indices.contains($0) ? symbols[$0] : nil }
    }

    private func move(_ direction: MoveCommandDirection, proxy: ScrollViewProxy) {
        let count = flat.count
        guard count > 0 else { return }
        let current = highlighted ?? -1
        let step: Int = switch direction {
        case .left: -1
        case .right: 1
        case .up: -Self.columns
        case .down: Self.columns
        @unknown default: 0
        }
        if current + step < 0, direction == .up {
            focus = .search
            return
        }
        let next = min(count - 1, max(0, current + step))
        highlighted = next
        proxy.scrollTo(next)
    }

    private func pick(_ name: String) {
        selection = name
        close()
    }
}

private struct SymbolCell: View {
    let name: String
    let selected: Bool
    let highlighted: Bool
    let side: CGFloat
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 14))
                .frame(width: side, height: side)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background {
                    RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous)
                        .fill(selected ? Color.accentColor : Color.primary.opacity(hovering ? 0.10 : 0))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: highlighted ? 2 : 0)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(Text(verbatim: name))
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
