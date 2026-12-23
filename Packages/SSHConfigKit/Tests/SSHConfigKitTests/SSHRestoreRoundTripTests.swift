import Foundation
import Testing
@testable import SSHConfigKit

/// Back up `~/.ssh` on one Mac, restore it on a fresh one, verify. Real ssh-keygen and ssh, temp homes only.
struct SSHRestoreRoundTripTests {
    private static let config = """
        # My setup
        Include conf.d/*
        AddKeysToAgent yes
        Host web
          HostName 192.0.2.10
          User deploy
          IdentityFile ~/.ssh/id_plain
        Host db
          HostName 192.0.2.11
          IdentityFile ~/.ssh/id_locked
        Host *
          ServerAliveInterval 30
        Match host restricted.example
          User restricted

        """
    private static let included = "Host work\n  HostName 192.0.2.20\n"
    private static let knownHosts = "web.example ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPfUPYg1znbIXwm8qtmbk2fUgbpCS0X0aPBTqX90D7ND\n"

    private func mode(_ url: URL) throws -> Int {
        try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) & 0o777
    }

    /// The old Mac: `~/.ssh` with a config, known_hosts and two real keys (one with a passphrase).
    private func makeOldMac(_ tmp: TempDir) async throws -> URL {
        let ssh = tmp.url.appending(path: "old/.ssh")
        try FileManager.default.createDirectory(at: ssh, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data(Self.config.utf8).write(to: ssh.appending(path: "config"))
        try Data(Self.knownHosts.utf8).write(to: ssh.appending(path: "known_hosts"))
        try FileManager.default.createDirectory(at: ssh.appending(path: "conf.d"), withIntermediateDirectories: true)
        try Data(Self.included.utf8).write(to: ssh.appending(path: "conf.d/work"))
        #expect(try await keygen(["-q", "-t", "ed25519", "-N", "", "-C", "plain", "-f", ssh.appending(path: "id_plain").path]).exitCode == 0)
        #expect(try await keygen(["-q", "-t", "ed25519", "-N", "parola123", "-C", "locked", "-f", ssh.appending(path: "id_locked").path]).exitCode == 0)
        return ssh
    }

    @Test func backupThenRestoreOntoAFreshMacBringsEverythingBackWithSafeModes() async throws {
        let tmp = try TempDir()
        let oldSSH = try await makeOldMac(tmp)
        let backups = tmp.url.appending(path: "Backups Drive")
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)

        // Back up.
        let exported = try SSHFolderExporter(source: oldSSH).export(into: backups)
        #expect(exported.folder.lastPathComponent.hasPrefix(SSHFolderExporter.folderPrefix))
        #expect(exported.files == ["conf.d/work", "config", "id_locked", "id_locked.pub", "id_plain", "id_plain.pub", "known_hosts"])
        #expect(try mode(exported.folder) == 0o700)
        for name in exported.files { #expect(try mode(exported.folder.appending(path: name)) == 0o600) }

        // Restore onto a fresh Mac: no ~/.ssh at all.
        let home = tmp.url.appending(path: "new")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let ssh = home.appending(path: ".ssh")
        let importer = SSHImporter(home: home, destination: ssh)
        let plan = importer.plan(source: exported.folder, into: .empty)
        // The whole file comes back as is: global line, Host * and the Match block included.
        #expect(plan.configReplacement == Self.config)
        #expect(plan.includeFiles == ["conf.d/work"])
        #expect(plan.knownHostsToAdd == [Self.knownHosts.trimmingCharacters(in: .newlines)])
        #expect(Set(plan.keys.map(\.name)) == ["id_plain", "id_locked"])
        #expect(!plan.isEmpty)

        #expect(Set(try importer.copyKeys(of: plan)) == ["id_plain", "id_locked"])
        #expect(try importer.copyIncludeFiles(of: plan) == ["conf.d/work"])
        #expect(try String(contentsOf: ssh.appending(path: "conf.d/work"), encoding: .utf8) == Self.included)
        #expect(try mode(ssh.appending(path: "conf.d/work")) == 0o600)
        #expect(try mode(ssh.appending(path: "conf.d")) == 0o700)
        // ssh on the new Mac sees the included host through the restored Include line.
        let restoredConfig = try #require(plan.configReplacement)
        let included = IncludeResolver(homeDirectory: home).includedHosts(of: ConfigDocument(parsing: restoredConfig),
                                                                          rootFile: ssh.appending(path: "config"))
        #expect(included.map(\.entry.alias) == ["work"])
        #expect(try mode(ssh) == 0o700)
        #expect(try mode(ssh.appending(path: "id_plain")) == 0o600)
        #expect(try mode(ssh.appending(path: "id_plain.pub")) == 0o644)

        // Verify.
        let verifier = RestoreVerifier()
        #expect(await verifier.checkKeyPair(privateKey: ssh.appending(path: "id_plain")) == .matches)
        #expect(await verifier.checkKeyPair(privateKey: ssh.appending(path: "id_locked")) == .needsPassphrase)
        #expect(Set(plan.hosts.map(\.id)) == ["web", "db", "work"])
        let hosts = await verifier.checkHosts(["web", "db"], configText: restoredConfig)
        #expect(hosts.map(\.outcome) == [.valid, .valid])
        #expect(SSHPermissionAudit(sshDirectory: ssh, configFile: ssh.appending(path: "config"),
                                   knownHostsFile: ssh.appending(path: "known_hosts")).issues().isEmpty)
    }

    @Test func restoringTwiceCopiesNothingNew() async throws {
        let tmp = try TempDir()
        let oldSSH = try await makeOldMac(tmp)
        let home = tmp.url.appending(path: "new")
        let ssh = home.appending(path: ".ssh")
        let importer = SSHImporter(home: home, destination: ssh)
        _ = try importer.copyKeys(of: importer.plan(source: oldSSH, into: .empty))
        try Data(Self.knownHosts.utf8).write(to: ssh.appending(path: "known_hosts"))
        let again = importer.plan(source: oldSSH, into: ConfigDocument(parsing: Self.config), existingAliases: ["work"])
        #expect(again.keys.allSatisfy { $0.disposition == .alreadyPresent })
        #expect(again.knownHostsToAdd.isEmpty)
        #expect(again.hosts.isEmpty)
        #expect(again.configReplacement == nil)
        #expect(again.isEmpty)
    }

    @Test func aMismatchedPublicKeyIsReported() async throws {
        let tmp = try TempDir()
        let oldSSH = try await makeOldMac(tmp)
        // id_plain.pub replaced by another key's public half.
        let other = try String(contentsOf: oldSSH.appending(path: "id_locked.pub"), encoding: .utf8)
        try Data(other.utf8).write(to: oldSSH.appending(path: "id_plain.pub"))
        #expect(await RestoreVerifier().checkKeyPair(privateKey: oldSSH.appending(path: "id_plain")) == .mismatch)
        try FileManager.default.removeItem(at: oldSSH.appending(path: "id_plain.pub"))
        #expect(await RestoreVerifier().checkKeyPair(privateKey: oldSSH.appending(path: "id_plain")) == .noPublicKey)
    }

    @Test func aBrokenHostIsReported() async throws {
        let checks = await RestoreVerifier().checkHosts(["web"], configText: "Host web\n  Port notaport!\n")
        guard case .invalid = checks.first?.outcome else {
            Issue.record("expected invalid, got \(String(describing: checks.first?.outcome))")
            return
        }
    }

    @Test func exportCopiesASymlinkedConfigAsItsContentsAndSkipsSpecialFiles() throws {
        let tmp = try TempDir()
        let ssh = tmp.url.appending(path: ".ssh")
        try FileManager.default.createDirectory(at: ssh, withIntermediateDirectories: true)
        let dotfiles = try tmp.file("dotfiles/ssh_config", "Host a\n  HostName a\n")
        try FileManager.default.createSymbolicLink(at: ssh.appending(path: "config"), withDestinationURL: dotfiles)
        try tmp.file(".ssh/conf.d/work", "Host w\n")
        // Not a regular file (like a ControlMaster socket): skipped, never opened for reading.
        #expect(mkfifo(ssh.appending(path: "cm-fifo").path, 0o600) == 0)
        let destination = tmp.url.appending(path: "out")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let result = try SSHFolderExporter(source: ssh).export(into: destination)
        #expect(result.files == ["conf.d/work", "config"])
        #expect(result.skipped == [], "nothing in it to back up")
        #expect(try String(contentsOf: result.folder.appending(path: "config"), encoding: .utf8) == "Host a\n  HostName a\n")
        let attributes = try FileManager.default.attributesOfItem(atPath: result.folder.appending(path: "config").path)
        #expect(attributes[.type] as? FileAttributeType == .typeRegular)
        #expect(try mode(result.folder.appending(path: "conf.d")) == 0o700)
    }

    @Test func exportNamesEveryFileTheBackupLacks() throws {
        let tmp = try TempDir()
        try tmp.file(".ssh/id_work", "key", permissions: 0o000)
        try tmp.file("dotfiles/conf.d/work", "Host w\n")
        try FileManager.default.createSymbolicLink(at: tmp.url.appending(path: ".ssh/conf.d"),
                                                   withDestinationURL: tmp.url.appending(path: "dotfiles/conf.d"))
        let config = try tmp.file("dotfiles/ssh_config", "Host a\n", permissions: 0o000)
        let result = try SSHFolderExporter(source: tmp.url.appending(path: ".ssh"), configFile: config,
                                           knownHostsFile: tmp.url.appending(path: "dotfiles/none")).export(into: tmp.url)
        #expect(result.files == [])
        #expect(result.skipped == [config.path, "conf.d", "id_work"])
    }

    @Test func exportRefusesAFolderInsideTheSourceAndNeverReplacesAnEarlierBackup() throws {
        let tmp = try TempDir()
        try tmp.file(".ssh/config", "Host a\n")
        let ssh = tmp.url.appending(path: ".ssh")
        #expect(throws: SSHExportError.destinationInsideSource) { try SSHFolderExporter(source: ssh).export(into: ssh) }
        #expect(throws: SSHExportError.sourceMissing(tmp.url.appending(path: "none").path)) {
            try SSHFolderExporter(source: tmp.url.appending(path: "none")).export(into: tmp.url)
        }
        let fixed = Date(timeIntervalSince1970: 1_800_000_000)
        let exporter = SSHFolderExporter(source: ssh, now: { fixed })
        let first = try exporter.export(into: tmp.url)
        let second = try exporter.export(into: tmp.url)
        #expect(first.folder != second.folder)
        #expect(second.folder.lastPathComponent.hasSuffix("_2"))
    }

    @Test func aKnownHostsFileAloneIsRecognizedByItsContent() throws {
        let tmp = try TempDir()
        let file = try tmp.file("Backups/20261201-101500-known_hosts", Self.knownHosts)
        let ssh = tmp.url.appending(path: "home/.ssh")
        let plan = SSHImporter(home: tmp.url.appending(path: "home"), destination: ssh).plan(source: file, into: .empty)
        #expect(plan.sourceConfig == nil)
        #expect(plan.hosts.isEmpty && plan.configReplacement == nil)
        #expect(plan.knownHostsToAdd.count == 1)
        #expect(plan.warnings.isEmpty)
    }

    @Test func anIncludeTargetThatDiffersOnThisMacFallsBackToAMerge() async throws {
        let tmp = try TempDir()
        let oldSSH = try await makeOldMac(tmp)
        let home = tmp.url.appending(path: "new")
        try tmp.file("new/.ssh/conf.d/work", "Host other\n")
        let plan = SSHImporter(home: home, destination: home.appending(path: ".ssh")).plan(source: oldSSH, into: .empty)
        #expect(plan.configReplacement == nil)
        #expect(plan.includeFiles.isEmpty)
        #expect(plan.warnings.contains(.settingsSkipped(2)))
    }

    @Test func aCustomConfigAndKnownHostsOutsideSshAreInTheBackup() throws {
        let tmp = try TempDir()
        try tmp.file(".ssh/config", "Include ~/dotfiles/ssh_config\n")
        try tmp.file(".ssh/known_hosts", "a ssh-ed25519 AAAA\n")
        let config = try tmp.file("dotfiles/ssh_config", "Host work\n  HostName w\n")
        let known = try tmp.file("dotfiles/known_hosts", "a ssh-ed25519 AAAA\nb ssh-ed25519 BBBB\n")
        let result = try SSHFolderExporter(source: tmp.url.appending(path: ".ssh"), configFile: config, knownHostsFile: known)
            .export(into: tmp.url)
        #expect(result.files == ["config", "known_hosts"])
        #expect(try String(contentsOf: result.folder.appending(path: "config"), encoding: .utf8) == "Host work\n  HostName w\n")
        #expect(try String(contentsOf: result.folder.appending(path: "known_hosts"), encoding: .utf8) == "a ssh-ed25519 AAAA\nb ssh-ed25519 BBBB\n")
        #expect(try mode(result.folder.appending(path: "config")) == 0o600)
    }
}

