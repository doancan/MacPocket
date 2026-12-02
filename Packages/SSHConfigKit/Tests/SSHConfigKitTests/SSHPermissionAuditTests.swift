import Foundation
import Testing
@testable import SSHConfigKit

struct SSHPermissionAuditTests {
    private static let privateKey = "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmU=\n-----END OPENSSH PRIVATE KEY-----\n"

    private func mode(_ url: URL) throws -> Int {
        try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) & 0o7777
    }

    private func audit(_ ssh: URL) -> SSHPermissionAudit {
        SSHPermissionAudit(sshDirectory: ssh, configFile: ssh.appending(path: "config"), knownHostsFile: ssh.appending(path: "known_hosts"))
    }

    @Test func findsAndFixesWhatSshCaresAbout() throws {
        let tmp = try TempDir()
        let ssh = tmp.url.appending(path: ".ssh")
        try tmp.file(".ssh/config", "Host a\n", permissions: 0o644)
        try tmp.file(".ssh/id_ed25519", Self.privateKey, permissions: 0o644)
        try tmp.file(".ssh/id_ed25519.pub", "ssh-ed25519 AAAA\n", permissions: 0o666)
        try tmp.file(".ssh/known_hosts", "", permissions: 0o664)
        try tmp.file(".ssh/notes.txt", "", permissions: 0o666)   // not ssh's business
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ssh.path)

        let issues = audit(ssh).issues()
        let found = Dictionary(uniqueKeysWithValues: issues.map { ($0.url.lastPathComponent, $0.problem) })
        #expect(found == [
            ".ssh": .tooOpen(mode: 0o755, fixed: 0o700),
            "config": .tooOpen(mode: 0o644, fixed: 0o600),
            "id_ed25519": .tooOpen(mode: 0o644, fixed: 0o600),
            "id_ed25519.pub": .tooOpen(mode: 0o666, fixed: 0o644),
            "known_hosts": .tooOpen(mode: 0o664, fixed: 0o644),
        ])
        #expect(issues.first { $0.url.lastPathComponent == "id_ed25519" }?.kind == .privateKey)

        #expect(audit(ssh).fix(issues).isEmpty)
        #expect(try mode(ssh) == 0o700)
        #expect(try mode(ssh.appending(path: "config")) == 0o600)
        #expect(try mode(ssh.appending(path: "id_ed25519")) == 0o600)
        #expect(try mode(ssh.appending(path: "id_ed25519.pub")) == 0o644)
        #expect(try mode(ssh.appending(path: "known_hosts")) == 0o644)
        #expect(try mode(ssh.appending(path: "notes.txt")) == 0o666)   // untouched
        #expect(audit(ssh).issues().isEmpty)
    }

    @Test func aSafeSetupHasNoIssues() throws {
        let tmp = try TempDir()
        try tmp.file(".ssh/config", "Host a\n", permissions: 0o600)
        try tmp.file(".ssh/id_ed25519", Self.privateKey, permissions: 0o600)
        try tmp.file(".ssh/id_ed25519.pub", "x\n", permissions: 0o644)
        try tmp.file(".ssh/known_hosts", "", permissions: 0o600)
        let ssh = tmp.url.appending(path: ".ssh")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ssh.path)
        #expect(audit(ssh).issues().isEmpty)
    }

    @Test func symlinksAreNeverCheckedOrChanged() throws {
        let tmp = try TempDir()
        let outside = try tmp.file("dotfiles/id_shared", Self.privateKey, permissions: 0o644)
        let outsideConfig = try tmp.file("dotfiles/ssh_config", "Host a\n", permissions: 0o644)
        let ssh = tmp.url.appending(path: ".ssh")
        try FileManager.default.createDirectory(at: ssh, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.createSymbolicLink(at: ssh.appending(path: "id_shared"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: ssh.appending(path: "config"), withDestinationURL: outsideConfig)
        #expect(audit(ssh).issues().isEmpty)

        // An item that became a symlink after the audit is not followed by the fix either.
        let stale = PermissionIssue(url: ssh.appending(path: "id_shared"), kind: .privateKey, problem: .tooOpen(mode: 0o644, fixed: 0o600))
        #expect(audit(ssh).fix([stale]) == [stale])
        #expect(try mode(outside) == 0o644)
    }

    @Test func wrongOwnerIsReportedButNotFixable() throws {
        let tmp = try TempDir()
        try tmp.file(".ssh/config", "Host a\n", permissions: 0o600)
        let ssh = tmp.url.appending(path: ".ssh")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ssh.path)
        let issues = SSHPermissionAudit(sshDirectory: ssh, configFile: ssh.appending(path: "config"),
                                        knownHostsFile: ssh.appending(path: "known_hosts"), uid: getuid() + 1).issues()
        #expect(issues.map(\.problem) == [.wrongOwner, .wrongOwner])
        #expect(issues.allSatisfy { !$0.isFixable })
    }

    @Test func aCustomConfigOutsideSshIsChecked() throws {
        let tmp = try TempDir()
        let custom = try tmp.file("work/config", "Host a\n", permissions: 0o666)
        let ssh = tmp.url.appending(path: ".ssh")
        let issues = SSHPermissionAudit(sshDirectory: ssh, configFile: custom, knownHostsFile: ssh.appending(path: "known_hosts")).issues()
        #expect(issues.map(\.kind) == [.config])
        #expect(issues.map(\.problem) == [.tooOpen(mode: 0o666, fixed: 0o600)])
    }
}

struct KnownHostsMergeTests {
    @Test func addsOnlyMissingLinesOnceAndKeepsTheRest() {
        let ours = "a ssh-ed25519 AAAA\n# comment\n"
        let theirs = "a ssh-ed25519 AAAA\n\nb ssh-ed25519 BBBB\n# theirs\nb ssh-ed25519 BBBB\n  c ssh-rsa CCCC  \n"
        let added = KnownHostsMerge.linesToAdd(from: theirs, into: ours)
        #expect(added == ["b ssh-ed25519 BBBB", "c ssh-rsa CCCC"])
        #expect(KnownHostsMerge.appending(added, to: "x") == "x\nb ssh-ed25519 BBBB\nc ssh-rsa CCCC\n")
        #expect(KnownHostsMerge.appending([], to: "x") == "x")
    }
}
