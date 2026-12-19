import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Window Layout › windows per display setup: save and restore by hand, restore on its own when displays change,
/// and apps left alone.
struct WindowArrangementCard: View {
    @ObservedObject var layout: WindowLayoutService
    @ObservedObject var arrangements: WindowArrangementService
    let trusted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Ekran düzenine göre pencereler", icon: "rectangle.on.rectangle")
            Toggle("Ekranlar değişince pencereleri yerine koy", isOn: $layout.settings.restoresArrangement)
            Text("Bir ekran takılınca, çıkarılınca ya da Mac uyanınca pencereler bu ekranlarla en son görüldükleri yere döner. Yerler bu Mac’te kalır.")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: PocketSpacing.m) {
                Text(status).foregroundStyle(.secondary).monospacedDigit()
                Spacer(minLength: PocketSpacing.m)
                Button("Şimdi kaydet") { Task { await arrangements.saveNow() } }
                Button("Yerine koy") { Task { await arrangements.restoreNow() } }
                    .disabled(arrangements.saved == nil)
            }
            .disabled(!trusted || arrangements.busy)
            if let result = arrangements.lastResult {
                Text(result).font(.subheadline).foregroundStyle(.secondary)
            }
            excludedApps
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private var status: String {
        guard let saved = arrangements.saved else { return String(localized: "Bu ekranlar için henüz kayıt yok") }
        return String(localized: "Bu ekranlar için kayıtlı: \(WindowArrangementService.windows(saved.windows.count)), \(pocketClockTime(saved.savedAt))")
    }

    private var excludedApps: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Text("Dokunulmayan uygulamalar").font(.subheadline.weight(.semibold))
            ForEach(layout.settings.arrangementExcludedBundleIDs, id: \.self) { bundleID in
                HStack(spacing: PocketSpacing.s) {
                    Text(verbatim: Self.applicationName(bundleID))
                    Spacer()
                    Button { layout.settings.arrangementExcludedBundleIDs.removeAll { $0 == bundleID } } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(Self.applicationName(bundleID)) uygulamasını listeden çıkar")
                }
            }
            Button { chooseApplications() } label: { Label("Uygulama ekle…", systemImage: "plus") }
        }
    }

    private static func applicationName(_ bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { FileManager.default.displayName(atPath: $0.path) }
            .map { $0.replacingOccurrences(of: ".app", with: "") } ?? bundleID
    }

    private func chooseApplications() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let ids = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        layout.settings.arrangementExcludedBundleIDs += ids.filter { !layout.settings.arrangementExcludedBundleIDs.contains($0) }
    }
}
