import MacPocketCore
import MacPocketUI
import SwiftUI

/// Settings › Modules: every module by category, with what it does, what it needs and whether it works in the
/// background. A module that is off disappears from the app and stops loading; presets switch many at once and can
/// be undone in one step.
struct PocketModuleSettings: View {
    @ObservedObject private var runtime = PocketModuleRuntime.shared
    @ObservedObject private var navigation = PocketSettingsNavigation.shared
    @State private var search = ""
    @State private var applied: AppliedPreset?
    @State private var highlighted: PocketModule?
    @PocketReduceMotion private var reduceMotion

    /// The last preset applied and the set before it, for the one-step undo.
    private struct AppliedPreset {
        let preset: PocketModulePreset
        let previous: Set<PocketModule>
        let change: PocketModuleChange
        /// The modules on right after it; any other change (a switch flipped by hand) ends the undo.
        let result: Set<PocketModule>
    }

    private var currentPreset: PocketModulePreset? { PocketModulePreset.matching(runtime.available) }

    private func matching(_ category: PocketModuleCategory) -> [PocketModule] {
        guard !search.isEmpty else { return category.modules }
        return category.modules.filter {
            $0.localizedTitle.localizedStandardContains(search) || $0.localizedSummary.localizedStandardContains(search)
                || category.localizedTitle.localizedStandardContains(search)
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                overview
                ForEach(PocketModuleCategory.allCases) { category in
                    let modules = matching(category)
                    if !modules.isEmpty {
                        Section {
                            ForEach(modules) { module in
                                PocketModuleRow(module: module, isOn: Binding(get: { runtime.available.contains(module) },
                                                                              set: { runtime.setAvailable(module, $0) }),
                                                highlighted: highlighted == module)
                                .id(module)
                            }
                        } header: {
                            HStack {
                                Text(category.localizedTitle)
                                Spacer()
                                Text(verbatim: "\(category.modules.filter(runtime.available.contains).count)/\(category.modules.count)")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel(Text("\(category.modules.filter(runtime.available.contains).count) / \(category.modules.count) açık"))
                            }
                        }
                    }
                }
                if PocketModuleCategory.allCases.allSatisfy({ matching($0).isEmpty }) {
                    ContentUnavailableView.search(text: search)
                }
                Section {
                } footer: {
                    Text("Bir modülü açmak, aracın kendi ayarlarında kapattığın seçenekleri açmaz. Ekran ve Gece Modu; parlaklık, gece rengi ve ekran ayarlarını birlikte yönetir.")
                }
            }
            .formStyle(.grouped)
            .onChange(of: runtime.available) { _, available in
                if let applied, applied.result != available { self.applied = nil }
            }
            .onChange(of: navigation.highlightedModule, initial: true) { _, module in
                guard let module else { return }
                navigation.highlightedModule = nil
                show(module, proxy: proxy)
            }
        }
    }

    // MARK: Overview

    private var overview: some View {
        Section {
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                Text("\(runtime.available.count) / \(PocketModule.allCases.count) modül açık")
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                Text("Kapalı bir modül uygulamanın her yerinden kalkar ve yüklenmez; kısayolları ve arka plan işleri durur. Ayarların ve geçmişin korunur.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Picker("Hazır ayar", selection: Binding(get: { currentPreset }, set: { $0.map(apply) })) {
                ForEach(PocketModulePreset.allCases) { Text($0.localizedTitle).tag(Optional($0)) }
                if currentPreset == nil { Text("Özel").tag(PocketModulePreset?.none) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("modules.preset")
            Text(currentPreset?.localizedSummary ?? String(localized: "Senin seçtiğin modüller; bir hazır ayar seçersen ona geçer."))
                .font(.callout)
                .foregroundStyle(.secondary)
            if let applied {
                appliedSummary(applied)
            }
            if let message = runtime.message {
                Label(message, systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("modules.message")
                    // The services do not announce when their work ends; while the message is up, look every couple
                    // of seconds (a few property reads) and take it down once the module could be turned off.
                    .task {
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .seconds(2))
                            runtime.clearFinishedRefusal()
                        }
                    }
            }
            HStack(spacing: PocketSpacing.s) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Modül ara", text: $search, prompt: Text("Modül ara…"))
                    .labelsHidden()
                    .accessibilityLabel("Modül ara")
            }
        } header: { Text("Modüller") }
    }

    private func appliedSummary(_ applied: AppliedPreset) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Group {
                    if applied.change.turningOff.isEmpty {
                        Text("\(applied.preset.localizedTitle) uygulandı; kapanan modül yok.")
                    } else {
                        Text("\(applied.preset.localizedTitle) uygulandı; \(applied.change.turningOff.count) modül kapandı.")
                    }
                }
                .font(.callout.weight(.medium))
                if !applied.change.turningOff.isEmpty {
                    Text(applied.change.turningOff.map(\.localizedTitle).formatted(.list(type: .and)))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: PocketSpacing.s)
            Button("Geri Al") { undo(applied) }
                .accessibilityHint(Text("Hazır ayardan önceki modülleri geri getirir."))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("modules.applied")
    }

    // MARK: Actions

    private func apply(_ preset: PocketModulePreset) {
        guard preset != currentPreset else { return }
        let previous = runtime.available
        let change = runtime.apply(preset.modules)
        applied = change.isEmpty ? nil : AppliedPreset(preset: preset, previous: previous, change: change, result: runtime.available)
    }

    private func undo(_ applied: AppliedPreset) {
        runtime.apply(applied.previous)
        self.applied = nil
    }

    /// Scrolls to a module a link led to and marks it for a moment.
    private func show(_ module: PocketModule, proxy: ScrollViewProxy) {
        search = ""
        highlighted = module
        // The mark is only a color; VoiceOver hears why Settings opened.
        AccessibilityNotification.Announcement(String(localized: "\(module.localizedTitle) modülü kapalı; buradan açabilirsin.")).post()
        Task { @MainActor in
            // The rows of a cleared search lay out first.
            try? await Task.sleep(for: .milliseconds(150))
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo(module, anchor: .center) }
            try? await Task.sleep(for: .seconds(3))
            if highlighted == module {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) { highlighted = nil }
            }
        }
    }
}

/// One module: icon, name, what it does, what it needs, and its switch. The whole row is the switch's label, so
/// clicking the text or tabbing to it works like the switch itself.
private struct PocketModuleRow: View {
    let module: PocketModule
    @Binding var isOn: Bool
    let highlighted: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(alignment: .top, spacing: PocketSpacing.m) {
                PocketIconTile(symbol: module.symbol, tint: module.category.tint, size: PocketIconSize.item)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs + 1) {
                    Text(module.localizedTitle).font(.body.weight(.medium))
                    Text(module.localizedSummary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !module.requiredPermissions.isEmpty || module.runsInBackground {
                        HStack(spacing: PocketSpacing.xs) {
                            ForEach(module.requiredPermissions) { permission in
                                PocketStatusBadge(text: permission.moduleBadgeTitle, systemImage: "lock.fill")
                            }
                            if module.runsInBackground {
                                PocketStatusBadge(text: "Arka planda çalışır", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }
                        .padding(.top, PocketSpacing.xxs)
                    }
                }
            }
            .padding(.vertical, PocketSpacing.xxs)
        }
        .toggleStyle(.switch)
        .accessibilityLabel(Text(verbatim: module.localizedTitle))
        .accessibilityHint(Text(verbatim: accessibilityDetail))
        .accessibilityIdentifier("module.\(module.rawValue)")
        .listRowBackground(highlighted ? Color.accentColor.opacity(0.14) : nil)
    }

    /// The summary and the badges as one sentence list for VoiceOver.
    private var accessibilityDetail: String {
        var parts = [module.localizedSummary]
        parts += module.requiredPermissions.map { String(localized: "Gerekli izin: \($0.moduleBadgeTitle)") }
        if module.runsInBackground { parts.append(String(localized: "Arka planda çalışır")) }
        return parts.joined(separator: " ")
    }
}

extension PocketModuleCategory {
    /// The icon color of the category's modules; system colors, so they follow light and dark.
    var tint: Color {
        switch self {
        case .monitoring: .green
        case .windowsAndDock: .blue
        case .input: .indigo
        case .clipboardAndFiles: .orange
        case .displayAndAudio: .pink
        case .capture: .red
        case .network: .teal
        case .developer: .gray
        case .ai: .purple
        }
    }
}

extension OnboardingPermission {
    /// The permission's name on a module's badge.
    var moduleBadgeTitle: String {
        switch self {
        case .accessibility: String(localized: "Erişilebilirlik")
        case .screenRecording: String(localized: "Ekran Kaydı")
        case .fullDiskAccess: String(localized: "Tam Disk Erişimi")
        case .inputMonitoring: String(localized: "Giriş İzleme")
        case .location: String(localized: "Konum")
        case .notifications: String(localized: "Bildirimler")
        }
    }
}
