import Foundation
import SSHConfigKit

extension AppModel {
    /// ssh checks every file the saved config's Include lines read, as strictly as the config itself.
    private var permissionAudit: SSHPermissionAudit {
        let included = store.includeResolver.includeFileStates(of: store.savedDocument, rootFile: store.fileURL)
            .map { URL(filePath: $0.path) }
        return SSHPermissionAudit(sshDirectory: sshDirectory, configFile: store.fileURL, knownHostsFile: knownHosts.fileURL,
                                  includedFiles: included)
    }

    /// Re-checks the modes and owners of `~/.ssh`, the config and its Include files, known_hosts and the keys (a
    /// few `stat`s and key headers). Assigns only on change so observers see real changes only.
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

extension AppModel {
    /// Makes one private key owner-only, as ssh requires, by the banner's rule; then the banner and the host
    /// list hints are checked again. `value` is the IdentityFile text as written.
    func restrictKeyPermissions(_ value: String) {
        guard let url = KeyUsage.resolve(value, home: settings.homeDirectory) else { return }
        let changed = permissionAudit.restrictPrivateKey(url)
        refreshPermissions()
        invalidateLint()
        guard !changed else { return }
        AppLog.info(.edit, PermissionFixError(count: 1))
        errorMessage = String(localized: "SSH.permissions.fixFailed %@", defaultValue: "Şu öğelerin izinleri değiştirilemedi: \(url.lastPathComponent)")
    }
}

private struct PermissionFixError: Error {
    let count: Int
}
