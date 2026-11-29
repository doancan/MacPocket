import Foundation

/// Entries macOS itself protects: the `SF_RESTRICTED` flag (System Integrity Protection) and
/// `UF_DATAVAULT` (data vaults). Not even root can remove them, so sizing or offering them overstates what
/// a clean-up can free and makes an administrator delete half-fail.
///
/// The check is generic for "remove the contents of" rows. That is safe because only the system sets these
/// flags: a user cannot set `SF_RESTRICTED` without disabling SIP, and `UF_DATAVAULT` is applied by macOS to
/// its own containers, so a file the user could delete never carries them.
enum SystemDataProtection {
    typealias FlagReader = @Sendable (_ path: String) -> UInt32?

    static let protectedFlags = UInt32(SF_RESTRICTED) | UInt32(UF_DATAVAULT)

    static func isProtected(flags: UInt32) -> Bool { flags & protectedFlags != 0 }

    /// The `lstat` flags of the entry itself; nil when it cannot be read.
    static let lstatFlags: FlagReader = { path in
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_flags : nil
    }

    /// Direct children of `directory` that are protected. An unreadable entry is not reported: it fails to
    /// size or remove on its own and is already counted as inaccessible.
    static func protectedChildren(of directory: String, flags: FlagReader = lstatFlags) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
        return Set(names.map { directory + "/" + $0 }.filter { path in flags(path).map(isProtected(flags:)) ?? false })
    }
}
