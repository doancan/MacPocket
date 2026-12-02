import SSHConfigKit
import SwiftUI

/// The three buckets the toolbar summary and the sidebar filter group connection results into.
enum StatusCategory: CaseIterable, Hashable {
    case ok, attention, failed

    static func of(_ status: ConnectionStatus) -> StatusCategory {
        switch status {
        case .reachable: .ok
        case .authenticationRequired, .unknownHostKey: .attention
        case .hostKeyChanged, .timeout, .dnsFailure, .connectionRefused, .other: .failed
        }
    }

    var localizedName: String {
        switch self {
        case .ok: String(localized: "SSH.status.category.ok", defaultValue: "Erişilebilir")
        case .attention: String(localized: "SSH.status.category.attention", defaultValue: "Dikkat İstiyor")
        case .failed: String(localized: "SSH.status.category.failed", defaultValue: "Başarısız")
        }
    }

    var symbol: String {
        switch self {
        case .ok: "checkmark.circle.fill"
        case .attention: "exclamationmark.triangle.fill"
        case .failed: "xmark.octagon.fill"
        }
    }

    var tint: Color {
        switch self {
        case .ok: .green
        case .attention: .orange
        case .failed: .red
        }
    }

    func summary(count: String) -> String {
        switch self {
        case .ok: String(localized: "SSH.status.summary.ok %@", defaultValue: "\(count) erişilebilir")
        case .attention: String(localized: "SSH.status.summary.attention %@", defaultValue: "\(count) dikkat istiyor")
        case .failed: String(localized: "SSH.status.summary.failed %@", defaultValue: "\(count) başarısız")
        }
    }
}

/// Toolbar status item: counts per category of the last connection tests; a tap filters the sidebar.
struct StatusSummaryView: View {
    @Bindable var model: AppModel

    var body: some View {
        let counts = model.statusCounts
        // MainWindow adds this view's toolbar item only while there are results; no guard here.
        HStack(spacing: 8) {
            ForEach(StatusCategory.allCases, id: \.self) { category in
                if let count = counts[category], count > 0 {
                    let text = String(count)
                    let help = category.summary(count: text)
                    Button {
                        model.statusFilter = model.statusFilter == category ? nil : category
                    } label: {
                        Label { Text(verbatim: text) } icon: { Image(systemName: category.symbol).foregroundStyle(category.tint) }
                            .labelStyle(.titleAndIcon)
                            .font(.callout)
                    }
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .help(help)
                    .accessibilityLabel(help)
                    .accessibilityAddTraits(model.statusFilter == category ? .isSelected : [])
                }
            }
        }
    }
}

/// The toolbar's one status item: connection test counts, then — separated — the unsaved state. Clicking the
/// unsaved state opens the save review (the diff); its menu also offers discarding. Fixed size with its own
/// padding, so nothing is clipped by the capsule; when the window is too narrow the toolbar moves the whole
/// item into its overflow menu instead of squeezing it.
struct ToolbarStatusView: View {
    @Bindable var model: AppModel
    let review: () -> Void
    let discard: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if !model.statusCounts.isEmpty {
                StatusSummaryView(model: model)
            }
            if !model.statusCounts.isEmpty && model.store.hasUnsavedChanges {
                Divider().frame(height: 16)
            }
            if model.store.hasUnsavedChanges {
                Menu {
                    Button(String(localized: "SSH.toolbar.unsaved.review", defaultValue: "Gözden Geçir ve Kaydet…"), action: review)
                    Divider()
                    Button(String(localized: "SSH.discardChanges.action", defaultValue: "Değişiklikleri At"), role: .destructive, action: discard)
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(.orange).frame(width: 8, height: 8).accessibilityHidden(true)
                        Text(String(localized: "SSH.toolbar.unsaved", defaultValue: "Kaydedilmemiş değişiklikler"))
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                } primaryAction: {
                    review()
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.visible)
                .fixedSize()
                .help(String(localized: "SSH.toolbar.unsaved.help", defaultValue: "Değişiklikler henüz dosyaya yazılmadı. Tıklayınca farkı gösterir; okla atabilirsiniz."))
            }
        }
        .padding(.horizontal, 8)
        .fixedSize()
    }
}
