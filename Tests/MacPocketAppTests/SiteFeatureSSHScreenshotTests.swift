import MacPocketTestSupport
import MacPocketUI
import SSHConfigKit
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketSSH

/// SSH Yöneticisi for the site: an isolated home with made-up hosts (documentation addresses), the app's own fixture
/// builder for the model, and no real ~/.ssh or connection.
@MainActor
final class SiteSSHShotTests: SiteFeatureShotCase {
    private func isolatedHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: "site-ssh-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        // The fixture builder keeps a config that is already there.
        try """
        # group: Development
        Host web-staging
          HostName 192.0.2.10
          User deploy
          Port 22
        # group: Development
        Host build-server
          HostName 192.0.2.24
          User builder
          Port 22
        # group: Production
        Host bastion
          HostName 192.0.2.5
          User ops
          Port 22
        # group: Production
        Host db-primary
          HostName 192.0.2.40
          User admin
          Port 22
          ProxyJump bastion
        # group: Production
        Host api-1
          HostName 192.0.2.51
          User deploy
          Port 22
          ProxyJump bastion
        Host *
          ServerAliveInterval 30

        """.write(to: home.appending(path: "ssh_config"), atomically: true, encoding: .utf8)
        // ssh refuses files others can write: keep the fixture clean so no permission warning is drawn.
        for (path, mode) in [("ssh_config", 0o600), (".ssh", 0o700)] {
            try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: home.appending(path: path).path)
        }
        return home
    }

    func testHosts() async throws {
        let home = try isolatedHome()
        let fixture = SSHRuntimeAudit.makeFixture(home: home)
        let runtime = SSHRuntime(model: fixture.model, navigationDefaults: fixture.defaults)
        let model = runtime.model
        model.selection = .host(alias: "db-primary", occurrence: 0)
        try await Task.sleep(for: .milliseconds(600))
        try page("ssh-hosts", page: .ssh, height: 780) {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                PocketPageHeading(title: "SSH Yöneticisi", subtitle: "Sunucular, anahtarlar ve SSH yapılandırması.", icon: PocketPage.ssh.icon)
                SSHWorkspaceView(runtime: runtime)
                    .clipShape(RoundedRectangle(cornerRadius: PocketRadius.large))
            }
            .padding(PocketSpacing.page)
        }
    }

    func testRestoreReport() async throws {
        let home = try isolatedHome()
        let fixture = SSHRuntimeAudit.makeFixture(home: home)
        let model = SSHRuntime(model: fixture.model, navigationDefaults: fixture.defaults).model
        let backup = home.appending(path: "backup", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        try "Host app\n  HostName 192.0.2.30\nHost files\n  HostName 192.0.2.31\n".write(to: backup.appending(path: "config"), atomically: true, encoding: .utf8)
        await model.beginImport(from: backup)
        let plan = try XCTUnwrap(model.importPlan)
        let ssh = home.appending(path: ".ssh")
        model.restoreReport = RestoreReport(
            keys: [RestoreReport.Key(name: "id_ed25519", url: ssh.appending(path: "id_ed25519"), status: .matches),
                   RestoreReport.Key(name: "id_work", url: ssh.appending(path: "id_work"), status: .needsPassphrase)],
            aliases: ["app", "files"],
            hostChecks: [HostCheck(alias: "app", outcome: .valid), HostCheck(alias: "files", outcome: .valid)],
            configReplaced: false, knownHostsAdded: 12, isChecking: false)
        try shoot("ssh-restore-report", width: 580, height: 760) { ImportSheet(model: model, plan: plan) }
    }
}
