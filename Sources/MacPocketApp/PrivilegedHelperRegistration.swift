import Foundation
import MacPocketCore
import ServiceManagement

/// Whether the privileged helper the setup wizard installed is enabled. Features other than fan control (the
/// network scan) check it here, so using them never creates the fan service or applies a saved fan profile.
enum PrivilegedHelperRegistration {
    /// Installation and authorization belong to the wizard; other features only reuse that service.
    @MainActor
    static func requireEnabled(_ registration: any HelperRegistration
                               = SMAppService.daemon(plistName: MacPocketHelperConstants.daemonPlistName)) throws {
        guard registration.status == .enabled else {
            throw NSError(domain: "MacPocket.Helper", code: 1, userInfo: [NSLocalizedDescriptionKey:
                String(localized: "Kurulum sihirbazındaki yardımcı servis şu anda etkin değil. Servis durumunu kurulum ekranından kontrol et.")])
        }
    }
}
