import MacPocketCore
import MacPocketUI
import SwiftUI

/// "Çıkarırsam ne olur?": the inspector of the USB ve Thunderbolt page. It answers for the device selected
/// there, in one line first, then lists what depends on its cable. Read-only; ejecting happens in Disk
/// Yöneticisi.
struct CableImpactPanel: View {
    @ObservedObject var model: CableImpactModel
    @State private var pairingExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Çıkarırsam ne olur?", icon: "eject") {
                if model.selection != nil {
                    Button("Yeniden denetle", systemImage: "arrow.clockwise", action: model.rescan)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Açık dosyaları ve oturumları yeniden denetle")
                        .disabled(model.scanning || model.loading)
                }
            }
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard()
        }
        .onChange(of: model.selectedID) { pairingExpanded = false }
    }

    @ViewBuilder private var content: some View {
        if model.target == nil {
            placeholder
        } else if let selection = model.selection, let inventory = model.inventory {
            impact(selection, inventory: inventory)
        } else if model.loading {
            PocketProgressRow(message: "Bağlantılar ve kaynaklar okunuyor…")
        } else if let failure = model.failure {
            PocketMessage(failure, tone: .warning)
            Button("Yeniden Dene") { Task { await model.refresh() } }
        } else if let unresolved = model.unresolvedTarget {
            switch unresolved {
            case .builtIn:
                Text("Bu aygıt Mac’in içinde; çekilebilecek bir kablosu yok.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .notFound:
                PocketMessage("Bu aygıtın bağlantısı bulunamadı; yeni takıldıysa birkaç saniye sonra yeniden dene.", tone: .neutral)
                Button("Yeniden Dene") { Task { await model.refresh() } }
            }
        }
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Text("Bir USB aygıtı veya Thunderbolt portu seç.")
                .font(.callout.weight(.medium))
            Text("Kablosunu çekersen hangi disklerin, açık dosyaların, ağ oturumlarının ve ekranların etkileneceğini burada görürsün.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Impact

    @ViewBuilder private func impact(_ selection: CableConnection, inventory: CableInventory) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: selection.name)
                .font(.title3.weight(.semibold))
                .lineLimit(2)
                .textSelection(.enabled)
            Text(selection.isThunderbolt ? "Thunderbolt bağlantısı" : "USB bağlantısı")
                .font(.caption).foregroundStyle(.secondary)
        }
        if let failure = model.failure { PocketMessage(failure, tone: .warning) }
        if let notice = model.mappingNotice { PocketMessage(notice, tone: .neutral) }
        if model.scanning {
            HStack(spacing: PocketSpacing.s) {
                ProgressView().controlSize(.small)
                Text("Açık dosyalar ve ağ oturumları denetleniyor…")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: PocketSpacing.s)
                Button("Vazgeç", action: model.cancel).controlSize(.small)
            }
            .accessibilityElement(children: .contain)
        } else if let report = model.report, report.connectionID == selection.id {
            verdict(CableUnplugVerdict(affected: report.affected, diskUsers: report.diskUsers))
        }
        let affected = model.affected
        ForEach(CableEndpoint.Kind.allCases, id: \.self) { kind in
            let rows = affected.filter { $0.endpoint.kind == kind }
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    Text(kind.localizedTitle)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(rows) { item in endpoint(item) }
                }
            }
        }
        actions(affected)
        pairing(inventory, selection: selection)
        footnote(inventory)
    }

    @ViewBuilder private func verdict(_ verdict: CableUnplugVerdict) -> some View {
        switch verdict {
        case .ejectFirst(let openFiles) where openFiles > 0:
            PocketMessage(String(localized: "Önce diski çıkar: \(openFiles) açık dosya var. Çekersen kaydedilmemiş veri kaybolabilir."),
                          tone: .critical)
        case .ejectFirst:
            PocketMessage("Önce diski güvenle çıkar; çıkarmadan çekersen veri bozulabilir.", tone: .warning)
        case .interrupts:
            PocketMessage("Çekersen kullanılan bağlantılar kesilir.", tone: .warning)
        case .idle:
            PocketMessage("Bağlı kaynaklar şu an kullanılmıyor; çekmek güvenli görünüyor.", tone: .success)
        case .nothingFound:
            PocketMessage("Bu kabloya bağlı disk, ağ, ekran veya ses aygıtı bulunamadı. Aygıtın kendisi yine kullanılamaz olur.",
                          tone: .neutral)
        }
    }

    private func endpoint(_ item: CableAffectedEndpoint) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
                Image(systemName: item.endpoint.kind.symbol)
                    .foregroundStyle(.secondary).frame(width: 18).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.endpoint.name).font(.body.weight(.medium)).textSelection(.enabled)
                    if !item.endpoint.detail.isEmpty {
                        Text(verbatim: item.endpoint.detail).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    }
                    Text(consequence(item.endpoint)).font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    badges(item)
                }
            }
            usage(item)
        }
        .padding(.vertical, PocketSpacing.xxs)
    }

    @ViewBuilder private func badges(_ item: CableAffectedEndpoint) -> some View {
        let manual = item.evidence == .manual
        if item.endpoint.isDefault || item.endpoint.active || manual {
            HStack(spacing: PocketSpacing.xs) {
                if item.endpoint.active { PocketStatusBadge(text: "Kullanımda", tone: .accent) }
                if item.endpoint.isDefault { PocketStatusBadge(text: "Varsayılan") }
                if manual { PocketStatusBadge(text: "Senin eşleştirmen", systemImage: "person.crop.circle") }
            }
            .padding(.top, PocketSpacing.xxs)
        }
    }

    @ViewBuilder private func usage(_ item: CableAffectedEndpoint) -> some View {
        if let report = model.report {
            if let users = report.diskUsers[item.id], !users.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                        ForEach(users) { user in
                            Text("\(user.command) · PID \(String(user.pid))").font(.caption.weight(.semibold))
                            ForEach(Array(user.files.prefix(10).enumerated()), id: \.offset) { _, file in
                                Text(verbatim: file).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                            }
                            if user.files.count > 10 {
                                Text("Listede ilk 10 dosya gösteriliyor.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } label: {
                    Text("Açık dosya kullanan süreç sayısı: \(users.count)").font(.caption)
                }
                .padding(.leading, 26)
            }
            if let sessions = report.sessions[item.id], !sessions.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                        ForEach(sessions.prefix(20)) { session in
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: PocketSpacing.xs) {
                                    Text("\(session.command) · PID \(String(session.pid))").font(.caption.weight(.semibold))
                                    if session.isSSH { PocketStatusBadge(text: "SSH oturumu", systemImage: "terminal") }
                                }
                                Text(verbatim: "\(session.local) → \(session.remote)")
                                    .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                        if sessions.count > 20 {
                            Text("Listede ilk 20 TCP oturumu gösteriliyor.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } label: {
                    Text("Yerel adresi eşleşen TCP oturumu sayısı: \(sessions.count)").font(.caption)
                }
                .padding(.leading, 26)
            }
        }
    }

    /// Ejecting stays in Disk Yöneticisi, which owns the eject flow and its confirmations.
    @ViewBuilder private func actions(_ affected: [CableAffectedEndpoint]) -> some View {
        if affected.contains(where: { $0.endpoint.kind == .storage }) {
            Button("Disk Yöneticisi’nde çıkar…", systemImage: "eject") {
                NotificationCenter.default.post(name: .pocketOpenTool, object: DiskManagerTab.overview.rawValue)
            }
            .buttonStyle(.pocketPrimary)
            .padding(.top, PocketSpacing.xs)
        }
    }

    // MARK: - Manual pairing

    private func pairing(_ inventory: CableInventory, selection: CableConnection) -> some View {
        DisclosureGroup(isExpanded: $pairingExpanded) {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                Text("Yalnız aynı kabloya bağlı olduğunu bildiğin öğeleri seç; bunlar otomatik bulunanlardan ayrı gösterilir. Eşleştirmeler sayfa açıkken tutulur.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                let others = inventory.connections.filter { $0.id != selection.id }
                if !others.isEmpty {
                    Text("Aynı kablonun diğer aygıtları").font(.caption.weight(.semibold))
                    ForEach(others) { connection in
                        Toggle(connection.name, isOn: Binding(get: { model.additionalConnections[selection.id]?.contains(connection.id) == true },
                                                             set: { model.pairConnection(connection.id, enabled: $0) }))
                    }
                }
                let candidates = model.unassigned
                if !candidates.isEmpty {
                    Text("Bağı otomatik bulunamayan kaynaklar").font(.caption.weight(.semibold))
                    ForEach(candidates) { resource in
                        Toggle(isOn: Binding(get: { model.manualEndpoints[selection.id]?.contains(resource.id) == true },
                                             set: { model.pairEndpoint(resource.id, enabled: $0) })) {
                            Label {
                                Text(verbatim: resource.name)
                            } icon: {
                                Image(systemName: resource.kind.symbol)
                            }
                        }
                        .accessibilityLabel("\(resource.name): aynı kabloya bağlı")
                    }
                }
                if others.isEmpty && candidates.isEmpty {
                    Text("Eşleştirilecek başka kaynak yok.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.checkbox)
            .padding(.top, PocketSpacing.s)
            .disabled(model.loading)
        } label: {
            Text("Elle eşleştir").font(.callout)
        }
    }

    private func footnote(_ inventory: CableInventory) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            ForEach(Array((model.report?.issues ?? inventory.issues).enumerated()), id: \.offset) { _, issue in
                PocketMessage(issue, tone: .warning)
            }
            Text("Salt okunur: hiçbir şey çıkarılmaz veya kapatılmaz. Açık dosyalar ve oturumlar bu kullanıcının görebildikleriyle sınırlıdır; TCP oturumları yerel adrese göre eşleşir.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func consequence(_ endpoint: CableEndpoint) -> String {
        switch endpoint.kind {
        case .storage: String(localized: "Dosyalara erişim kesilebilir. Çıkarmadan önce kaydet ve diski güvenle çıkar.")
        case .network:
            endpoint.isDefault ? String(localized: "Varsayılan ağ yolu burada. Başka bir ağa geçiş garanti değildir.") :
                String(localized: "Bu arayüzdeki ağ oturumları kesilebilir.")
        case .display: String(localized: "Ekran kaybolabilir; pencereler diğer ekranlara taşınabilir.")
        case .audio: String(localized: "Ses veya mikrofon bağlantısı kesilebilir. Sonraki aygıtı macOS belirler.")
        case .usb: String(localized: "Kablo çıkarılırsa bu aygıta erişim etkilenebilir.")
        }
    }
}
