import Foundation
import SSHConfigKit
import Testing
@testable import MacPocketSSH

/// "Back up on the old Mac, restore on a fresh one" through the app model, with real ssh-keygen and ssh.
/// Both homes are temporary directories; the user's own ~/.ssh is never written. (`ssh -G` checks resolve a
/// relative Include against the real ~/.ssh, read-only, as ssh itself does.)
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RestoreTests {
    private static let config = """
        Include conf.d/*
        # group: Work
        Host web
          HostName 192.0.2.10
          IdentityFile ~/.ssh/id_plain
        Host db
          HostName 192.0.2.11
          IdentityFile ~/.ssh/id_locked
        Host *
          ServerAliveInterval 30

        """
    private static let knownHosts = "web.example ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPfUPYg1znbIXwm8qtmbk2fUgbpCS0X0aPBTqX90D7ND\n"

    private func mode(_ url: URL) throws -> Int {
        try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) & 0o777
    }

    private func keygen(_ arguments: [String]) async throws -> Int32 {
        try await ProcessRunner().run(URL(filePath: "/usr/bin/ssh-keygen"), arguments: arguments, environment: [:], timeout: .seconds(30)).exitCode
    }

    @Test func theBackupMessageNamesTheFilesItLacks() async throws {
        let tmp = try TempDir()
        try tmp.file(".ssh/id_work", "key", permissions: 0o000)
        let model = makeTestModel(tmp, config: "Host a\n")
        let drive = tmp.url.appending(path: "USB")
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        await model.exportSSHFolder(to: drive)
        let result = try #require(model.exportResult)
        #expect(Messages.text(for: result, folder: "USB").contains("id_work"))
    }

    @Test func backupOnOneMacThenRestoreOnAFreshOne() async throws {
        // Old Mac.
        let old = try TempDir()
        try old.file(".ssh/conf.d/work", "Host work\n  HostName 192.0.2.20\n")
        try old.file(".ssh/known_hosts", Self.knownHosts, permissions: 0o644)
        let oldModel = makeTestModel(old, config: Self.config)
        #expect(try await keygen(["-q", "-t", "ed25519", "-N", "", "-f", old.url.appending(path: ".ssh/id_plain").path]) == 0)
        #expect(try await keygen(["-q", "-t", "ed25519", "-N", "parola123", "-f", old.url.appending(path: ".ssh/id_locked").path]) == 0)

        // "SSH Yedeği Al…"
        let drive = old.url.appending(path: "USB")
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        await oldModel.exportSSHFolder(to: drive)
        let backup = try #require(oldModel.exportResult)
        #expect(backup.files.contains("id_locked") && backup.files.contains("conf.d/work") && backup.files.contains("known_hosts"))

        // Fresh Mac: no ~/.ssh, so no config either.
        let new = try TempDir()
        let model = makeTestModel(new, runner: ProcessRunner())
        #expect(model.store.loadState == .missing)

        // "Yedekten Geri Yükle…"
        await model.beginImport(from: backup.folder)
        let plan = try #require(model.importPlan)
        #expect(plan.configReplacement == Self.config)
        await model.confirmImport()
        #expect(model.errorMessage == nil)

        // Config: the whole file, as an unsaved change of a freshly created (0600) file in a 0700 ~/.ssh.
        let ssh = new.url.appending(path: ".ssh")
        #expect(model.store.loadState == .loaded)
        #expect(model.store.document.render() == Self.config)
        #expect(model.store.hasUnsavedChanges)
        #expect(try mode(ssh) == 0o700)
        #expect(try mode(ssh.appending(path: "config")) == 0o600)
        #expect(try new.read(".ssh/conf.d/work") == "Host work\n  HostName 192.0.2.20\n")
        #expect(try mode(ssh.appending(path: "id_plain")) == 0o600)
        #expect(try mode(ssh.appending(path: "id_locked.pub")) == 0o644)
        #expect(try new.read(".ssh/known_hosts") == Self.knownHosts)
        #expect(try mode(ssh.appending(path: "known_hosts")) == 0o644)

        // Verification report.
        let report = try #require(model.restoreReport)
        #expect(!report.isChecking)
        #expect(report.configReplaced)
        #expect(report.knownHostsAdded == 1)
        let statuses = Dictionary(uniqueKeysWithValues: report.keys.map { ($0.name, $0.status) })
        #expect(statuses == ["id_plain": .matches, "id_locked": .needsPassphrase])
        #expect(Set(report.hostChecks.map(\.alias)) == ["web", "db", "work"])
        #expect(report.hostChecks.allSatisfy { $0.outcome == .valid })
        #expect(model.permissionIssues.isEmpty)
        // Every restored key has a Keys row, so "Add to Agent" is offered for it.
        for key in report.keys { #expect(model.keys.row(for: key.url) != nil) }

        // Saving writes exactly the backed-up config.
        try await model.store.save()
        #expect(try new.read(".ssh/config") == Self.config)
        #expect(model.store.includedHosts.map(\.entry.alias) == ["work"])
        model.finishImport()
        #expect(model.importPlan == nil && model.restoreReport == nil)
    }

    @Test func permissionIssuesAreListedAndFixedWithChmodOnly() throws {
        let tmp = try TempDir()
        let model = makeTestModel(tmp, config: "Host a\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o664], ofItemAtPath: tmp.url.appending(path: ".ssh/config").path)
        model.refreshPermissions()
        #expect(model.permissionIssues.map(\.kind).contains(.config))
        model.fixPermissions()
        #expect(model.permissionIssues.isEmpty)
        #expect(try mode(tmp.url.appending(path: ".ssh/config")) == 0o644)
        #expect(try tmp.read(".ssh/config") == "Host a\n")
    }

    /// ssh refuses a config whose Include pulls in a file others can write; the banner names it.
    @Test func anIncludedFileOthersCanWriteIsListed() throws {
        let tmp = try TempDir()
        let model = makeTestModel(tmp, config: "Include conf.d/*\nHost a\n")
        let included = try tmp.file(".ssh/conf.d/work", "Host w\n", permissions: 0o666)
        model.refreshPermissions()
        #expect(model.permissionIssues.contains { $0.url.resolvingSymlinksInPath().path == included.resolvingSymlinksInPath().path })
    }

    /// Fixing a key from the host editor clears it from the banner at once, and keeps a 0400 key 0400.
    @Test func fixingAKeyFromTheEditorUpdatesTheBanner() throws {
        let tmp = try TempDir()
        let key = "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmU=\n-----END OPENSSH PRIVATE KEY-----\n"
        let model = makeTestModel(tmp, config: "Host a\n  IdentityFile ~/.ssh/id_a\n")
        let open = try tmp.file(".ssh/id_a", key, permissions: 0o644)
        let readOnly = try tmp.file(".ssh/id_b", key, permissions: 0o400)
        model.refreshPermissions()
        #expect(model.permissionIssues.contains { $0.kind == .privateKey })
        model.restrictKeyPermissions("~/.ssh/id_a")
        #expect(!model.permissionIssues.contains { $0.kind == .privateKey })
        #expect(try mode(open) == 0o600)
        model.restrictKeyPermissions("~/.ssh/id_b")
        #expect(try mode(readOnly) == 0o400)
    }

    @Test func aConflictingHostKeyIsOnlyAddedWhenChosen() async throws {
        let ours = "web.example ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPfUPYg1znbIXwm8qtmbk2fUgbpCS0X0aPBTqX90D7ND\n"
        let theirs = "web.example ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOtherKeyOtherKeyOtherKeyOtherKeyOtherKey123\n"
        for choose in [false, true] {
            let tmp = try TempDir()
            try tmp.file(".ssh/known_hosts", ours, permissions: 0o600)
            try tmp.file("backup/known_hosts", theirs)
            let model = makeTestModel(tmp, config: "Host a\n")
            await model.beginImport(from: tmp.url.appending(path: "backup"))
            #expect(model.importPlan?.knownHostsConflicts.count == 1)
            #expect(model.importPlan?.knownHostsToAdd.isEmpty == true)
            await model.confirmImport(includingConflicts: choose)
            #expect(try tmp.read(".ssh/known_hosts") == (choose ? ours + theirs : ours))
            // The existing file keeps its mode, and is backed up before it changes.
            #expect(try mode(tmp.url.appending(path: ".ssh/known_hosts")) == 0o600)
            #expect(try model.backupManager.list(kind: model.knownHosts.backupKind).count == (choose ? 1 : 0))
        }
    }

    @Test func theFirstHostOnAFreshMacCreatesTheConfig() throws {
        let tmp = try TempDir()
        let model = makeTestModel(tmp)
        #expect(model.store.loadState == .missing)
        model.addHost()
        #expect(model.errorMessage == nil)
        #expect(model.store.loadState == .loaded)
        #expect(model.store.document.hosts.count == 1)
        #expect(try mode(tmp.url.appending(path: ".ssh/config")) == 0o600)
    }

    @Test func thePermissionBannerCountsFixableItems() throws {
        let tmp = try TempDir()
        let model = makeTestModel(tmp, config: "Host a\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tmp.url.appending(path: ".ssh").path)
        try FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: tmp.url.appending(path: ".ssh/config").path)
        model.refreshPermissions()
        #expect(BannerBuilder.banners(for: model.store, permissionIssues: model.permissionIssues).contains(.permissions(total: 1, fixable: 1)))
        model.fixPermissions()
        #expect(!BannerBuilder.banners(for: model.store, permissionIssues: model.permissionIssues).contains { if case .permissions = $0 { true } else { false } })
    }
}

