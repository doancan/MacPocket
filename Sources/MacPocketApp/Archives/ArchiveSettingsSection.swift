import AppKit
import MacPocketUI
import SwiftUI

/// Settings › General: which app opens a double-clicked RAR archive.
struct ArchiveSettingsSection: View {
    @State private var application = RARDefaultApplication.current
    @State private var error: String?

    var body: some View {
        if RARDefaultApplication.isOffered {
            Section {
                LabeledContent("RAR arşivleri") {
                    if isDefault {
                        Text("MacPocket ile açılıyor").foregroundStyle(.secondary)
                    } else {
                        Button("Varsayılan Yap", action: makeDefault)
                    }
                }
                if let error {
                    Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle") }
                        .font(.callout).foregroundStyle(PocketTone.critical.readableTextColor)
                }
                Text(explanation).font(.callout).foregroundStyle(.secondary)
            } header: { Text("Arşivler") }
            .onAppear(perform: refresh)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        }
    }

    private var isDefault: Bool { application?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL }

    private var explanation: String {
        if !isDefault, let application {
            return String(localized: "Çift tıkladığın RAR arşivlerini şu an \(FileManager.default.displayName(atPath: application.path)) açıyor. Finder’da sağ tıklayıp Arşivi Çıkar’ı seçersen MacPocket çıkarır.")
        }
        return String(localized: "Finder’da çift tıkladığın RAR arşivi bulunduğu klasöre çıkarılır. Birden fazla arşiv için sağ tıklayıp Arşivi Çıkar’ı seç.")
    }

    private func refresh() { application = RARDefaultApplication.current }

    private func makeDefault() {
        Task {
            do {
                try await RARDefaultApplication.chooseMacPocket()
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
            refresh()
        }
    }
}
