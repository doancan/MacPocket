import AppKit
import MacPocketCore
import Observation

/// State of Geliştirici › Simülatörler: the device list, what is running, and the URLs and push payloads the person
/// reuses.
@MainActor
@Observable
final class SimulatorPanelModel {
    enum Phase: Equatable {
        case idle, loading, loaded, toolMissing
        case failed(String)
    }

    struct Notice: Equatable {
        let text: String
        let tone: PocketTone
    }

    static let recentURLsKey = "MacPocket.developer.simulators.recentURLs"
    static let savedPayloadsKey = "MacPocket.developer.simulators.savedPushPayloads"
    static let defaultPayload = """
    {
      "aps": {
        "alert": { "title": "MacPocket", "body": "Test bildirimi" },
        "sound": "default"
      }
    }
    """

    private(set) var phase = Phase.idle
    private(set) var inventory = SimulatorInventory(groups: [])
    /// Apps on each booted device, read after every load.
    private(set) var apps: [String: [SimulatorApp]] = [:]
    /// Devices with an action in flight; their buttons are disabled so nothing is sent twice.
    private(set) var busy: Set<String> = []
    private(set) var deletingUnavailable = false
    /// Devices whose status bar MacPocket overrode in this session; simctl cannot be asked.
    private(set) var cleanStatusBar: Set<String> = []
    var notice: Notice?
    private(set) var recentURLs: [String]
    private(set) var savedPayloads: [String]

    private let controller: SimulatorController
    private let defaults: UserDefaults
    /// Each load takes a number; a slower, older load that finishes later does not overwrite a newer one.
    private var loadGeneration = 0

    init(controller: SimulatorController = SimulatorController(), defaults: UserDefaults = .standard) {
        self.controller = controller
        self.defaults = defaults
        recentURLs = defaults.stringArray(forKey: Self.recentURLsKey) ?? []
        savedPayloads = defaults.stringArray(forKey: Self.savedPayloadsKey) ?? []
    }

    var isLoading: Bool { phase == .loading }

    func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        if phase != .loaded { phase = .loading }
        do {
            let inventory = try await controller.inventory()
            guard generation == loadGeneration else { return }
            self.inventory = inventory
            phase = .loaded
            await loadApps(for: inventory.devices.filter(\.isBooted), generation: generation)
        } catch .cancelled {
            if phase == .loading { phase = .idle }
        } catch .toolMissing {
            guard generation == loadGeneration else { return }
            phase = .toolMissing
        } catch {
            guard generation == loadGeneration else { return }
            // A refresh that fails keeps the list on screen and says why.
            if phase == .loaded {
                notice = Notice(text: error.localizedDescription, tone: .warning)
            } else {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func loadApps(for devices: [SimulatorDevice], generation: Int) async {
        var result: [String: [SimulatorApp]] = [:]
        for device in devices {
            result[device.udid] = (try? await controller.apps(on: device.udid)) ?? []
        }
        guard generation == loadGeneration else { return }
        apps = result
        cleanStatusBar.formIntersection(devices.map(\.udid))
    }

    func userApps(on device: SimulatorDevice) -> [SimulatorApp] { (apps[device.udid] ?? []).filter(\.isUser) }

    /// Runs one action; the list is read again afterwards so the row shows the new state.
    func perform(_ action: SimulatorAction, on device: SimulatorDevice) async {
        guard busy.insert(device.udid).inserted else { return }
        defer { busy.remove(device.udid) }
        do {
            try await controller.perform(action, on: device.udid)
            notice = Notice(text: success(action, device), tone: .success)
            switch action {
            case .overrideStatusBar: cleanStatusBar.insert(device.udid)
            case .clearStatusBar: cleanStatusBar.remove(device.udid)
            case .openURL(let url): remember(url: url)
            case .boot: openSimulatorApp()
            default: break
            }
        } catch .cancelled {
            return
        } catch {
            notice = Notice(text: error.localizedDescription, tone: .warning)
        }
        await load()
    }

    func sendPush(_ text: String, bundleID: String, to device: SimulatorDevice) async {
        guard case .success(let payload) = SimulatorInput.pushPayload(text) else { return }
        rememberPayload(text)
        await perform(.push(bundleID: bundleID, payload: payload), on: device)
    }

    /// Deletes the unavailable devices the person confirmed; simctl is asked again before each one.
    func deleteUnavailable(_ devices: [SimulatorDevice]) async {
        guard !deletingUnavailable, !devices.isEmpty else { return }
        deletingUnavailable = true
        defer { deletingUnavailable = false }
        do {
            notice = Self.removalNotice(try await controller.deleteUnavailable(devices.map(\.udid)))
        } catch {
            notice = Notice(text: error.localizedDescription, tone: .warning)
        }
        await load()
    }

    /// One line of counts, then a line for every device that was skipped or failed, with the reason.
    static func removalNotice(_ results: [SimulatorRemovalResult]) -> Notice {
        var done = 0, skipped = 0, failed = 0
        var details: [String] = []
        for result in results {
            switch result.outcome {
            case .done: done += 1
            case .skipped(let reason):
                skipped += 1
                details.append(String(localized: "\(result.name) atlandı: \(reason)"))
            case .failed(let reason):
                failed += 1
                details.append(String(localized: "\(result.name) silinemedi: \(reason)"))
            }
        }
        let summary = String(localized: "Silinen: \(done) · Atlanan: \(skipped) · Başarısız: \(failed)")
        return Notice(text: ([summary] + details).joined(separator: "\n"), tone: done == results.count ? .success : .warning)
    }

    func openDataFolder(of app: SimulatorApp, on device: SimulatorDevice) async {
        do {
            let path = try await controller.dataContainer(of: app.bundleID, on: device.udid)
            NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
        } catch {
            notice = Notice(text: error.localizedDescription, tone: .warning)
        }
    }

    func revealDeviceFolder(_ device: SimulatorDevice) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: device.deviceFolder, isDirectory: true)])
    }

    /// `simctl boot` starts the device without a window; Simulator.app shows it.
    private func openSimulatorApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iphonesimulator") else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
    }

    func remember(url: String) {
        recentURLs = RecentValues.adding(url, to: recentURLs)
        defaults.set(recentURLs, forKey: Self.recentURLsKey)
    }

    func forgetRecentURLs() {
        recentURLs = []
        defaults.removeObject(forKey: Self.recentURLsKey)
    }

    private func rememberPayload(_ text: String) {
        savedPayloads = RecentValues.adding(text, to: savedPayloads, limit: 5)
        defaults.set(savedPayloads, forKey: Self.savedPayloadsKey)
    }

    private func success(_ action: SimulatorAction, _ device: SimulatorDevice) -> String {
        let name = device.name
        return switch action {
        case .boot: String(localized: "“\(name)” açıldı.")
        case .shutdown: String(localized: "“\(name)” kapatıldı.")
        case .openURL: String(localized: "Bağlantı “\(name)” üzerinde açıldı.")
        case .push: String(localized: "Bildirim “\(name)” aygıtına gönderildi.")
        case .resetPrivacy(nil): String(localized: "“\(name)” üzerindeki tüm uygulamaların gizlilik izinleri sıfırlandı.")
        case .resetPrivacy: String(localized: "Uygulamanın gizlilik izinleri sıfırlandı.")
        case .overrideStatusBar: String(localized: "“\(name)” durum çubuğu ekran görüntüsüne hazır: 9:41, tam pil, tam sinyal.")
        case .clearStatusBar: String(localized: "“\(name)” durum çubuğu gerçek değerlere döndü.")
        case .erase: String(localized: "“\(name)” silindi ve fabrika durumuna döndü.")
        case .delete: String(localized: "“\(name)” silindi.")
        }
    }
}
