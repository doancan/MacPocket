import AppKit
import Darwin
import MacPocketCore
import SwiftUI

/// Connects the freeze loop (`AppFreezerController`) to NSWorkspace: activation, deactivation and exit
/// notifications, a 15 s check, and thawing everything before logout, shutdown and quit.
@MainActor
final class AppFreezerService: ObservableObject {
    static let shared = AppFreezerService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("AppFreezerService")
    #endif
    @Published private(set) var moduleRunning = false

    @Published var settings: AppFreezerSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: .standard)
            controller.apply(settings, now: Date())
            evaluate()
        }
    }
    /// Frozen apps by process ID.
    @Published private(set) var frozen: [pid_t: FrozenApp] = [:]

    private let controller: AppFreezerController
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    /// Set when logout, restart or shutdown begins: nothing is frozen until then, so every app can answer
    /// loginwindow's quit request. macOS says nothing when the person cancels, hence a time limit.
    private var sessionEndingUntil: Date?
    private static let sessionEndGrace: TimeInterval = 10 * 60

    private init() {
        let settings = AppFreezerSettings.load(from: .standard)
        self.settings = settings
        controller = AppFreezerController(settings: settings, apps: WorkspaceRunningApps(), processes: DarwinProcessLineageReader(),
                                          signals: DarwinProcessSignaler(), store: .standard)
    }

    func stopForModule() {
        moduleRunning = false
        timer?.invalidate()
        timer = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        thawAll()
        // After the thaw, which restarts each app's delay: the module is off, so those times would go stale.
        controller.forgetObservations()
    }

    func start() {
        guard !moduleRunning, PocketModule.freezer.isAvailable() else { return }
        moduleRunning = true
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                // Resume before the app tries to draw, so it never shows a spinning cursor.
                if let pid { self?.thaw(pid) }
                self?.evaluate()
            }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated { if let pid { self?.controller.appDeactivated(pid, now: Date()) } }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, let pid else { return }
                self.controller.appTerminated(pid)
                self.publish()
            }
        })
        // A stopped app cannot answer loginwindow's quit request, which would hold up logout, restart and
        // shutdown, and MacPocket's own termination may come too late.
        observers.append(center.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sessionEndingUntil = Date().addingTimeInterval(Self.sessionEndGrace)
                self?.thawAll()
            }
        })
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.evaluate() } }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        evaluate()
    }

    /// Resumes everything (quit, logout, or the feature turned off).
    func thawAll() {
        controller.thawAll(now: Date())
        publish()
    }

    func evaluate() {
        guard moduleRunning, !isSessionEnding else { return }
        controller.evaluate(now: Date())
        publish()
    }

    /// Freezes a background app until the person brings it forward or thaws it. Needs the module running: its
    /// observers are what thaw the app when it comes forward.
    func freezeNow(_ app: NSRunningApplication) {
        guard moduleRunning, !isSessionEnding else { return }
        controller.freezeNow(app.processIdentifier, now: Date())
        publish()
    }

    func thaw(_ pid: pid_t) {
        controller.thaw(pid, now: Date())
        publish()
    }

    private var isSessionEnding: Bool { sessionEndingUntil.map { Date() < $0 } ?? false }

    private func publish() {
        if frozen != controller.frozen { frozen = controller.frozen }
    }

    /// After a crash or a forced quit, resumes apps (and their helpers) the previous run left frozen.
    static func recoverAfterCrash() {
        AppFreezerController.recoverAfterCrash(store: .standard, apps: WorkspaceRunningApps(), processes: DarwinProcessLineageReader(),
                                               signals: DarwinProcessSignaler())
    }
}

/// The regular apps NSWorkspace reports, as the freeze loop sees them.
@MainActor
private final class WorkspaceRunningApps: RunningAppsReading {
    func runningApps() -> [FreezerRunningApp] {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, !app.isTerminated, let bundleID = app.bundleIdentifier else { return nil }
            return FreezerRunningApp(pid: app.processIdentifier, bundleID: bundleID, isFrontmost: app.processIdentifier == front)
        }
    }
}


/// Tools → Uygulama Dondurucu.
struct AppFreezerView: View {
    @ObservedObject private var service = AppFreezerService.shared
    @State private var running: [NSRunningApplication] = []

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Uygulama Dondurucu",
                              subtitle: "Seçtiğin uygulamalar arka planda bir süre kalınca dondurulur ve işlemci kullanmaz; öne geldiklerinde anında çözülür.",
                              icon: "snowflake") {
                Toggle("Uygulama dondurucu", isOn: $service.settings.enabled)
                    .pocketSwitch().labelsHidden()
            }
            PocketMessage("Arka planda müzik çalan, dosya indiren veya senkronize eden uygulamaları ekleme: dondurulduklarında bu işler de durur.", tone: .neutral)
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.l) {
                    rules
                    current
                }
                .padding(.bottom, PocketSpacing.l)
            }
        }
        .pocketPage()
        .onAppear(perform: reload)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in reload() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in reload() }
    }

    private func reload() {
        running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && AppFreezer.canFreeze($0.bundleIdentifier ?? "") && $0.processIdentifier != getpid() }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Kurallar", icon: "list.bullet")
            if service.settings.rules.isEmpty {
                Text("Henüz kural yok. Aşağıdan çalışan bir uygulamayı ekleyebilir ya da Uygulamalar klasöründen seçebilirsin.")
                    .foregroundStyle(.secondary)
            }
            ForEach($service.settings.rules) { $rule in
                HStack(spacing: PocketSpacing.m) {
                    PocketAppIcon(url: NSWorkspace.shared.urlForApplication(withBundleIdentifier: rule.bundleID), size: 24)
                    Text(Self.name(rule.bundleID))
                    Spacer()
                    Picker("Bekleme", selection: $rule.delayMinutes) {
                        ForEach(AppFreezeRule.delayChoices, id: \.self) { Text("\($0) dk sonra").tag($0) }
                    }
                    .labelsHidden().fixedSize()
                        .pocketMenuPicker()
                    Button { service.settings.rules.removeAll { $0.bundleID == rule.bundleID } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(Self.name(rule.bundleID)) kuralını kaldır")
                }
            }
            Button { chooseApplications() } label: { Label("Uygulama ekle…", systemImage: "plus") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private var current: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Çalışan uygulamalar", icon: "app.badge")
            ForEach(running, id: \.processIdentifier) { app in
                let pid = app.processIdentifier
                let isFrozen = service.frozen[pid] != nil
                let ruled = service.settings.rules.contains { $0.bundleID == app.bundleIdentifier }
                HStack(spacing: PocketSpacing.m) {
                    if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 22, height: 22) }
                    Text(app.localizedName ?? app.bundleIdentifier ?? "?")
                    if isFrozen { PocketStatusBadge(text: "Donduruldu", systemImage: "snowflake", tone: .accent) }
                    Spacer()
                    if !ruled, let bundleID = app.bundleIdentifier {
                        Button("Kural ekle") { service.settings.rules.append(AppFreezeRule(bundleID: bundleID)) }.controlSize(.small)
                    }
                    if isFrozen {
                        Button("Çöz") { service.thaw(pid) }.controlSize(.small)
                    } else {
                        Button("Şimdi dondur") { service.freezeNow(app) }.controlSize(.small)
                            .disabled(app.isActive || !service.moduleRunning)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private static func name(_ bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundleID
    }

    private func chooseApplications() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let ids = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
            .filter { AppFreezer.canFreeze($0) && !service.settings.rules.map(\.bundleID).contains($0) }
        service.settings.rules.append(contentsOf: ids.map { AppFreezeRule(bundleID: $0) })
    }
}

#if DEBUG
extension AppFreezerService {
    var moduleDiagnosticResources: [String: Int] { ["observers": observers.count, "timer": timer?.isValid == true ? 1 : 0, "frozen": frozen.count] }
}
#endif
