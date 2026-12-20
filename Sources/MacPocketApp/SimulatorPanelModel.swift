import AppKit
import MacPocketCore
import MacPocketUI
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
        /// Two notices with the same text are still two events (each starts its own timer and announcement).
        let id = UUID()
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
    /// A load is running, the first one or a refresh of a list already on screen.
    private(set) var refreshing = false
    private(set) var inventory = SimulatorInventory(groups: [])
    /// Apps on each booted device, read after every load.
    private(set) var apps: [String: [SimulatorApp]] = [:]
    /// Devices with an action in flight; their buttons are disabled so nothing is sent twice.
    private(set) var busy: Set<String> = []
    /// Devices whose status bar MacPocket overrode in this session; simctl cannot be asked.
    private(set) var cleanStatusBar: Set<String> = []
    var notice: Notice?
    private(set) var recentURLs: [String]
    private(set) var savedPayloads: [String]

    /// Recordings outlive this model (it goes with the page); the row asks it whether its device is recording.
    let recordings: SimulatorRecordings

    private let controller: SimulatorController
    private let defaults: UserDefaults
    /// Where screenshots and recordings go.
    private let outputFolder: @MainActor () -> String
    private let reveal: @MainActor (String) -> Void
    /// Each load takes a number; a slower, older load that finishes later does not overwrite a newer one.
    private var loadGeneration = 0

    init(controller: SimulatorController = SimulatorController(), defaults: UserDefaults = .standard,
         recordings: SimulatorRecordings = .shared,
         outputFolder: @escaping @MainActor () -> String = SimulatorPanelModel.desktopFolder,
         reveal: @escaping @MainActor (String) -> Void = { path in
             NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
         }) {
        self.controller = controller
        self.defaults = defaults
        self.recordings = recordings
        self.outputFolder = outputFolder
        self.reveal = reveal
        recentURLs = defaults.stringArray(forKey: Self.recentURLsKey) ?? []
        savedPayloads = defaults.stringArray(forKey: Self.savedPayloadsKey) ?? []
    }

    var isLoading: Bool { phase == .loading }

    /// Reads the device list, then the apps of booted devices. `appsOf` limits the app lists read again to one device
    /// (the one an action just changed); the others keep what was read before.
    func load(appsOf udid: String? = nil) async {
        loadGeneration += 1
        let generation = loadGeneration
        if phase != .loaded { phase = .loading }
        refreshing = true
        defer { if generation == loadGeneration { refreshing = false } }
        do {
            let inventory = try await controller.inventory()
            guard generation == loadGeneration else { return }
            self.inventory = inventory
            phase = .loaded
            let booted = inventory.devices.filter(\.isBooted)
            let stale = udid.map { udid in booted.filter { $0.udid == udid || apps[$0.udid] == nil } } ?? booted
            await loadApps(for: stale, keeping: Set(booted.map(\.udid)), generation: generation)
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

    /// Reads the apps of `devices`; the lists of the other booted devices in `keeping` stay as they are.
    private func loadApps(for devices: [SimulatorDevice], keeping booted: Set<String>, generation: Int) async {
        var result = apps.filter { booted.contains($0.key) }
        var failures: [String] = []
        for device in devices {
            do {
                result[device.udid] = try await controller.apps(on: device.udid)
            } catch .cancelled {
                return
            } catch {
                result[device.udid] = []
                failures.append(String(localized: "“\(device.name)” uygulama listesi okunamadı: \(error.localizedDescription)"))
            }
        }
        guard generation == loadGeneration else { return }
        apps = result
        cleanStatusBar.formIntersection(booted)
        if !failures.isEmpty { notice = Notice(text: failures.joined(separator: "\n"), tone: .warning) }
    }

    func userApps(on device: SimulatorDevice) -> [SimulatorApp] { (apps[device.udid] ?? []).filter(\.isUser) }

    /// Runs one action; the list is read again afterwards so the row shows the new state. True when simctl did it.
    @discardableResult
    func perform(_ action: SimulatorAction, on device: SimulatorDevice) async -> Bool {
        guard busy.insert(device.udid).inserted else {
            notice = Notice(text: String(localized: "“\(device.name)” için önceki işlem sürüyor; bitince yeniden dene."), tone: .warning)
            return false
        }
        defer { busy.remove(device.udid) }
        var succeeded = false
        do {
            try await controller.perform(action, on: device.udid)
            succeeded = true
            notice = Notice(text: success(action, device), tone: .success)
            switch action {
            case .overrideStatusBar: cleanStatusBar.insert(device.udid)
            case .clearStatusBar: cleanStatusBar.remove(device.udid)
            case .openURL(let url): remember(url: url)
            case .boot: openSimulatorApp()
            default: break
            }
        } catch .cancelled {
            return false
        } catch {
            notice = Notice(text: error.localizedDescription, tone: .warning)
        }
        await load(appsOf: device.udid)
        return succeeded
    }

    func dismissNotice() { notice = nil }

    static let desktopFolder: @MainActor () -> String = {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path ?? NSHomeDirectory() + "/Desktop"
    }

    /// Saves a PNG of the screen on the Desktop and shows it in Finder.
    func takeScreenshot(of device: SimulatorDevice, now: Date = Date()) async {
        let path = SimulatorRecordingFile.path(in: outputFolder(), deviceName: device.name, kind: "png", date: now)
        if await perform(.screenshot(path: path), on: device) { reveal(path) }
    }

    /// Saves the screen in light and in dark on the Desktop and shows them in Finder; the device keeps its appearance.
    func takeLightAndDarkScreenshots(of device: SimulatorDevice, now: Date = Date()) async {
        guard busy.insert(device.udid).inserted else {
            notice = Notice(text: String(localized: "“\(device.name)” için önceki işlem sürüyor; bitince yeniden dene."), tone: .warning)
            return
        }
        defer { busy.remove(device.udid) }
        let folder = outputFolder()
        let light = SimulatorRecordingFile.path(in: folder, deviceName: device.name + " light", kind: "png", date: now)
        let dark = SimulatorRecordingFile.path(in: folder, deviceName: device.name + " dark", kind: "png", date: now)
        do {
            try await controller.screenshotsInBothAppearances(on: device.udid, lightPath: light, darkPath: dark)
            notice = Notice(text: String(localized: "Açık ve koyu ekran görüntüleri Masaüstü’ne kaydedildi."), tone: .success)
            reveal(dark)
        } catch .cancelled {
            return
        } catch {
            notice = Notice(text: error.localizedDescription, tone: .warning)
        }
    }

    func setLocation(_ text: String, on device: SimulatorDevice) async {
        guard let location = SimulatorLocation.parse(text) else {
            notice = Notice(text: String(localized: "Konum geçerli değil; ayarlanmadı."), tone: .warning)
            return
        }
        await perform(.setLocation(location), on: device)
    }

    func isRecording(_ device: SimulatorDevice) -> Bool { recordings.recording(device.udid) != nil }

    /// Starts recording the screen into a movie on the Desktop.
    func startRecording(_ device: SimulatorDevice) async {
        do {
            _ = try await recordings.start(device, folder: outputFolder())
            notice = Notice(text: String(localized: "“\(device.name)” kaydediliyor. Bitirmek için Kaydı Durdur’u seç."), tone: .accent)
        } catch {
            notice = Notice(text: error.message, tone: .warning)
        }
    }

    /// Says how a recording that ended on its own went.
    func recordingEnded(_ ended: SimulatorRecordings.Ended) {
        notice = ended.saved
            ? Notice(text: String(localized: "“\(ended.deviceName)” kaydı bitti; dosya Masaüstü’nde."), tone: .accent)
            : Notice(text: String(localized: "“\(ended.deviceName)” kaydı yarıda kaldı ya da başlamadı; dosya oluşmadı."), tone: .warning)
    }

    /// Stops the recording, waits for the file and shows it in Finder.
    func stopRecording(_ device: SimulatorDevice) async {
        guard let (recording, saved) = await recordings.stop(device.udid) else { return }
        if saved {
            notice = Notice(text: String(localized: "Kayıt Masaüstü’ne kaydedildi."), tone: .success)
            reveal(recording.path)
        } else {
            notice = Notice(text: String(localized: "Kayıt düzgün bitmedi; dosya eksik olabilir ya da açılmayabilir."), tone: .warning)
        }
    }

    func sendPush(_ text: String, bundleID: String, to device: SimulatorDevice) async {
        guard case .success(let payload) = SimulatorInput.pushPayload(text) else {
            notice = Notice(text: String(localized: "Bildirim içeriği geçerli değil; gönderilmedi."), tone: .warning)
            return
        }
        rememberPayload(text)
        await perform(.push(bundleID: bundleID, payload: payload), on: device)
    }

    func openDataFolder(of app: SimulatorApp, on device: SimulatorDevice) async {
        do {
            let path = try await controller.dataContainer(of: app.bundleID, on: device.udid)
            if !NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true)) {
                notice = Notice(text: String(localized: "Uygulama verisi klasörü açılamadı."), tone: .warning)
            }
        } catch {
            notice = Notice(text: error.localizedDescription, tone: .warning)
        }
    }

    func revealDeviceFolder(_ device: SimulatorDevice) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: device.deviceFolder, isDirectory: true)])
    }

    /// `simctl boot` starts the device without a window; Simulator.app shows it.
    private func openSimulatorApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iphonesimulator") else {
            notice = Notice(text: String(localized: "Aygıt açıldı ama Simulator uygulaması bulunamadı; penceresini göremezsin."), tone: .warning)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] _, error in
            guard let error else { return }
            let text = String(localized: "Simulator uygulaması açılamadı: \(error.localizedDescription)")
            Task { @MainActor in self?.notice = Notice(text: text, tone: .warning) }
        }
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
        case .screenshot: String(localized: "Ekran görüntüsü Masaüstü’ne kaydedildi.")
        case .appearance(let dark): dark ? String(localized: "“\(name)” koyu görünüme geçti.") : String(localized: "“\(name)” açık görünüme geçti.")
        case .setLocation: String(localized: "“\(name)” konumu ayarlandı.")
        case .clearLocation: String(localized: "“\(name)” konumu sıfırlandı.")
        case .erase: String(localized: "“\(name)” silindi ve fabrika durumuna döndü.")
        case .delete: String(localized: "“\(name)” silindi.")
        }
    }
}
