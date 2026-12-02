import Foundation
import SSHConfigKit

extension AppModel {
    private var permissionAudit: SSHPermissionAudit {
        SSHPermissionAudit(sshDirectory: sshDirectory, configFile: store.fileURL, knownHostsFile: knownHosts.fileURL)
    }

    /// Re-checks the modes and owners of `~/.ssh`, the config, known_hosts and the keys (a few `lstat`s and key
    /// headers). Assigns only on change so observers see real changes only.
    func refreshPermissions() {
        let issues = permissionAudit.issues()
        if issues != permissionIssues { permissionIssues = issues }
    }

    /// `chmod`s the fixable items the last check listed (nothing else), then checks again.
    func fixPermissions() {
        let failed = permissionAudit.fix(permissionIssues.filter(\.isFixable))
        refreshPermissions()
        invalidateLint()   // key permission hints in the host list
        if !failed.isEmpty {
            let names = failed.map(\.url.lastPathComponent).joined(separator: ", ")
            AppLog.info(.edit, PermissionFixError(count: failed.count))
            errorMessage = String(localized: "SSH.permissions.fixFailed %@", defaultValue: "Şu öğelerin izinleri değiştirilemedi: \(names)")
        }
    }
}

private struct PermissionFixError: Error {
    let count: Int
}
