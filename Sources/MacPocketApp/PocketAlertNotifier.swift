import Foundation
import MacPocketCore
import MacPocketProcesses
import MacPocketUI
import UserNotifications

/// Optional system notifications for low disk space, serious thermal state, critical memory pressure,
/// sustained CPU load, low battery and a high sensor temperature (Settings → Monitoring). Conditions are checked on every monitoring
/// refresh; each alert is sent at most once per hour. The CPU alert waits for the name of what keeps the CPU busy, which
/// takes one more refresh.
@MainActor
final class PocketAlertNotifier {
    private var limiter = ResourceAlertLimiter()
    private var cpuStreak = SustainedThreshold()
    private var waitingCPUAlert: (reading: ResourceAlertReading, settings: ResourceAlertSettings)?
    private let defaults: UserDefaults
    private let deliver: (@MainActor ([UNNotificationRequest]) -> Void)?

    /// - Parameter deliver: replaces Notification Center in tests.
    init(defaults: UserDefaults = .standard, deliver: (@MainActor ([UNNotificationRequest]) -> Void)? = nil) {
        self.defaults = defaults
        self.deliver = deliver
    }

    /// UserNotifications needs a real app bundle; `swift run` builds have none.
    static var isAvailable: Bool { Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil }

    func evaluate(_ snapshot: SystemSnapshot) {
        var settings = ResourceAlertSettings.load(from: defaults)
        let temperature = MenuBarThresholds.temperatureAlert(MenuBarSettingsStore.shared.preferences.settings(for: .power))
        settings.temperatureCelsius = temperature.critical
        // The streak is tracked even while the alert is off, so turning it on doesn't restart the clock.
        let cpuHigh = cpuStreak.update(snapshot.cpuTotalPercent, threshold: settings.cpuPercent, at: snapshot.capturedAt)
        guard !settings.enabled.isEmpty, deliver != nil || Self.isAvailable else { return }
        let reading = ResourceAlertReading(snapshot, cpuHighDuration: cpuHigh, temperatureSensor: temperature.sensorName)
        let due = limiter.admit(reading.triggered(settings), now: snapshot.capturedAt)
        if due.contains(.sustainedCPU) { waitingCPUAlert = (reading, settings) }
        send(due.filter { $0 != .sustainedCPU }.map { Self.request(for: $0, reading: reading, settings: settings) })
    }

    var waitsForCPUCause: Bool { waitingCPUAlert != nil }

    /// Sends the CPU alert that waits, if one does.
    /// - Parameter cause: nil when nothing was measured or nobody has a clear share; the alert then names nobody.
    func sendWaitingCPUAlert(cause: CPUCause?) {
        guard let (reading, settings) = waitingCPUAlert else { return }
        waitingCPUAlert = nil
        send([Self.request(for: .sustainedCPU, reading: reading, settings: settings, cpuCause: cause)])
    }

    private func send(_ requests: [UNNotificationRequest]) {
        guard !requests.isEmpty else { return }
        if let deliver { deliver(requests); return }
        Task {
            let center = UNUserNotificationCenter.current()
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else { return }
            for request in requests { try? await center.add(request) }
        }
    }

    /// Asked when the user turns an alert on. Returns whether notifications are allowed.
    static func requestAuthorization() async -> Bool {
        guard isAvailable else { return false }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func authorizationDenied() async -> Bool {
        guard isAvailable else { return false }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    private static func request(for kind: ResourceAlertKind, reading: ResourceAlertReading,
                                settings: ResourceAlertSettings, cpuCause: CPUCause? = nil) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        switch kind {
        case .lowDisk:
            content.title = String(localized: "Disk alanı azaldı")
            let free = pocketPercent(reading.diskFreePercent ?? 0)
            content.body = String(localized: "Başlangıç diskinde yalnız \(free) boş alan kaldı. Disk Analizi veya Temizlik ile yer açabilirsin.")
        case .thermal:
            content.title = String(localized: "Mac çok ısındı")
            content.body = String(localized: "Termal durum ciddi seviyede; macOS performansı kısabilir. Yoğun işleri azaltmayı dene.")
        case .memoryPressure:
            content.title = String(localized: "Bellek baskısı kritik")
            content.body = String(localized: "Bellek tükenmek üzere. Kullanmadığın uygulamaları kapatmak Mac’i rahatlatır.")
        case .sustainedCPU:
            content.title = String(localized: "İşlemci uzun süredir yoğun")
            let limit = pocketPercent(settings.cpuPercent)
            content.body = if let cpuCause {
                String(localized: "İşlemci kullanımı \(settings.cpuMinutes) dakikadır \(limit) üzerinde. En çok: \(cpuCause.summary).")
            } else {
                String(localized: "İşlemci kullanımı \(settings.cpuMinutes) dakikadır \(limit) üzerinde. Görev Yöneticisi’nden en çok tüketen süreçlere bakabilirsin.")
            }
        case .lowBattery:
            content.title = String(localized: "Pil azaldı")
            content.body = String(localized: "Pil \(pocketPercent(reading.batteryPercent ?? 0)) seviyesinde. Mac’i prize takmayı unutma.")
        case .highTemperature:
            content.title = String(localized: "Sıcaklık yüksek")
            // The group's name ("SoC kalıpları") reads better than a raw SMC key.
            let name = reading.temperature.map { TemperatureGroup.classify($0.name)?.title ?? $0.name } ?? ""
            let celsius = pocketCelsius(reading.temperature?.celsius ?? 0), limit = pocketCelsius(settings.temperatureCelsius)
            content.body = String(localized: "\(name): \(celsius), kritik eşik \(limit). Yoğun işleri azaltmak ve havalandırmayı açık tutmak Mac’i soğutur.")
        }
        content.sound = .default
        return UNNotificationRequest(identifier: "MacPocket.alert." + kind.rawValue, content: content, trigger: nil)
    }
}

extension ResourceAlertKind {
    var localizedTitle: LocalizedStringResource {
        switch self {
        case .lowDisk: "Boş disk alanı azaldığında"
        case .thermal: "Termal durum ciddi olduğunda"
        case .memoryPressure: "Bellek baskısı kritik olduğunda"
        case .sustainedCPU: "İşlemci uzun süre yoğun kaldığında"
        case .lowBattery: "Pil azaldığında"
        case .highTemperature: "Sıcaklık kritik eşiğe ulaştığında"
        }
    }
}
