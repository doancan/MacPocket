import MacPocketUI
import SwiftUI

/// Theme gallery with the preview above it, then colours, transparency and cursor.
struct GhosttyThemeSection: View {
    enum Target: String, CaseIterable, Identifiable {
        case both, light, dark
        var id: String { rawValue }
    }

    enum Shade: String, CaseIterable, Identifiable {
        case all, dark, light
        var id: String { rawValue }
    }

    let model: GhosttyConfigModel
    @State private var search = ""
    @State private var target = Target.both
    @State private var shade = Shade.all

    private var shown: [GhosttyTheme] {
        let found = model.themes.filter {
            (shade == .all || $0.isDark == (shade == .dark)) && (search.isEmpty || $0.name.localizedStandardContains(search))
        }
        // The file's own theme leads, so it is in sight among hundreds; it stays put while others are tried.
        let saved = GhosttyThemeChoice(GhosttyConfigDocument(text: model.file?.text ?? "").value("theme")), names = [saved.light, saved.dark]
        return found.filter { names.contains($0.name) } + found.filter { !names.contains($0.name) }
    }

    var body: some View {
        GhosttyPage {
            if target == .both && !model.themeChoice.followsAppearance {
                GhosttyPreview(model: model, dark: true)
            } else {
                HStack(alignment: .top, spacing: PocketSpacing.m) {
                    ForEach([false, true], id: \.self) { dark in
                        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                            Text(dark ? "Koyu görünüm" : "Açık görünüm").font(.caption).foregroundStyle(.secondary)
                            GhosttyPreview(model: model, dark: dark)
                        }
                    }
                }
            }
            gallery
            GhosttySettingsCard(model: model, group: .colors)
            GhosttySettingsCard(model: model, group: .transparency)
            GhosttySettingsCard(model: model, group: .cursor)
        }
        .onAppear { if model.themeChoice.followsAppearance { target = .dark } }
    }

    private var gallery: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            let shown = shown
            PocketSectionHeader("Temalar", icon: "swatchpalette") { Text("\(shown.count) tema").monospacedDigit() }
            HStack(spacing: PocketSpacing.m) {
                PocketSearchField("Tema ara", text: $search).frame(maxWidth: 240)
                Picker("Göster", selection: $shade) {
                    Text("Tümü").tag(Shade.all)
                    Text("Koyu").tag(Shade.dark)
                    Text("Açık renkli").tag(Shade.light)
                }
                .fixedSize()
                Picker("Şunun için seç", selection: $target) {
                    Text("Her zaman").tag(Target.both)
                    Text("Açık görünüm").tag(Target.light)
                    Text("Koyu görünüm").tag(Target.dark)
                }
                .fixedSize()
                Spacer(minLength: 0)
                Button("Temayı Kaldır") { model.setTheme(GhosttyThemeChoice(nil)) }
                    .disabled(!model.canEdit || model.value("theme") == nil)
            }
            if shown.isEmpty {
                Text("Aramana uyan tema yok.").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: PocketSpacing.s)], spacing: PocketSpacing.s) {
                        ForEach(shown) { tile($0) }
                    }
                    .padding(PocketSpacing.xxs)
                }
                .frame(height: 330)
            }
        }
        .pocketCard()
    }

    private func isSelected(_ theme: GhosttyTheme) -> Bool {
        let choice = model.themeChoice
        return switch target {
        case .both: choice.light == theme.name && choice.dark == theme.name
        case .light: choice.light == theme.name
        case .dark: choice.dark == theme.name
        }
    }

    private func tile(_ theme: GhosttyTheme) -> some View {
        let selected = isSelected(theme)
        return Button { select(theme.name) } label: {
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                GhosttyThemeSwatch(theme: theme)
                HStack(spacing: PocketSpacing.xs) {
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(PocketTheme.accent) }
                    Text(verbatim: theme.name).font(.caption).lineLimit(1).truncationMode(.tail)
                    if theme.isCustom { Text("Kendi teman").font(.caption2).foregroundStyle(.secondary) }
                }
            }
            .padding(PocketSpacing.xs)
            .overlay {
                RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous)
                    .strokeBorder(selected ? PocketTheme.accent : .clear, lineWidth: 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.canEdit)
        .help(theme.name)
        .accessibilityLabel(Text(verbatim: theme.name))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func select(_ name: String) {
        var choice = model.themeChoice
        if target != .dark { choice.light = name }
        if target != .light { choice.dark = name }
        // The other appearance needs a theme of its own before the first pair can be written.
        if choice.light.isEmpty { choice.light = name }
        if choice.dark.isEmpty { choice.dark = name }
        model.setTheme(choice)
    }
}

struct GhosttyFontSection: View {
    let model: GhosttyConfigModel
    @State private var search = ""
    @State private var showsAll = false

    private var shown: [GhosttyFontFamily] {
        model.fonts.filter { ($0.isMonospaced || showsAll) && (search.isEmpty || $0.name.localizedStandardContains(search)) }
    }

    var body: some View {
        GhosttyPage {
            GhosttyPreview(model: model, dark: true)
            families
            GhosttySettingsCard(model: model, group: .fontShape) {
                Toggle(isOn: Binding(get: { model.hasLigatures }, set: { model.setLigatures($0) })) {
                    VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                        Text("Bitişik harfler (ligatür)")
                        Text("!= ve => gibi işaretleri tek simge gösterir; yazı tipi destekliyorsa çalışır. Önizlemede görünmez.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .pocketSwitchRow()
                .disabled(!model.canEdit)
                Divider()
            }
            GhosttySettingsCard(model: model, group: .fontSpacing)
        }
    }

    private var families: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Yazı tipi", icon: "textformat")
            HStack(spacing: PocketSpacing.m) {
                PocketSearchField("Yazı tipi ara", text: $search).frame(maxWidth: 240)
                Toggle("Orantılı yazı tiplerini de göster", isOn: $showsAll).toggleStyle(.checkbox)
                Spacer(minLength: 0)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if search.isEmpty { row(nil) }
                    ForEach(shown) { row($0.name) }
                }
            }
            .frame(height: 260)
            if shown.isEmpty { Text("Aramana uyan yazı tipi yok.").foregroundStyle(.secondary) }
        }
        .pocketCard()
    }

    private func row(_ name: String?) -> some View {
        let selected = model.fontFamily?.lowercased() == name?.lowercased()
        return Button { model.setFont(name) } label: {
            HStack(spacing: PocketSpacing.m) {
                Image(systemName: "checkmark").opacity(selected ? 1 : 0).foregroundStyle(PocketTheme.accent)
                if let name { Text(verbatim: name) } else { Text("Ghostty’nin yazı tipi (JetBrains Mono)") }
                Spacer(minLength: PocketSpacing.m)
                Text(verbatim: "fn main() { 0O 1lI }")
                    .font(name.map { .custom($0, size: 13) } ?? .system(size: 13, design: .monospaced))
                    .foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.vertical, PocketSpacing.s)
            .padding(.horizontal, PocketSpacing.s)
            .background(selected ? PocketTheme.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.canEdit)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
