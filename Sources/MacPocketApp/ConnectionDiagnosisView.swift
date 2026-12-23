import AppKit
import MacPocketCore
import MacPocketUI
import Network
import Observation
import SwiftUI
import UserNotifications

// MARK: - Outage watch

/// Records internet outages for the whole app session and, when the user asks for it, posts a notification as
/// the connection drops and when it comes back. `NWPathMonitor` reports the link (a kernel callback, not a poll).
/// A satisfied path only means a route exists, so while notifications are on a cheap reachability check also runs:
/// that is what notices "Wi-Fi joined, internet down". System sleep is not watched: the first reading after a wake
/// is a new baseline.
@MainActor
@Observable
final class ConnectionWatchService {
    static let shared = ConnectionWatchService()
    static let alertsKey = "MacPocket.network.outageAlerts"
    static let logKey = "MacPocket.network.outageLog"
    /// A drop must last this long before it is announced, so Wi-Fi roaming never raises a notification.
    static let defaultAnnounceDelay: Duration = .seconds(5)
    /// How often the internet is checked while the link is up and notifications are on; more often while it is
    /// down, so the return is noticed soon.
    static let probeInterval: Duration = .seconds(30)
    static let offlineProbeInterval: Duration = .seconds(10)
    /// Consecutive failed checks before the internet counts as down: one lost check is not an outage.
    static let failuresForOutage = 2
    /// After a wake, Wi-Fi takes a while to join again; drops before the first good reading are not outages.
    static let wakeGrace: Duration = .seconds(20)
    /// Hosts the reachability check connects to (TCP 443, no data sent). Either answering is enough, so a network
    /// that blocks one of them does not look like an outage.
    nonisolated static let probeHosts = [ConnectionDiagnostics.internetHost, "8.8.8.8"]
    typealias Poster = @MainActor (_ title: String, _ body: String, _ id: String) async -> Void
    typealias Sleeper = @Sendable (Duration) async throws -> Void
    typealias Probe = @Sendable () async -> Bool

    private(set) var log: ConnectionOutageLog
    /// Whether the internet is reachable; nil before the first reading (and after a stop or a sleep).
    private(set) var online: Bool?
    /// Whether the system has a usable link and route, as `NWPathMonitor` last said.
    private(set) var pathSatisfied: Bool?

    /// A cancelled `NWPathMonitor` cannot start again, so each start makes a new one.
    @ObservationIgnored private var monitor: NWPathMonitor?
    #if DEBUG
    @ObservationIgnored private let moduleProbe = ModuleServiceProbe("ConnectionWatchService")
    var moduleDiagnosticResources: [String: Int] {
        ["pathMonitor": monitor == nil ? 0 : 1, "announcement": announceTask == nil ? 0 : 1, "reachability": pollTask == nil ? 0 : 1]
    }
    #endif
    /// The pending "connection lost" announcement; tests await it instead of waiting out the delay.
    @ObservationIgnored private(set) var announceTask: Task<Void, Never>?
    /// The check started by a path change; tests await it.
    @ObservationIgnored private(set) var probeTask: Task<Void, Never>?
    /// Ends the grace period after a wake; tests await it.
    @ObservationIgnored private(set) var wakeTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var powerObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var failedChecks = 0
    @ObservationIgnored private var firstFailure: Date?
    @ObservationIgnored private var asleep = false
    @ObservationIgnored private var awaitingWakeBaseline = false
    /// The drop was announced, so its end is announced too.
    @ObservationIgnored private var dropAnnounced = false
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let announceDelay: Duration
    @ObservationIgnored private let sleep: Sleeper
    @ObservationIgnored private let probe: Probe
    @ObservationIgnored private let post: Poster

    init(defaults: UserDefaults = .standard, announceDelay: Duration = defaultAnnounceDelay,
         sleep: @escaping Sleeper = { try await Task.sleep(for: $0) },
         probe: @escaping Probe = { await ConnectionWatchService.reachesInternet() },
         post: @escaping Poster = { title, body, id in await ConnectionWatchService.postNotification(title: title, body: body, id: id) }) {
        self.defaults = defaults
        self.announceDelay = announceDelay
        self.sleep = sleep
        self.probe = probe
        self.post = post
        log = defaults.data(forKey: Self.logKey).flatMap { try? JSONDecoder().decode(ConnectionOutageLog.self, from: $0) }
            ?? ConnectionOutageLog()
    }

    var alertsEnabled: Bool { defaults.bool(forKey: Self.alertsKey) }

    func start() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor in self?.pathUpdated(satisfied: satisfied, at: Date()) }
        }
        monitor.start(queue: DispatchQueue(label: "MacPocket.outageWatch", qos: .utility))
        self.monitor = monitor
        let center = NSWorkspace.shared.notificationCenter
        powerObservers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.systemWillSleep() }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.systemDidWake() }
            },
        ]
        startPolling()
    }

    /// Stops watching with the network tools module. The outage log is kept; the first reading after the next
    /// start is a new baseline, so a restart never announces a drop.
    func stop() {
        monitor?.cancel()
        monitor = nil
        powerObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        powerObservers = []
        pollTask?.cancel()
        pollTask = nil
        wakeTask?.cancel()
        wakeTask = nil
        asleep = false
        awaitingWakeBaseline = false
        pathSatisfied = nil
        forgetState()
    }

    /// The Mac is going to sleep: nothing is watched until it wakes, like a stop.
    func systemWillSleep() {
        asleep = true
        awaitingWakeBaseline = false
        wakeTask?.cancel()
        wakeTask = nil
        pollTask?.cancel()
        pollTask = nil
        forgetState()
    }

    /// The first good reading after a wake is the baseline; drops before it are Wi-Fi joining again. If none comes
    /// within the grace period, the state then is the baseline.
    func systemDidWake() {
        asleep = false
        awaitingWakeBaseline = true
        let grace = Self.wakeGrace, sleep = sleep
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            try? await sleep(grace)
            guard let self, !Task.isCancelled, self.awaitingWakeBaseline else { return }
            self.awaitingWakeBaseline = false
            if let satisfied = self.pathSatisfied { self.pathUpdated(satisfied: satisfied, at: Date()) }
        }
        if monitor != nil { startPolling() }
    }

    private func forgetState() {
        announceTask?.cancel()
        announceTask = nil
        probeTask?.cancel()
        probeTask = nil
        online = nil
        failedChecks = 0
        firstFailure = nil
        dropAnnounced = false
        log.stopWatching()
    }

    func clearHistory() {
        log.clear()
        save()
    }

    /// A link reading from `NWPathMonitor`. Without a link the internet is down; with one, it is checked first
    /// while notifications are on.
    func pathUpdated(satisfied: Bool, at date: Date) {
        pathSatisfied = satisfied
        guard satisfied else {
            failedChecks = 0
            firstFailure = nil
            record(online: false, at: date)
            return
        }
        guard alertsEnabled else { record(online: true, at: date); return }
        // Already online: the next scheduled check covers it.
        guard online != true else { return }
        probeTask?.cancel()
        probeTask = Task { [weak self] in await self?.checkInternet(at: date) }
    }

    /// One reachability check, while the link is up and notifications are on. Only `failuresForOutage` failures
    /// in a row count; the outage then starts at the first of them.
    func checkInternet(at date: Date) async {
        guard alertsEnabled, pathSatisfied == true, !asleep else { return }
        let reachable = await probe()
        guard !Task.isCancelled, pathSatisfied == true, !asleep else { return }
        if reachable {
            failedChecks = 0
            firstFailure = nil
            record(online: true, at: date)
            return
        }
        failedChecks += 1
        let start = firstFailure ?? date
        firstFailure = start
        if failedChecks >= Self.failuresForOutage { record(online: false, at: start) }
    }

    private func startPolling() {
        pollTask?.cancel()
        let sleep = sleep
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                let interval = self?.online == false ? Self.offlineProbeInterval : Self.probeInterval
                do { try await sleep(interval) } catch { return }
                guard let self else { return }
                await self.checkInternet(at: Date())
            }
        }
    }

    /// One internet reading: the path monitor and the reachability check call it, tests feed it directly.
    func record(online isOnline: Bool, at date: Date) {
        guard !asleep else { return }
        if awaitingWakeBaseline {
            // Wi-Fi joining again after a wake; only a good reading ends the wait.
            guard isOnline else { return }
            awaitingWakeBaseline = false
        }
        // The first reading after launch is the baseline: a Mac that starts without a network is not news.
        let isFirstReading = online == nil
        online = isOnline
        guard let change = log.update(online: isOnline, at: date) else { return }
        save()
        guard !isFirstReading, alertsEnabled else { return }
        switch change {
        case .wentOffline:
            announceTask?.cancel()
            dropAnnounced = false
            let delay = announceDelay, sleep = sleep
            announceTask = Task { [weak self] in
                try? await sleep(delay)
                guard let self, !Task.isCancelled, self.online == false else { return }
                self.dropAnnounced = true
                await self.post(String(localized: "İnternet bağlantısı koptu"),
                                String(localized: "MacPocket bağlantı geri geldiğinde haber verecek."), "down")
            }
        case .cameBack(let duration):
            announceTask?.cancel()
            // Only outages that were announced get a "back" notification.
            guard dropAnnounced else { return }
            dropAnnounced = false
            let text = Duration.seconds(duration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2))
            Task { await post(String(localized: "İnternet bağlantısı geri geldi"),
                              String(localized: "Kesinti \(text) sürdü."), "up") }
        }
    }

    /// True when a TCP connection to any of `probeHosts` opens within `timeout`. No data is sent.
    nonisolated static func reachesInternet(timeout: TimeInterval = 3) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            for host in probeHosts { group.addTask { await connects(to: host, timeout: timeout) } }
            for await reached in group where reached {
                group.cancelAll()
                return true
            }
            return false
        }
    }

    private nonisolated static func connects(to host: String, timeout: TimeInterval) async -> Bool {
        let connection = NWConnection(host: NWEndpoint.Host(host), port: 443, using: .tcp)
        let queue = DispatchQueue(label: "MacPocket.outageWatch.probe", qos: .utility)
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let once = ProbeResult(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: once.resume(true)
                // `waiting` means no route or a refused connection: an answer, not a reason to keep trying.
                case .waiting, .failed, .cancelled: once.resume(false)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { once.resume(false) }
        }
        connection.stateUpdateHandler = nil
        connection.cancel()
        return result
    }

    private func save() {
        if let data = try? JSONEncoder().encode(log) { defaults.set(data, forKey: Self.logKey) }
    }

    static func postNotification(title: String, body: String, id: String) async {
        guard PocketAlertNotifier.isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: "MacPocket.connection." + id, content: content, trigger: nil))
    }
}

/// Resumes the probe's continuation once, from whichever of the connection state and the deadline comes first.
private final class ProbeResult: @unchecked Sendable {
    // Safe: `continuation` is read and cleared only under `lock`.
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }

    func resume(_ value: Bool) {
        let pending = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(returning: value)
    }
}

// MARK: - Diagnosis

/// The connection diagnosis, shared by Ağ Yönetimi › Genel Durum and the Diagnose Connection action. One run at a
/// time: a caller that arrives while a run is under way waits for it and reads its result instead of starting
/// another, so the page's automatic run, ⌘R and Shortcuts never race or send the pings twice.
@MainActor
@Observable
final class ConnectionDiagnosisModel {
    typealias Measure = @MainActor () async -> ConnectionMeasurement
    static let shared = ConnectionDiagnosisModel()

    private(set) var measurement: ConnectionMeasurement?
    private(set) var measuredAt: Date?
    private(set) var running = false
    /// The network the result was measured on, when the caller knew it (`PublicIPState.networkKey`).
    @ObservationIgnored private(set) var measuredNetwork: String?
    /// Off for the DEBUG launch options that open every page or snapshot the window: only a click measures there.
    @ObservationIgnored var automaticRunsEnabled = true

    /// Not tied to any view: a page torn down by a tab switch must not cancel a run a Shortcut is waiting for.
    @ObservationIgnored private var inFlight: Task<Void, Never>?
    @ObservationIgnored private let measure: Measure
    @ObservationIgnored private let now: @MainActor () -> Date

    init(measure: @escaping Measure = ConnectionDiagnosisModel.measureLive, now: @escaping @MainActor () -> Date = { Date() }) {
        self.measure = measure
        self.now = now
    }

    var verdict: ConnectionVerdict? { measurement.map(ConnectionDiagnosis.verdict) }

    /// `network` is the network the caller sees now, so a later automatic run notices a move to another one.
    func run(on network: String? = nil) async {
        if let inFlight { return await inFlight.value }
        running = true
        let task = Task { @MainActor in
            let result = await measure()
            measurement = result
            measuredAt = now()
            measuredNetwork = network
            running = false
            inFlight = nil
        }
        inFlight = task
        await task.value
    }

    /// The page's automatic run: first visit of the session, a stale result, or a move to another network.
    func runIfDue(visible: Bool, network: String? = nil) async {
        guard automaticRunsEnabled,
              ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: measuredAt, measuredNetwork: measuredNetwork, currentNetwork: network,
                                                running: running, visible: visible, now: now()) else { return }
        await run(on: network)
    }

    static func measureLive() async -> ConnectionMeasurement {
        // The link, not internet reachability: the diagnosis itself finds out where the internet breaks.
        let online = ConnectionWatchService.shared.pathSatisfied
        // A placeholder sample (0 or −128 dBm) must not read as a weak signal or show as "Wi-Fi −128 dBm".
        let rssi = await Task.detached(priority: .utility) { WiFiReader.link()?.rssi }.value.flatMap { WiFiSignal.isPlausible($0) ? $0 : nil }
        return await ConnectionDiagnostics.measure(hasLink: online != false, wifiRSSI: rssi)
    }
}

extension ConnectionAutoDiagnosis {
    /// `staleAfter` in whole minutes, for the copy that explains the automatic run.
    static var staleMinutes: Int { Int(staleAfter / 60) }
}

extension ConnectionVerdict {
    var titleText: String {
        switch self {
        case .healthy: String(localized: "Bağlantı sağlıklı")
        case .noLink: String(localized: "Ağa bağlı değilsin")
        case .routerUnreachable: String(localized: "Modeme ulaşılamıyor")
        case .noInternet: String(localized: "Modem çalışıyor, internet yok")
        case .dnsFailing: String(localized: "İnternet var, alan adları çözülemiyor")
        case .weakWiFi: String(localized: "Wi-Fi sinyali zayıf")
        case .slow: String(localized: "Bağlantı yavaş")
        case .signInRequired: String(localized: "Bu ağ oturum açmanı istiyor")
        }
    }

    var adviceText: String {
        switch self {
        case .healthy: String(localized: "Modem, internet ve DNS normal yanıt veriyor.")
        case .noLink: String(localized: "Wi-Fi’yi aç veya bir ağa katıl; kablolu bağlantıda kabloyu kontrol et.")
        case .routerUnreachable: String(localized: "Modemi kapatıp 30 saniye sonra aç. Wi-Fi’deysen ağdan çıkıp yeniden katıl.")
        case .noInternet: String(localized: "Sorun büyük olasılıkla servis sağlayıcıda. Modemin internet ışığını kontrol et veya sağlayıcını ara.")
        case .dnsFailing: String(localized: "DNS sunucusu yanıt vermiyor. Sistem Ayarları › Ağ › Ayrıntılar › DNS’e 1.1.1.1 ekleyebilirsin.")
        case .weakWiFi: String(localized: "Modeme yaklaş, aradaki engelleri azalt veya Wi-Fi Analizi’nden daha boş bir kanal seç.")
        case .slow: String(localized: "Gecikme veya paket kaybı yüksek. Ağı yoğun kullanan uygulamaları Trafik sekmesinden kontrol et.")
        case .signInRequired: String(localized: "Web sayfaları yerine ağın giriş sayfası geliyor; otel, havalimanı ve kafe ağları böyle çalışır. Giriş sayfasını açıp oturum aç ya da koşulları kabul et.")
        }
    }

    var symbol: String {
        switch self {
        case .healthy: "checkmark.circle.fill"
        case .noLink: "wifi.slash"
        case .routerUnreachable: "wifi.router"
        case .noInternet: "globe.badge.chevron.backward"
        case .dnsFailing: "character.magnify"
        case .weakWiFi: "wifi.exclamationmark"
        case .slow: "tortoise.fill"
        case .signInRequired: "person.badge.key.fill"
        }
    }

    var tone: PocketTone {
        switch self {
        case .healthy: .success
        case .weakWiFi, .slow, .signInRequired: .warning
        case .noLink, .routerUnreachable, .noInternet, .dnsFailing: .critical
        }
    }

    /// The hop the verdict points at, highlighted in the path diagram.
    var failingHop: ConnectionHop? {
        switch self {
        case .noLink: .mac
        case .routerUnreachable, .weakWiFi: .router
        case .noInternet, .slow, .signInRequired: .internet
        case .dnsFailing: .dns
        case .healthy: nil
        }
    }
}

enum ConnectionHop: CaseIterable, Identifiable {
    case mac, router, internet, dns
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .mac: "Bu Mac"
        case .router: "Modem"
        case .internet: "İnternet"
        case .dns: "DNS"
        }
    }

    var symbol: String {
        switch self {
        case .mac: "desktopcomputer"
        case .router: "wifi.router"
        case .internet: "globe"
        case .dns: "character.book.closed"
        }
    }
}

/// The verdict of the last measurement: what is wrong and what to do about it, or the run under way. Takes plain
/// values so the site renders and tests draw it from a fixed measurement.
struct ConnectionVerdictCard: View {
    let measurement: ConnectionMeasurement?
    let measuredAt: Date?
    let running: Bool

    private var verdict: ConnectionVerdict? { measurement.map(ConnectionDiagnosis.verdict) }

    var body: some View {
        HStack(alignment: .center, spacing: PocketSpacing.l) {
            if running {
                ProgressView().controlSize(.large).frame(width: PocketIconSize.page, height: PocketIconSize.page)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text("Ölçülüyor…").font(.title3.weight(.semibold))
                    Text("Modem ve 1.1.1.1 üçer kez yoklanıyor, bir DNS sorgusu zamanlanıyor, Apple’ın bağlantı denetim sayfası isteniyor. Yaklaşık 3 saniye sürer.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else if let verdict, let measurement {
                PocketIconTile(symbol: verdict.symbol, tint: verdict.tone.color, size: PocketIconSize.page).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(verbatim: ConnectionPath.title(verdict, in: measurement)).font(.title3.weight(.semibold))
                    Text(verbatim: ConnectionPath.advice(verdict, in: measurement))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    ForEach(ConnectionPath.notes(in: measurement), id: \.self) { note in
                        Label(note, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(PocketTone.warning.readableTextColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let page = ConnectionPath.signInPage(in: measurement) {
                        Button { NSWorkspace.shared.open(page) } label: { Label("Giriş Sayfasını Aç", systemImage: "safari") }
                            .buttonStyle(.borderedProminent).padding(.top, PocketSpacing.xxs)
                            .help(page.absoluteString)
                    }
                    if let measuredAt {
                        Text("Ölçüm \(measuredAt.dayAndTime(date: .omitted, time: .standard))").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                PocketIconTile(symbol: "stethoscope", tint: .gray, size: PocketIconSize.page).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text("Henüz ölçülmedi").font(.title3.weight(.semibold))
                    Text("Bu sekme her oturumda ilk açıldığında ve son ölçüm \(ConnectionAutoDiagnosis.staleMinutes) dakikadan eskiyse bağlantıyı kendiliğinden ölçer: modeme ve Cloudflare’in 1.1.1.1 adresine üçer ping gönderilir, bir DNS sorgusu zamanlanır ve Apple’ın bağlantı denetim sayfası (captive.apple.com) istenir; 1.1.1.1 yanıt vermezse Google’ın 8.8.8.8 adresine bir bağlantı açılır. Başka veri gönderilmez.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
        .accessibilityElement(children: .combine)
    }
}

/// Bu Mac → Modem → İnternet → DNS, each hop with its time and a badge for the hop the verdict blames.
struct ConnectionPathCard: View {
    let measurement: ConnectionMeasurement?
    let running: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Bağlantı yolu", icon: "point.topleft.down.to.point.bottomright.curvepath")
            HStack(spacing: 0) {
                ForEach(Array(ConnectionHop.allCases.enumerated()), id: \.element) { index, hop in
                    if index > 0 {
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                            .frame(maxWidth: 40).accessibilityHidden(true)
                    }
                    HopTile(hop: hop, detail: measurement.map { ConnectionPath.detail(for: hop, in: $0) } ?? "—", state: state(for: hop),
                            help: measurement.flatMap { ConnectionPath.help(for: hop, in: $0) })
                }
            }
        }
        .pocketCard()
    }

    private func state(for hop: ConnectionHop) -> HopTile.State {
        guard !running, let measurement else { return .unknown }
        return ConnectionPath.state(for: hop, in: measurement, verdict: ConnectionDiagnosis.verdict(measurement))
    }
}

/// The outages recorded this and earlier sessions, and the switch for drop and return notifications.
struct ConnectionOutageCard: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [alerts]
    private static let alerts = SettingsSearchItem("network.outageAlerts", section: "İnternet kesintileri",
                                                   title: "Bağlantı koptuğunda ve geri geldiğinde bildirim gönder", keywords: "outage notification alert offline kesinti")

    @State private var watch = ConnectionWatchService.shared
    @AppStorage(ConnectionWatchService.alertsKey) private var alertsEnabled = false
    @State private var notificationsDenied = false
    @State private var confirmClearHistory = false

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("İnternet kesintileri", icon: "bolt.horizontal.circle") {
                if !watch.log.outages.isEmpty {
                    Button("Geçmişi Temizle…", role: .destructive) {
                        if PocketConfirmation.clearOutageHistory.isSkipped { watch.clearHistory() } else { confirmClearHistory = true }
                    }
                    .buttonStyle(.link)
                    .pocketConfirmation(Text("Kesinti geçmişi silinsin mi?"), isPresented: $confirmClearHistory, skip: .clearOutageHistory) {
                            Button("Geçmişi Sil", role: .destructive) { watch.clearHistory() }
                            Button("Vazgeç", role: .cancel) {}
                        } message: {
                            Text("Kaydedilen tüm internet kesintileri silinir. Bu işlem geri alınamaz.")
                        }
                }
            }
            Toggle(Self.alerts.title, isOn: $alertsEnabled)
                .help("Açıkken MacPocket, Wi-Fi bağlıyken internetin gidip gitmediğini 30 saniyede bir 1.1.1.1 ve 8.8.8.8 adreslerine kısa bir bağlantı açarak da denetler.")
                .onChange(of: alertsEnabled) { _, enabled in
                    guard enabled else { return }
                    Task {
                        let granted = await PocketAlertNotifier.requestAuthorization()
                        notificationsDenied = !granted
                    }
                }
                .settingsSearchAnchor(Self.alerts)
            if notificationsDenied {
                PocketMessage("Bildirim izni yok. Sistem Ayarları › Bildirimler’den MacPocket’e izin ver.", tone: .warning)
            }
            if let since = watch.log.ongoingSince {
                Label("Şu an çevrimdışı · \(since.dayAndTime(date: .omitted, time: .shortened)) itibarıyla", systemImage: "wifi.slash")
                    .foregroundStyle(PocketTone.critical.readableTextColor)
            }
            if watch.log.outages.isEmpty {
                Text("MacPocket açıkken kesinti kaydedilmedi. 5 saniyeden kısa kopmalar (ör. erişim noktası değişimi) sayılmaz.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 0) {
                    ForEach(watch.log.outages) { outage in
                        OutageRow(outage: outage)
                        if outage.id != watch.log.outages.last?.id { Divider() }
                    }
                }
            }
        }
        .pocketCard()
    }
}

struct HopTile: View {
    enum State { case unknown, ok, warning, failed }
    let hop: ConnectionHop
    let detail: String
    let state: State
    var help: String? = nil

    private var color: Color {
        switch state {
        case .unknown: .secondary
        case .ok: PocketTone.success.color
        case .warning: PocketTone.warning.color
        case .failed: PocketTone.critical.color
        }
    }

    /// The state in words, so the badge's colour and shape are not the only signal.
    private var stateName: String? {
        switch state {
        case .unknown: nil
        case .ok: String(localized: "tamam")
        case .warning: String(localized: "uyarı")
        case .failed: String(localized: "sorunlu")
        }
    }

    private var badge: String? {
        switch state {
        case .unknown: nil
        case .ok: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .failed: "xmark.circle.fill"
        }
    }

    var body: some View {
        VStack(spacing: PocketSpacing.s) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: hop.symbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(state == .unknown ? Color.secondary : Color.primary)
                    .frame(width: 48, height: 48)
                    .background(color.opacity(state == .unknown ? 0.08 : 0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                if let badge {
                    // The symbol shape, not only its color, tells the states apart.
                    Image(systemName: badge).font(.callout).foregroundStyle(color).background { Circle().fill(.background) }
                        .offset(x: 6, y: 6)
                }
            }
            Text(hop.title).font(.callout.weight(.semibold))
            Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
        .help(help ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(hop.title))
        .accessibilityValue(Text(verbatim: [detail, stateName].compactMap { $0 }.joined(separator: ", ")))
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct OutageRow: View {
    let outage: ConnectionOutage

    var body: some View {
        HStack {
            Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange).accessibilityHidden(true)
            Text(outage.start.dayAndTime(date: .abbreviated, time: .shortened))
            Spacer()
            Text(Duration.seconds(outage.duration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)))
                .monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.vertical, PocketSpacing.s)
        .accessibilityElement(children: .combine)
    }
}

/// What each hop of the path card says, from one measurement: the text, the badge and the help. A hop that only
/// ignores ping (or a missing gateway) is neither fine nor failing, so it gets no green check.
enum ConnectionPath {
    static func detail(for hop: ConnectionHop, in measurement: ConnectionMeasurement) -> String {
        func text(_ probe: ConnectionProbe) -> String {
            guard let milliseconds = probe.milliseconds else { return String(localized: "Yanıt yok") }
            let time = milliseconds.formatted(.number.precision(.fractionLength(0))) + " ms"
            return probe.loss > 0 ? time + " · " + String(localized: "%\(Int((probe.loss * 100).rounded())) kayıp") : time
        }
        switch hop {
        case .mac:
            guard measurement.hasLink else { return String(localized: "Ağ yok") }
            return measurement.wifiRSSI.map { "Wi-Fi \($0) dBm" } ?? String(localized: "Bağlı")
        case .router:
            switch ConnectionDiagnosis.routerReply(measurement) {
            case .noGateway: return String(localized: "Ağ geçidi yok")
            case .ignoresPing: return String(localized: "Ping’e kapalı")
            case .answered, .noReply: return measurement.router.map(text) ?? "—"
            }
        case .internet:
            return ConnectionDiagnosis.internetReply(measurement) == .ignoresPing ? String(localized: "Ping’e kapalı") : text(measurement.internet)
        case .dns: return text(measurement.dns)
        }
    }

    static func help(for hop: ConnectionHop, in measurement: ConnectionMeasurement) -> String? {
        switch hop {
        case .router where ConnectionDiagnosis.routerReply(measurement) == .ignoresPing:
            String(localized: "Modem ping’e yanıt vermiyor ama trafik üzerinden geçiyor; birçok modem ping’i bilerek yanıtsız bırakır.")
        case .router where ConnectionDiagnosis.routerReply(measurement) == .noGateway:
            String(localized: "Varsayılan ağ geçidi bulunamadı, bu yüzden modem ölçülemedi.")
        case .internet where ConnectionDiagnosis.internetReply(measurement) == .ignoresPing:
            String(localized: "1.1.1.1 ping’e yanıt vermedi ama alan adları çözülüyor; bu ağ ping’i engelliyor olabilir.")
        default: nil
        }
    }

    static func state(for hop: ConnectionHop, in measurement: ConnectionMeasurement, verdict: ConnectionVerdict) -> HopTile.State {
        if verdict.failingHop == hop { return verdict.tone == .warning ? .warning : .failed }
        let order = ConnectionHop.allCases
        if let failing = verdict.failingHop, let failingIndex = order.firstIndex(of: failing),
           let index = order.firstIndex(of: hop), index > failingIndex, verdict.tone == .critical {
            return .unknown
        }
        switch hop {
        case .router where ConnectionDiagnosis.routerReply(measurement) != .answered: return .unknown
        case .internet where ConnectionDiagnosis.internetReply(measurement) != .answered: return .unknown
        case .dns where !ConnectionDiagnosis.dnsConcerns(measurement).isEmpty: return .warning
        default: return .ok
        }
    }

    /// Lines under the verdict about name lookups: slower than usual, or answering names that do not exist.
    static func notes(in measurement: ConnectionMeasurement) -> [String] {
        ConnectionDiagnosis.dnsConcerns(measurement).map { concern in
            switch concern {
            case .slowLookups(let milliseconds):
                let time = milliseconds.formatted(.number.precision(.fractionLength(0)))
                return String(localized: "Alan adı sorguları her zamankinden yavaş (\(time) ms). Web siteleri açılmaya başlamadan önce biraz bekleyebilir.")
            case .answersMadeUpNames:
                return String(localized: "DNS sunucun var olmayan bir ada da adres döndürdü. Bazı servis sağlayıcıları ve istenmeyen yazılımlar bunu yapar; yanlış yazılan adresler beklenmedik bir sayfaya gidebilir.")
            }
        }
    }

    /// The page that leads to the network's sign-in: where the check was redirected, or the check page itself,
    /// which the network answers with its sign-in page.
    static func signInPage(in measurement: ConnectionMeasurement) -> URL? {
        guard case .signInRequired(let redirect) = measurement.web else { return nil }
        return redirect ?? ConnectionDiagnostics.webCheckURL
    }

    /// The verdict's advice, worded for what was actually measured.
    static func advice(_ verdict: ConnectionVerdict, in measurement: ConnectionMeasurement) -> String {
        guard verdict == .healthy else { return verdict.adviceText }
        let silent = ConnectionDiagnosis.routerReply(measurement) == .ignoresPing || ConnectionDiagnosis.internetReply(measurement) == .ignoresPing
        return silent ? String(localized: "İnternet ve DNS normal; ping’e yanıt vermeyen adımlar var ama trafik geçiyor.")
                      : verdict.adviceText
    }

    /// The verdict's title; without a gateway the router was never measured, so it is not called working.
    static func title(_ verdict: ConnectionVerdict, in measurement: ConnectionMeasurement) -> String {
        if verdict == .noInternet, ConnectionDiagnosis.routerReply(measurement) == .noGateway {
            return String(localized: "İnternete ulaşılamıyor")
        }
        return verdict.titleText
    }
}
