import Foundation
import SSHConfigKit

/// What an import (a restore from a backed-up `.ssh` folder) put in place, and how each piece checked out.
struct RestoreReport: Equatable {
    struct Key: Equatable, Identifiable {
        let name: String
        let url: URL
        /// nil while the check runs.
        var status: KeyPairStatus?
        var id: String { url.path }
    }

    var keys: [Key]
    /// Imported aliases; `hostChecks` fills in as `ssh -G` runs.
    let aliases: [String]
    var hostChecks: [HostCheck] = []
    /// The whole source config became the configuration (a restore onto an empty one).
    let configReplaced: Bool
    let knownHostsAdded: Int
    var isChecking = true
}

extension AppModel {
    private var importer: SSHImporter {
        SSHImporter(home: settings.homeDirectory, destination: sshDirectory, knownHostsFile: knownHosts.fileURL)
    }

    /// Reads `source` (a folder or a config file) off the main actor and shows what importing it would do.
    func beginImport(from source: URL) async {
        let importer = importer
        let document = store.document
        let existing = Set(store.includedHosts.flatMap(\.entry.patterns))
        restoreReport = nil
        await knownHosts.waitForLoad()
        // The folder may be on a slow or external drive; reading it must not freeze the window.
        let plan = await Task.detached(priority: .userInitiated) {
            importer.plan(source: source, into: document, existingAliases: existing)
        }.value
        importPlan = plan
    }

    /// Copies the keys and adds the missing known_hosts lines, then puts the hosts (or, on an empty
    /// configuration, the whole source config) into the open configuration as unsaved changes: the usual save
    /// sheet shows the diff, validates and takes the backup. Then checks what was restored (`restoreReport`).
    /// `includingConflicts`: also add the known_hosts lines whose host has a different key here (the user
    /// chose to trust them).
    func confirmImport(includingConflicts: Bool = false) async {
        guard let plan = importPlan else { return }
        let importer = importer
        do {
            try await Task.detached(priority: .userInitiated) {
                _ = try importer.copyKeys(of: plan)
                _ = try importer.copyIncludeFiles(of: plan)
            }.value
            await knownHosts.waitForLoad()
            let knownHostsLines = plan.knownHostsToAdd + (includingConflicts ? plan.knownHostsConflicts.map(\.line) : [])
            let addedKnownHosts = knownHostsLines.isEmpty ? [] : try knownHosts.append(lines: knownHostsLines)
            if plan.configReplacement != nil || !plan.hosts.isEmpty {
                // A fresh Mac has no config file yet: create it (0600 in a 0700 ~/.ssh) so the edit has a target.
                if store.loadState == .missing { try store.createFile() }
                if let text = plan.configReplacement {
                    try store.apply { $0 = ConfigDocument(parsing: text) }
                } else {
                    try store.apply { try SSHImporter.addHosts(of: plan, to: &$0) }
                }
            }
            resetEditor()
            restoreReport = RestoreReport(
                keys: plan.keys.map { key in
                    let name = if case .renamed(let to) = key.disposition { to } else { key.name }
                    return RestoreReport.Key(name: name, url: sshDirectory.appending(path: name))
                },
                aliases: plan.hosts.compactMap(\.draft.patterns.first),
                configReplaced: plan.configReplacement != nil,
                knownHostsAdded: addedKnownHosts.count)
        } catch {
            AppLog.error(.edit, error)
            errorMessage = Messages.text(for: error)
            return
        }
        refreshPermissions()
        await keys.refresh()
        await verifyRestore()
    }

    /// Checks each restored key pair (`ssh-keygen -y`) and each imported host against the configuration as it
    /// is now, unsaved edits included (`ssh -G`).
    func verifyRestore() async {
        guard var report = restoreReport else { return }
        let verifier = RestoreVerifier(runner: processRunner)
        for index in report.keys.indices {
            report.keys[index].status = await verifier.checkKeyPair(privateKey: report.keys[index].url)
        }
        report.hostChecks = await verifier.checkHosts(report.aliases, configText: store.document.render())
        report.isChecking = false
        // The sheet may have been closed meanwhile.
        if restoreReport != nil { restoreReport = report }
    }

    func finishImport() {
        importPlan = nil
        restoreReport = nil
    }

    /// Copies `~/.ssh` (and a config or known_hosts used from a custom path) into a new private folder inside
    /// `parent`: a backup that Import restores from.
    func exportSSHFolder(to parent: URL) async {
        let exporter = SSHFolderExporter(source: sshDirectory, configFile: store.fileURL, knownHostsFile: knownHosts.fileURL)
        do {
            exportResult = try await Task.detached(priority: .userInitiated) { try exporter.export(into: parent) }.value
        } catch {
            AppLog.error(.backups, error)
            errorMessage = Messages.text(for: error)
        }
    }
}
