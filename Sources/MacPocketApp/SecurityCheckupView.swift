import AppKit
import MacPocketCore
import MacPocketUI
import ServiceManagement
import SwiftUI

@MainActor
final class SecurityCheckupModel: ObservableObject {
    typealias Loader = @Sendable () async -> SecuritySnapshot

    @Published private(set) var snapshot: SecuritySnapshot?
    @Published private(set) var loading = false
    private let loader: Loader

    init(snapshot: SecuritySnapshot? = nil, loader: @escaping Loader = SecurityCheckupModel.liveLoader) {
        self.snapshot = snapshot
        self.loader = loader
    }

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        snapshot = await loader()
    }

    static let liveLoader: Loader = {
        let helper = await helperState()
        return await SecurityCheckup.load(helper: helper)
    }

    /// The fan helper's registration as ServiceManagement reports it; nothing is registered or changed.
    private static func helperState() -> HelperState? {
        switch SMAppService.daemon(plistName: MacPocketHelperConstants.daemonPlistName).status {
        case .enabled: .enabled
        case .requiresApproval: .needsApproval
        case .notRegistered, .notFound: .notInstalled
        @unknown default: nil
        }
    }
}

/// The groups of the page, in order.
private enum SecuritySection: CaseIterable, Identifiable {
    case protections, updates, remoteAccess, backup, macPocket

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .protections: "Sistem korumaları"
        case .updates: "Güncellemeler"
        case .remoteAccess: "Uzaktan erişim"
        case .backup: "Yedekleme"
        case .macPocket: "MacPocket"
        }
    }

    var icon: String {
        switch self {
        case .protections: "lock.shield"
        case .updates: "arrow.triangle.2.circlepath"
        case .remoteAccess: "network"
        case .backup: "clock.arrow.circlepath"
        case .macPocket: "app.badge"
        }
    }

    var checks: [SecurityCheckID] {
        switch self {
        case .protections: [.fileVault, .systemIntegrity, .gatekeeper, .firewall]
        case .updates: [.automaticUpdates, .xprotect]
        case .remoteAccess: [.remoteLogin, .screenSharing, .remoteManagement, .fileSharing]
        case .backup: [.timeMachine]
        case .macPocket: [.helper]
        }
    }
}

/// Tools → Güvenlik Durumu: the protections of this Mac, each with its state, one line on what it means and a way
/// to the System Settings pane that changes it. Read-only: MacPocket changes no setting here.
struct SecurityCheckupView: View {
    @StateObject private var model: SecurityCheckupModel

    init(model: @autoclosure @escaping () -> SecurityCheckupModel = SecurityCheckupModel()) {
        _model = StateObject(wrappedValue: model())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Güvenlik Durumu",
                              subtitle: "Bu Mac’in korumaları, uzaktan erişim ve yedekleme. Yalnızca okunur; MacPocket hiçbir ayarı değiştirmez.",
                              icon: "lock.shield") {
                HStack(spacing: PocketSpacing.s) {
                    if model.loading && model.snapshot != nil {
                        ProgressView().controlSize(.small).accessibilityLabel(Text("Yenileniyor"))
                    }
                    Button { Task { await model.load() } } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                        .disabled(model.loading)
                }
            }
            if let snapshot = model.snapshot {
                summary(snapshot)
                ScrollView {
                    VStack(alignment: .leading, spacing: PocketSpacing.xl) {
                        ForEach(SecuritySection.allCases) { section($0, snapshot: snapshot) }
                        Label("Düğmeler Sistem Ayarları’nın ilgili bölümünü açar. Kuruluşun yönettiği bir Mac’te bazı ayarları kuruluş belirler.",
                              systemImage: "info.circle")
                            .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.bottom, PocketSpacing.l)
                }
            } else {
                PocketProgressRow(message: "Güvenlik ayarları okunuyor…")
            }
        }
        .pocketPage()
        .task { await model.load() }
    }

    private func summary(_ snapshot: SecuritySnapshot) -> some View {
        let attention = snapshot.attentionCount
        let unknown = SecurityCheckID.allCases.filter { snapshot.status($0) == .unknown }.count
        return HStack(spacing: PocketSpacing.m) {
            if attention > 0 {
                PocketStatusBadge(Text("\(attention) öğe dikkat istiyor"), systemImage: PocketTone.warning.symbol, tone: .warning)
            } else if unknown > 0 {
                PocketStatusBadge(Text("\(unknown) öğe okunamadı"), systemImage: "questionmark.circle", tone: .neutral)
            } else {
                PocketStatusBadge(text: "Her şey yolunda", systemImage: PocketTone.success.symbol, tone: .success)
            }
            Text("Son denetim: \(snapshot.checkedAt.formatted(.dateTime.hour().minute().locale(AppLocale.twentyFourHour)))")
                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            Spacer(minLength: 0)
        }
        .font(.callout)
    }

    private func section(_ section: SecuritySection, snapshot: SecuritySnapshot) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader(section.title, icon: section.icon)
            VStack(spacing: 0) {
                ForEach(section.checks) { check in
                    SecurityCheckRow(check: check, status: snapshot.status(check), text: SecurityCheckText(check, snapshot),
                                     needsFullDiskAccess: check == .timeMachine && snapshot.backupHistoryNeedsFullDiskAccess)
                    if check != section.checks.last { Divider() }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard()
        }
    }
}

private struct SecurityCheckRow: View {
    let check: SecurityCheckID
    let status: SecurityStatus
    let text: SecurityCheckText
    /// Time Machine's history is behind Full Disk Access; granting it is the way to a known state.
    let needsFullDiskAccess: Bool

    var body: some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.m) {
                Image(systemName: status.symbol)
                    .font(.title3)
                    .foregroundStyle(status.tone.color)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    HStack(spacing: PocketSpacing.s) {
                        Text(text.title).font(.headline)
                        PocketStatusBadge(text: text.value, tone: status.tone)
                    }
                    Text(text.explanation).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(Text(status.spokenName))
            Spacer(minLength: PocketSpacing.m)
            action
        }
        .padding(.vertical, PocketSpacing.s)
    }

    @ViewBuilder private var action: some View {
        if check == .helper {
            Button("Giriş Öğeleri’ni Aç") { SMAppService.openSystemSettingsLoginItems() }
                .controlSize(.small)
                .accessibilityLabel(Text("Giriş Öğeleri ayarlarını aç"))
        } else if needsFullDiskAccess {
            Button("Tam Disk Erişimi’ni Aç") { NSWorkspace.shared.open(OnboardingPermission.fullDiskAccess.settingsURL()) }
                .controlSize(.small)
                .accessibilityLabel(Text("Tam Disk Erişimi ayarlarını aç"))
        } else if status != .good, let url = check.settingsURL {
            Button("Ayarları Aç") { NSWorkspace.shared.open(url) }
                .controlSize(.small)
                .accessibilityLabel(Text("\(text.title) ayarlarını aç"))
                .help(Text("Sistem Ayarları’nda aç"))
        }
    }
}

private extension SecurityStatus {
    var tone: PocketTone {
        switch self {
        case .good: .success
        case .attention: .warning
        case .unknown: .neutral
        }
    }

    var symbol: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .attention: "exclamationmark.triangle.fill"
        case .unknown: "questionmark.circle"
        }
    }

    var spokenName: String {
        switch self {
        case .good: String(localized: "Sorun yok")
        case .attention: String(localized: "Dikkat istiyor")
        case .unknown: String(localized: "Okunamadı")
        }
    }
}
