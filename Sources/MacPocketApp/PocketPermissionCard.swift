import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// One privacy permission a page needs: a lock or seal, a "Verildi / Gerekli" badge, what it is for, and an
/// "İzin Ver" menu while it is missing.
struct PocketPermissionCard: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let granted: Bool
    let request: () -> Void
    let settingsURL: String

    static let accessibilitySettingsURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

    /// The Accessibility permission, the one every input tool needs.
    static func accessibility(granted: Bool, detail: LocalizedStringKey) -> Self {
        Self(title: "Erişilebilirlik", detail: detail, granted: granted,
             request: { WindowCatalog.requestAccessibilityPermission() }, settingsURL: accessibilitySettingsURL)
    }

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
                    Button("İzin İste") { request() }
                    Button("Sistem Ayarlarını Aç") { if let url = URL(string: settingsURL) { NSWorkspace.shared.open(url) } }
                }
                .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard(padding: PocketSpacing.m)
        // .contain, not .combine: VoiceOver must reach the "İzin Ver" menu as its own control.
        .accessibilityElement(children: .contain)
    }
}
