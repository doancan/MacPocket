import MacPocketShared
import MacPocketUI
import SwiftUI

/// Every setting the installed Ghostty has, with its own documentation.
struct GhosttyAllSettings: View {
    let model: GhosttyConfigModel
    @State private var search = ""
    @State private var onlyMine = false
    @State private var opened: String?

    private var shown: [GhosttyOption] {
        model.options.filter {
            !$0.isLinuxOnly && $0.name != "keybind" && (!onlyMine || model.draft.contains($0.name))
                && (search.isEmpty || $0.name.localizedStandardContains(search) || $0.documentation.localizedStandardContains(search))
        }
    }

    var body: some View {
        let shown = shown
        GhosttyPage {
            HStack(spacing: PocketSpacing.m) {
                PocketSearchField("Ayar adı veya açıklama ara", text: $search).frame(maxWidth: 300)
                Toggle("Yalnızca config’imdekiler", isOn: $onlyMine).toggleStyle(.checkbox)
                Spacer(minLength: 0)
                Text("\(shown.count) ayar").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text("Adlar ve açıklamalar kurulu Ghostty’den gelir ve İngilizcedir.").font(.caption).foregroundStyle(.secondary)
            if shown.isEmpty {
                PocketEmptyState(title: "Ayar bulunamadı", systemImage: "magnifyingglass")
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, option in
                        if index > 0 { Divider() }
                        GhosttyOptionRow(model: model, option: option, isOpen: Binding(get: { opened == option.name }, set: { opened = $0 ? option.name : nil }))
                    }
                }
                .pocketCard()
            }
        }
    }
}

private struct GhosttyOptionRow: View {
    let model: GhosttyConfigModel
    let option: GhosttyOption
    @Binding var isOpen: Bool
    @State private var text = ""

    private var values: [String] { model.draft.values(option.name) }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: PocketSpacing.m) {
                    Image(systemName: "chevron.right").rotationEffect(.degrees(isOpen ? 90 : 0)).foregroundStyle(.secondary).font(.caption)
                    Text(verbatim: option.name).font(.body.monospaced())
                    if model.isChanged(option.name) { Circle().fill(PocketTheme.accent).frame(width: 6, height: 6).accessibilityLabel("Kaydedilmedi") }
                    Spacer(minLength: PocketSpacing.m)
                    Text(verbatim: values.isEmpty ? option.defaults.first ?? "–" : values.joined(separator: ", "))
                        .font(.callout.monospaced()).foregroundStyle(values.isEmpty ? .tertiary : .primary).lineLimit(1).truncationMode(.middle)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isOpen ? "Ayrıntıları gizler" : "Ayrıntıları gösterir")
            if isOpen { details }
        }
        .padding(.vertical, PocketSpacing.s)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(alignment: .top, spacing: PocketSpacing.s) {
                TextField(text: $text, prompt: Text(verbatim: option.defaults.first ?? ""), axis: .vertical) { Text(verbatim: option.name) }
                    .labelsHidden().pocketRoundedTextField().font(.body.monospaced()).lineLimit(1...8)
                Button("Uygula") { apply() }.disabled(!model.canEdit || lines == values)
                Button("Varsayılana Dön") { model.reset(option.name) }.disabled(!model.canEdit || !model.draft.contains(option.name))
            }
            if GhosttyAdvisor.repeatable.contains(option.name) {
                Text("Birden çok değer alır: her satıra bir değer yaz.").font(.caption).foregroundStyle(.secondary)
            }
            Text(verbatim: option.documentation).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, PocketSpacing.l)
        .onAppear { text = values.joined(separator: "\n") }
        .onChange(of: values) { _, new in text = new.joined(separator: "\n") }
    }

    private var lines: [String] {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func apply() {
        if GhosttyAdvisor.repeatable.contains(option.name) { model.setValues(option.name, to: lines) }
        else { model.set(option.name, to: lines.joined(separator: " ")) }
    }
}

/// The file itself: which one is edited, its text, and earlier versions.
struct GhosttyFileSection: View {
    let model: GhosttyConfigModel

    var body: some View {
        GhosttyPage {
            files
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                PocketSectionHeader("Metin", icon: "curlybraces")
                let invalid = model.findings.compactMap { finding -> GhosttyDiagnostic? in
                    guard case .invalid(let message) = finding.kind else { return nil }
                    return GhosttyDiagnostic(line: finding.line, message: message)
                }
                ForEach(invalid) { GhosttyDiagnosticText(diagnostic: $0) }
                TextEditor(text: Binding(get: { model.draft.text }, set: { model.replaceText($0) }))
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .padding(PocketSpacing.s)
                    .frame(height: 360)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous).strokeBorder(PocketTheme.line, lineWidth: 1) }
                    .disabled(!model.canEdit)
                    .accessibilityLabel("Config metni")
            }
            .pocketCard()
            backups
        }
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Dosyalar", icon: "folder") {
                Button("Finder’da Göster") { model.revealFile() }.disabled(model.file?.exists != true)
                Button("TextEdit’te Aç") { model.openInEditor() }.disabled(model.file?.exists != true)
            }
            ForEach(model.files.isEmpty ? model.file.map { [$0] } ?? [] : model.files) { file in
                HStack(spacing: PocketSpacing.m) {
                    Image(systemName: file.url == model.file?.url ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(file.url == model.file?.url ? AnyShapeStyle(PocketTheme.accent) : AnyShapeStyle(.secondary)).accessibilityHidden(true)
                    Text(verbatim: (file.url.path as NSString).abbreviatingWithTildeInPath)
                        .font(.callout.monospaced()).lineLimit(1).truncationMode(.middle).help(file.url.path)
                    if file.isIncluded { PocketStatusBadge(text: "Dahil edilen") }
                    if !file.exists { PocketStatusBadge(text: "Kaydedince oluşur") }
                    Spacer(minLength: PocketSpacing.m)
                    if file.url != model.file?.url {
                        Button("Bunu Düzenle") { Task { await model.select(file) } }
                            .disabled(model.isDirty || model.isSaving)
                            .help(model.isDirty ? "Önce taslağı kaydet ya da vazgeç" : "Bu dosyayı düzenle")
                    }
                }
            }
            if model.files.count > 1 {
                Text("Okunma sırasıyla. Aynı ayar için alttaki dosya kazanır.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .pocketCard()
    }

    private var backups: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Yedekler", icon: "clock.arrow.circlepath")
            Text("Her kayıttan önce eski dosya saklanır; son \(GhosttyConfigStore.keptBackups) yedek tutulur.").font(.callout).foregroundStyle(.secondary)
            ForEach(model.backups) { backup in
                HStack {
                    Text(verbatim: backup.date.dayAndTime(date: .abbreviated, time: .standard)).monospacedDigit()
                    Spacer()
                    Button("Taslağa Al") { model.restore(backup) }.disabled(!model.canEdit)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}
