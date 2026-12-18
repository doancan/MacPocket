import Darwin
import Foundation

/// What the "Geçici dosyalar" row leaves in the user's temporary folder however old it looks. A running app's Unix
/// socket keeps the modification time it had when the app started, so an app open for more than three days would
/// otherwise lose its single-instance or helper socket; the Metro caches belong to their own row.
enum TemporaryFolderRules {
    /// True for a Metro cache, a socket, or a folder holding one anywhere inside; also for a folder that cannot be
    /// read to the end, since what it holds is unknown.
    static func isLeftAlone(_ path: String) -> Bool {
        if SystemDataToolchainRules.isMetroCacheName((path as NSString).lastPathComponent) { return true }
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        switch info.st_mode & S_IFMT {
        case S_IFSOCK: return true
        case S_IFDIR: return folderHoldsSocketOrCannotBeRead(path)
        default: return false
        }
    }

    private static func folderHoldsSocketOrCannotBeRead(_ path: String) -> Bool {
        var unreadable = false
        guard let walker = FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: [.fileResourceTypeKey],
                                                          options: [], errorHandler: { _, _ in unreadable = true; return false }) else { return true }
        for case let url as URL in walker {
            guard let type = try? url.resourceValues(forKeys: [.fileResourceTypeKey]).fileResourceType else { return true }
            if type == .socket { return true }
        }
        return unreadable
    }
}
