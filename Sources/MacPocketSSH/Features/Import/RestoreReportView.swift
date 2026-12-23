import SSHConfigKit
import MacPocketShared
import SwiftUI

/// The import sheet's second step: what was restored, and how each piece checked out (key pairs, `ssh -G` per
/// host, permissions). Keys can go to the agent from here; a fresh Mac's Keychain has none of their
/// passphrases yet.
struct RestoreReportView: View {
    @Bindable var model: AppModel
    let report: RestoreReport
    @State private var passphraseRow: KeyRow?

    var body: some View {
        Form {
            Section(String(localized: "SSH.restore.summary", defaultValue: "Geri Yüklenenler")) {
                if report.configReplaced {
                    Label(String(localized: "SSH.restore.configReplaced", defaultValue: "Config yedekten alındı; dosyaya yazmak için Kaydet’e bas"), systemImage: "doc.text")
                } else if !report.aliases.isEmpty {
                    let count = String(report.aliases.count)
                    Label(String(localized: "SSH.restore.hostsAdded %@", defaultValue: "\(count) host eklendi"), systemImage: "server.rack")
                }
                let added = String(report.knownHostsAdded)
                Label(String(localized: "SSH.restore.knownHostsAdded %@", defaultValue: "\(added) known_hosts kaydı eklendi"), systemImage: "checkmark.shield")
            }
            if !report.keys.isEmpty { keysSection }
            if !report.aliases.isEmpty { hostsSection }
            permissionsSection
        }
        .formStyle(.grouped)
        .sheet(item: $passphraseRow) { row in
            AddToAgentSheet(keys: model.keys, row: row) { passphraseRow = nil }
        }
    }

    private var keysSection: some View {
        Section {
            ForEach(report.keys) { key in
                LabeledContent {
                    HStack(spacing: 8) {
                        if let status = key.status {
                            Text(Messages.text(for: status)).foregroundStyle(.secondary)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                        agentControl(for: key)
                    }
                } label: {
                    Label { Text(verbatim: key.name) } icon: { statusIcon(key.status) }
                }
            }
            if let message = model.keys.errorMessage {
                Text(verbatim: message).font(.footnote).foregroundStyle(Color.red.readableText)
            }
        } header: {
            Text(String(localized: "SSH.restore.keys", defaultValue: "Anahtarlar"))
        } footer: {
            Text(String(localized: "SSH.restore.keys.footer", defaultValue: "Bu Mac’in Anahtar Zinciri’nde anahtar parolaları yok. “Agent'a Ekle” parolayı bir kez sorar ve Anahtar Zinciri’ne kaydeder."))
        }
    }

    @ViewBuilder
    private func agentControl(for key: RestoreReport.Key) -> some View {
        if let row = model.keys.row(for: key.url) {
            if row.inAgent == true {
                Label(String(localized: "SSH.restore.inAgent", defaultValue: "Agent'ta yüklü"), systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.green)
                    .help(String(localized: "SSH.restore.inAgent", defaultValue: "Agent'ta yüklü"))
            } else if key.status == .matches || key.status == .needsPassphrase {
                Button(String(localized: "SSH.keys.addToAgent", defaultValue: "Agent'a Ekle…")) {
                    Task {
                        _ = await model.keys.addToAgent(row, passphrase: nil)
                        if model.keys.passphraseRequestedFor == row.id {
                            model.keys.passphraseRequestedFor = nil
                            passphraseRow = row
                        }
                    }
                }
                .disabled(model.keys.isWorking)
            }
        }
    }

    private var hostsSection: some View {
        Section(String(localized: "SSH.restore.hosts", defaultValue: "Hostlar (ssh -G)")) {
            ForEach(report.aliases, id: \.self) { alias in
                let check = report.hostChecks.first { $0.alias == alias }
                LabeledContent {
                    if let check {
                        Text(check.outcome == .valid
                             ? String(localized: "SSH.restore.host.valid", defaultValue: "ssh kabul ediyor")
                             : Messages.text(for: check.outcome))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                } label: {
                    Label {
                        Text(verbatim: alias)
                    } icon: {
                        if let check {
                            Image(systemName: check.outcome == .valid ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .foregroundStyle(check.outcome == .valid ? .green : .red)
                        } else {
                            Image(systemName: "circle.dotted").foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var permissionsSection: some View {
        Section(String(localized: "SSH.permissions.title", defaultValue: "İzin Denetimi")) {
            if model.permissionIssues.isEmpty {
                Label(String(localized: "SSH.restore.permissions.ok", defaultValue: "~/.ssh, config, anahtarlar ve known_hosts izinleri doğru"),
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.primary)
                    .symbolRenderingMode(.multicolor)
            } else {
                ForEach(model.permissionIssues) { issue in
                    Label(Messages.text(for: issue, displayPath: model.settings.displayPath(for: issue.url)),
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.orange.readableText)
                }
                if model.permissionIssues.contains(where: \.isFixable) {
                    Button(String(localized: "SSH.banner.permissions.fix", defaultValue: "İzinleri Düzelt")) { model.fixPermissions() }
                }
            }
        }
    }

    @ViewBuilder
    private func statusIcon(_ status: KeyPairStatus?) -> some View {
        switch status {
        case .matches: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .needsPassphrase: Image(systemName: "lock.circle.fill").foregroundStyle(.blue)
        case .mismatch, .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .noPublicKey: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case nil: Image(systemName: "circle.dotted").foregroundStyle(.secondary)
        }
    }
}
