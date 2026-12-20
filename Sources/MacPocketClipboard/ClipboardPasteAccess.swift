import Foundation

/// Whether macOS lets MacPocket read what other apps copy (System Settings › Privacy & Security › Paste from Other
/// Apps). Clipboard history reads in the background, so only `allowed` lets it record.
package enum ClipboardPasteAccess: Equatable, Sendable {
    case allowed
    /// macOS asks before every read: recording would raise an alert for every copy.
    case asksEveryTime
    case denied

    /// The system's per-app setting, as `NSPasteboard.AccessBehavior` reports it.
    enum SystemBehavior: Sendable {
        /// MacPocket never triggered the system's alert; reading works as before (macOS may ask once).
        case notAskedYet
        case ask, alwaysAllow, alwaysDeny
    }

    init(_ behavior: SystemBehavior) {
        switch behavior {
        case .notAskedYet, .alwaysAllow: self = .allowed
        case .ask: self = .asksEveryTime
        case .alwaysDeny: self = .denied
        }
    }

    var canReadInBackground: Bool { self == .allowed }
}
