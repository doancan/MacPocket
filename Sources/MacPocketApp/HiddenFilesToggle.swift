import Foundation
import MacPocketCore
import Observation

/// The state behind the Quick Settings tile's "Gizli dosya ve klasörler" switch: the Finder preference, whether a change is
/// being applied, and why the last one failed. The tile used to read the preference once when it was created, throw
/// every failure away, and force unwrap the setting lookup.
@MainActor @Observable
final class HiddenFilesToggle {
    private(set) var isOn: Bool
    private(set) var applying = false
    private(set) var failure: String?
    @ObservationIgnored private let service: HiddenSettingsService
    @ObservationIgnored private let setting: HiddenSetting

    init(service: HiddenSettingsService = HiddenSettingsService(), setting: HiddenSetting) {
        self.service = service
        self.setting = setting
        isOn = service.state(of: setting).value == .bool(true)
    }

    /// Re-reads the preference: Terminal, ⇧⌘. in Finder or another tool may have changed it since.
    func reload() {
        guard !applying else { return }
        isOn = service.state(of: setting).value == .bool(true)
    }

    /// Writes the preference and restarts Finder. A second tap while one is in flight does nothing.
    func set(_ on: Bool) async {
        guard !applying else { return }
        applying = true
        failure = nil
        isOn = on
        defer { applying = false }
        do {
            let report = try await service.apply([.set(id: setting.id, value: .bool(on))])
            if !report.failed.isEmpty {
                failure = String(localized: "Ayar kaydedilemedi.")
            } else if !report.restartFailures.isEmpty {
                failure = String(localized: "Ayar kaydedildi ama Finder yeniden başlatılamadı; değişiklik Finder yeniden açılınca görünür.")
            }
        } catch {
            failure = error.localizedDescription
        }
        // Show what is really stored, which is not what was asked for when the write failed.
        isOn = service.state(of: setting).value == .bool(true)
    }
}
