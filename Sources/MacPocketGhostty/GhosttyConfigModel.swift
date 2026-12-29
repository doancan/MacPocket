import AppKit
import MacPocketCore
import MacPocketUI
import Observation

/// State of Geliştirici › Ghostty: the opened file, the draft being edited and what Ghostty says about it. Nothing is
/// written until Save. It lives as long as the app, so leaving the page does not lose a draft.
@MainActor
@Observable
package final class GhosttyConfigModel {
    package enum Phase: Equatable {
        case idle, loading, loaded, notInstalled
        case failed(String)
    }

    package enum Section: String, CaseIterable, Identifiable {
        case overview, theme, font, behavior, keybinds, everything, file
        package var id: String { rawValue }
    }

    package struct Notice: Equatable {
        package let text: String
        package let tone: PocketTone
        let id = UUID()
    }

    /// The setting a run of small changes (a slider drag) belongs to: one undo step for all of them.
    private struct Edit { var key: String; var date: Date }

    package private(set) var phase = Phase.idle
    package var section = Section.overview
    package private(set) var installation: GhosttyInstallation?
    package private(set) var files: [GhosttyConfigFile] = []
    package private(set) var file: GhosttyConfigFile?
    package private(set) var draft = GhosttyConfigDocument()
    /// Every file as Ghostty adds them up, with the draft in place of the opened one.
    package private(set) var merged = GhosttyConfigDocument()
    package private(set) var findings: [GhosttyFinding] = []
    package private(set) var options: [GhosttyOption] = []
    package private(set) var actions: [GhosttyAction] = []
    package private(set) var defaultKeybinds: [GhosttyKeybind] = []
    package private(set) var themes: [GhosttyTheme] = []
    package private(set) var fonts: [GhosttyFontFamily] = []
    package private(set) var backups: [GhosttyBackup] = []
    package private(set) var isSaving = false
    package var notice: Notice?
    /// What Ghostty refused in the last save attempt.
    package private(set) var saveErrors: [GhosttyDiagnostic] = []
    /// Another program changed the file while a draft was open.
    package var hasConflict = false

    private var diagnostics: [GhosttyDiagnostic] = []
    private var undoStack: [GhosttyConfigDocument] = []
    private var redoStack: [GhosttyConfigDocument] = []
    private var lastEdit: Edit?
    private let store: GhosttyConfigStore
    private let controller: any GhosttyControlling

    package init(store: GhosttyConfigStore = .live, controller: any GhosttyControlling = LiveGhosttyController()) {
        self.store = store
        self.controller = controller
    }

    // MARK: Loading

    /// On opening the page: an unsaved draft stays as it is, otherwise the files are read again.
    package func loadIfNeeded() async {
        if phase == .loaded, isDirty || isSaving { return }
        await load()
    }

    package func load() async {
        guard phase != .loading, !isSaving else { return }
        if installation == nil, phase != .notInstalled { phase = .loading }
        guard let installation = await controller.installation() else {
            self.installation = nil
            phase = .notInstalled
            return
        }
        do {
            if self.installation != installation || options.isEmpty { await readReference(installation) }
            let builtIn = installation.themes, custom = store.customThemes
            themes = await Task.detached(priority: .userInitiated) { GhosttyTheme.load(custom: custom, builtIn: builtIn) }.value
            if fonts.isEmpty { fonts = await controller.fontFamilies() }
            self.installation = installation
            try await openFiles(keeping: file?.url, installation: installation)
            phase = .loaded
        } catch {
            phase = .failed(Self.message(for: error))
        }
    }

    private func readReference(_ installation: GhosttyInstallation) async {
        async let settings = output(["+show-config", "--default", "--docs"], installation)
        async let actionList = output(["+list-actions", "--docs"], installation)
        async let binds = output(["+list-keybinds", "--default"], installation)
        options = GhosttyOption.parse(await settings)
        actions = GhosttyAction.parse(await actionList)
        defaultKeybinds = GhosttyConfigDocument(text: await binds).keybinds
    }

    /// Empty when the command fails: the editor then works without explanations and default shortcuts.
    private func output(_ arguments: [String], _ installation: GhosttyInstallation) async -> String {
        guard let result = try? await controller.run(arguments, of: installation), result.status == 0 else { return "" }
        return result.output
    }

    private func openFiles(keeping url: URL?, installation: GhosttyInstallation) async throws {
        files = try store.files()
        // The last default file wins over the others, so that is the one worth editing.
        let chosen = files.first { $0.url == url } ?? files.last { !$0.isIncluded } ?? store.newFile(for: installation.version)
        await open(chosen, installation: installation)
        backups = store.listBackups()
    }

    private func open(_ file: GhosttyConfigFile, installation: GhosttyInstallation) async {
        self.file = file
        draft = GhosttyConfigDocument(text: file.text)
        undoStack = []
        redoStack = []
        lastEdit = nil
        saveErrors = []
        hasConflict = false
        diagnostics = file.exists ? ((try? await validate(file.url, installation)) ?? []) : []
        refresh()
    }

    package func select(_ file: GhosttyConfigFile) async {
        guard !isDirty, !isSaving, let installation else { return }
        await open(file, installation: installation)
    }

    private func validate(_ url: URL, _ installation: GhosttyInstallation) async throws -> [GhosttyDiagnostic] {
        let result = try await controller.run(["+validate-config", "--config-file=" + url.path], of: installation)
        guard result.status != 0 else { return [] }
        let found = GhosttyDiagnostic.parse(result.output + "\n" + result.errorOutput, path: url.path)
        return found.isEmpty ? [GhosttyDiagnostic(line: nil, message: String(localized: "Ghostty bu dosyayı kabul etmedi."))] : found
    }

    // MARK: Reading the draft

    package var isDirty: Bool { draft.text != (file?.text ?? "") }
    package var canEdit: Bool { file?.isWritable == true && !isSaving }
    package var optionNames: Set<String> { Set(options.map(\.name)) }

    /// The value in force with the draft saved; nil when Ghostty's default applies.
    package func value(_ key: String) -> String? { merged.value(key) }

    package func value(of setting: GhosttySetting) -> String {
        let value = merged.value(setting.key) ?? setting.standard
        return setting.aliases[value] ?? value
    }

    package func isChanged(_ key: String) -> Bool { draft.values(key) != GhosttyConfigDocument(text: file?.text ?? "").values(key) }

    package func settings(in group: GhosttySetting.Group) -> [GhosttySetting] {
        let known = optionNames
        return GhosttyCatalog.settings(in: group).filter {
            known.isEmpty || GhosttySetting.unlisted.contains($0.key) || known.contains(GhosttyKeyNames.supported($0.key, by: known))
        }
    }

    /// A file applied after the opened one that sets `key` too, so an edit here has no effect.
    package func overridingFile(_ key: String) -> GhosttyConfigFile? {
        filesAfterOpened.last { GhosttyConfigDocument(text: $0.text).contains(key) }
    }

    private var openedIndex: Int? { files.firstIndex { $0.url == file?.url } }
    private var filesAfterOpened: ArraySlice<GhosttyConfigFile> { openedIndex.map { files[($0 + 1)...] } ?? [] }
    private var otherFiles: [GhosttyConfigFile] { files.filter { $0.url != file?.url } }

    package var themeChoice: GhosttyThemeChoice { GhosttyThemeChoice(merged.value("theme")) }

    /// The colours the terminal ends up with in the given appearance.
    package func appliedTheme(dark: Bool) -> GhosttyTheme {
        let name = dark ? themeChoice.dark : themeChoice.light
        return (themes.first { $0.name == name } ?? .standard).overridden(by: merged)
    }

    package var fontFamily: String? { merged.values("font-family").first }

    // MARK: Editing

    package var canUndo: Bool { !undoStack.isEmpty && canEdit }
    package var canRedo: Bool { !redoStack.isEmpty && canEdit }

    /// `key` joins quick repeated changes of one setting into one undo step.
    private func edit(_ key: String? = nil, now: Date = Date(), _ change: (inout GhosttyConfigDocument) -> Void) {
        guard canEdit else { return }
        var copy = draft
        change(&copy)
        guard copy != draft else { return }
        if let key, let lastEdit, lastEdit.key == key, now.timeIntervalSince(lastEdit.date) < 1 {} else {
            undoStack.append(draft)
            if undoStack.count > 200 { undoStack.removeFirst() }
        }
        lastEdit = key.map { Edit(key: $0, date: now) }
        redoStack = []
        draft = copy
        saveErrors = []
        refresh()
    }

    package func undo() {
        guard canUndo, let previous = undoStack.popLast() else { return }
        redoStack.append(draft)
        restore(previous)
    }

    package func redo() {
        guard canRedo, let next = redoStack.popLast() else { return }
        undoStack.append(draft)
        restore(next)
    }

    private func restore(_ document: GhosttyConfigDocument) {
        draft = document
        lastEdit = nil
        saveErrors = []
        refresh()
    }

    /// Choosing the default removes the line, unless another file sets the setting and the default has to be written.
    package func set(_ setting: GhosttySetting, to value: String) {
        let siblings = GhosttyCatalog.settings(in: setting.group).map(\.key)
        set(setting.key, to: value == setting.standard && !isSetElsewhere(setting.key) ? nil : value, near: siblings)
    }

    package func set(_ key: String, to value: String?, near siblings: [String] = []) {
        let name = GhosttyKeyNames.supported(key, by: optionNames)
        edit(key) { $0.set(name, to: value, near: siblings) }
    }

    package func setValues(_ key: String, to values: [String]) { edit(key) { $0.setValues(key, to: values) } }
    package func reset(_ key: String) { edit { $0.remove(key) } }

    private func isSetElsewhere(_ key: String) -> Bool { otherFiles.contains { GhosttyConfigDocument(text: $0.text).value(key) != nil } }

    package func setTheme(_ choice: GhosttyThemeChoice) { set("theme", to: choice.value) }

    /// The first family is the terminal's font; the ones after it are kept as fallbacks for missing characters.
    package func setFont(_ family: String?) {
        let rest = draft.values("font-family").dropFirst()
        setValues("font-family", to: (family.map { [$0] } ?? []) + (family == nil ? [] : rest))
    }

    package var hasLigatures: Bool { !merged.values("font-feature").contains { $0.contains("-calt") } }

    package func setLigatures(_ on: Bool) {
        let kept = draft.values("font-feature").filter { !["-calt", "-liga", "-dlig"].contains($0) }
        setValues("font-feature", to: on ? kept : kept + ["-calt", "-liga", "-dlig"])
    }

    package func apply(_ preset: GhosttyPreset) {
        let known = optionNames, themeNames = Set(themes.map(\.name))
        let settings = Dictionary(uniqueKeysWithValues: GhosttyCatalog.all.map { ($0.key, $0) })
        edit { document in
            for (key, value) in preset.values {
                let name = GhosttyKeyNames.supported(key, by: known)
                guard known.isEmpty || known.contains(name) else { continue }
                if key == "theme" {
                    let choice = GhosttyThemeChoice(value)
                    guard themeNames.contains(choice.light), themeNames.contains(choice.dark) else { continue }
                }
                document.set(name, to: value, near: settings[key].map { GhosttyCatalog.settings(in: $0.group).map(\.key) } ?? [])
            }
        }
    }

    package func fix(_ finding: GhosttyFinding) { edit { GhosttyAdvisor.fix(finding, in: &$0, options: optionNames) } }

    package func fixAll() {
        for finding in findings where finding.isFixable && !finding.isSuggestion { fix(finding) }
    }

    package func save(_ bind: GhosttyKeybind, replacing old: GhosttyKeybind?) { edit { $0.setKeybind(bind, replacing: old) } }
    package func remove(_ bind: GhosttyKeybind) { edit { $0.removeKeybind(bind) } }
    package func replaceText(_ text: String) { edit("text") { $0 = GhosttyConfigDocument(text: text) } }

    package func restore(_ backup: GhosttyBackup) {
        guard let text = store.text(of: backup) else {
            notice = Notice(text: String(localized: "Yedek okunamadı."), tone: .warning)
            return
        }
        replaceText(text)
        lastEdit = nil
        notice = Notice(text: String(localized: "Yedek taslağa alındı. Uygulamak için kaydet."), tone: .success)
    }

    package func discard() {
        edit { $0 = GhosttyConfigDocument(text: file?.text ?? "") }
        hasConflict = false
    }

    private func refresh() {
        let before = openedIndex.map { files[..<$0] } ?? files[...]
        merged = GhosttyConfigDocument(text: (before.map(\.text) + [draft.text] + filesAfterOpened.map(\.text)).joined(separator: "\n"))
        let original = GhosttyConfigDocument(text: file?.text ?? "").lines
        // What Ghostty said is about the saved file: a complaint stays while its line is still in the draft.
        let current = diagnostics.compactMap { item -> GhosttyDiagnostic? in
            guard let line = item.line, original.indices.contains(line - 1) else { return isDirty ? nil : item }
            return draft.lines.firstIndex(of: original[line - 1]).map { GhosttyDiagnostic(line: $0 + 1, message: item.message) }
        }
        findings = GhosttyAdvisor.findings(in: draft, context: .init(
            options: optionNames, themes: Set(themes.map(\.name)), fonts: Set(fonts.map { $0.name.lowercased() }), diagnostics: current))
    }

    // MARK: Changes

    package struct Change: Equatable, Identifiable {
        package enum Kind { case added, removed }
        package let kind: Kind
        package let text: String
        package let id: Int
    }

    package var changes: [Change] {
        let old = (file?.text ?? "").components(separatedBy: "\n"), new = draft.lines
        let steps = new.difference(from: old).map { step -> (position: Int, order: Int, kind: Change.Kind, text: String) in
            switch step {
            case .remove(let offset, let text, _): (offset, 0, .removed, text)
            case .insert(let offset, let text, _): (offset, 1, .added, text)
            }
        }
        return steps.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { ($0.position, $0.order) < ($1.position, $1.order) }
            .enumerated().map { Change(kind: $1.kind, text: $1.text, id: $0) }
    }

    // MARK: Saving

    /// Ghostty checks the new text first; one with errors the old file did not have is not written. The old file is
    /// backed up, replaced in one step, and a running Ghostty reloads.
    package func save(overwritingConflict: Bool = false) async {
        guard isDirty, canEdit, let file, let installation else { return }
        isSaving = true
        defer { isSaving = false }
        notice = nil
        saveErrors = []
        let text = draft.text
        let restart = changedTitles(.restart)
        do {
            let staged = try store.stage(text, for: file)
            do {
                let known = Set(diagnostics.map(\.message))
                let new = try await validate(staged, installation).filter { !known.contains($0.message) }
                guard new.isEmpty else {
                    store.discard(staged)
                    saveErrors = new
                    return
                }
                var target = file
                if overwritingConflict, let current = try store.files().first(where: { $0.url == file.url }) { target = current }
                try store.commit(staged, to: target)
            } catch {
                store.discard(staged)
                throw error
            }
            hasConflict = false
            try await openFiles(keeping: file.url, installation: installation)
            notice = savedNotice(await controller.reload(installation), restart: restart)
        } catch GhosttyStoreError.changedOnDisk {
            hasConflict = true
        } catch {
            notice = Notice(text: Self.message(for: error), tone: .warning)
        }
    }

    private func changedTitles(_ effect: GhosttySetting.Effect) -> [String] {
        GhosttyCatalog.all.filter { $0.effect == effect && isChanged($0.key) }.map(\.title)
    }

    private func savedNotice(_ reload: GhosttyReload, restart: [String]) -> Notice {
        let list = restart.formatted(.list(type: .and).locale(AppLocale.current))
        return switch reload {
        case .notRunning: Notice(text: String(localized: "Kaydedildi. Ghostty açılınca geçerli olur."), tone: .success)
        case .reloaded where !restart.isEmpty:
            Notice(text: String(localized: "Kaydedildi ve uygulandı. Şunlar için Ghostty’yi yeniden başlat: \(list)"), tone: .accent)
        case .reloaded: Notice(text: String(localized: "Kaydedildi ve açık Ghostty’ye uygulandı."), tone: .success)
        case .manual: Notice(text: String(localized: "Kaydedildi. Uygulamak için Ghostty’de ⇧⌘, kısayoluna bas ya da onu yeniden başlat."), tone: .accent)
        }
    }

    private static func message(for error: any Error) -> String {
        switch error {
        case GhosttyStoreError.notUTF8: String(localized: "Config dosyası UTF-8 değil; MacPocket onu bozmamak için açmadı.")
        case GhosttyStoreError.notWritable: String(localized: "Bu dosya salt okunur.")
        case GhosttyStoreError.changedOnDisk: String(localized: "Dosya başka bir programda değişti.")
        case GhosttyStoreError.failed(let detail): String(localized: "Dosya işlemi başarısız: \(detail)")
        default: String(localized: "Ghostty config’i denetleyemedi, bu yüzden kaydedilmedi: \(error.localizedDescription)")
        }
    }

    // MARK: Elsewhere

    package func revealFile() {
        guard let file, file.exists else { return }
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }

    package func openInEditor() {
        guard let file, file.exists else { return }
        let editor = URL(filePath: "/System/Applications/TextEdit.app")
        NSWorkspace.shared.open([file.url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
    }

    package func openGhostty() {
        guard let installation else { return }
        NSWorkspace.shared.openApplication(at: installation.app, configuration: NSWorkspace.OpenConfiguration())
    }
}
