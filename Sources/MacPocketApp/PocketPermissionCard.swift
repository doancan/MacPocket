import AppKit
import SwiftUI

/// A permission the page needs: lock or seal, a "Verildi/Gerekli" badge and an "İzin Ver" menu that asks or opens
/// System Settings. The same card the window switcher shows.
struct PocketPermissionCard: View {
    let title: LocalizedStringKey
    let granted: Bool
    let detail: LocalizedStringKey
    let request: () -> Void
    /// `x-apple.systempreferences:` URL of the matching Privacy & Security pane.
    let settingsURL: String

    var body: some View {
        HStack(alignment: .top, spacing: PocketSpacing.m) {
            Image(systemName: granted ? "checkmark.seal.fill" : "lock.fill")
                .font(.title3).foregroundStyle(granted ? PocketTheme.disk : .orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                HStack {
                    Text(title).font(.headline)
                    PocketStatusBadge(text: granted ? "Verildi" : "Gerekli", tone: granted ? .success : .warning)
                }
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: PocketSpacing.s)
            if !granted {
                Menu("İzin Ver") {
                    Button("İzin İste", action: request)
                    Button("Sistem Ayarlarını Aç") { if let url = URL(string: settingsURL) { NSWorkspace.shared.open(url) } }
                }
                .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard(padding: PocketSpacing.m)
        .accessibilityElement(children: .combine)
    }
}

extension PocketPermissionCard {
    static let accessibilitySettingsURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
}
