import AppKit
import Darwin
import MacPocketCore
import SwiftUI

/// Connects the freeze loop (`AppFreezerController`) to NSWorkspace: activation, deactivation and exit
/// notifications, a 15 s check, and thawing everything before logout, shutdown, quit and a termination signal.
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
    /// The app “Şimdi dondur” is preparing (the process table is read first), so it can't be pressed twice.
    @Published private(set) var pendingFreeze: pid_t?

    private let controller: AppFreezerController
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    /// The process table being read for a freeze, off the main thread; one at a time.
    private var scan: Task<Void, Never>?
    private var freezeTask: Task<Void, Never>?
    private var terminationSources: [DispatchSourceSignal] = []
    /// Signals that end MacPocket without the normal quit (`kill`, `launchctl`, Ctrl-C or a closed terminal for
    /// a development run). Without a handler the frozen apps would stay stopped until the next launch.
    private static let terminationSignals = [SIGTERM, SIGINT, SIGHUP]
    /// Set when logout, restart or shutdown begins: nothing is frozen until then, so every app can answer
    /// loginwindow's quit request. macOS says nothing when the person cancels, hence a time limit.
    private var sessionEndingUntil: Date?
    private static let sessionEndGrace: TimeInterval = 10 * 60

    private init() {
        let settings = AppFreezerSettings.load(from: .standard)
        self.settings = settings
        controller = AppFreezerController(settings: settings, apps: WorkspaceRunningApps(), signals: DarwinProcessSignaler(),
                                          store: .standard)
    }

    func stopForModule() {
        moduleRunning = false
        timer?.invalidate()
        timer = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        cancelPendingFreezes()
        thawAll()
        removeTerminationHandlers()
        // After the thaw, which restarts each app's delay: the module is off, so those times would go stale.
        controller.forgetObservations()
    }

    func start() {
        guard !moduleRunning, PocketModule.freezer.isAvailable() else { return }
        moduleRunning = true
        installTerminationHandlers()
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
                self?.cancelPendingFreezes()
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

    /// Runs the loop. Thawing needs nothing more; freezing needs the process table (to find the app's helpers),
    /// which is read off the main thread and only when an app is due.
    func evaluate() {
        guard mayFreeze else { return }
        controller.evaluate(now: Date(), processes: nil)
        publish()
        guard scan == nil, controller.hasFreezeDue(now: Date()) else { return }
        scan = Task { [weak self] in
            let table = await Self.readProcessTable()
            guard let self else { return }
            self.scan = nil
            // Logout may have begun or the module stopped while the table was read.
            guard !Task.isCancelled, self.mayFreeze else { return }
            self.controller.evaluate(now: Date(), processes: table)
            self.publish()
        }
    }

    /// Freezes a background app until the person brings it forward or thaws it. Needs the module running: its
    /// observers are what thaw the app when it comes forward.
    func freezeNow(_ app: NSRunningApplication) {
        guard mayFreeze, pendingFreeze == nil else { return }
        let pid = app.processIdentifier
        pendingFreeze = pid
        freezeTask = Task { [weak self] in
            let table = await Self.readProcessTable()
            guard let self else { return }
            self.pendingFreeze = nil
            self.freezeTask = nil
            guard !Task.isCancelled, self.mayFreeze else { return }
            self.controller.freezeNow(pid, now: Date(), processes: table)
            self.publish()
        }
    }

    func thaw(_ pid: pid_t) {
        controller.thaw(pid, now: Date())
        publish()
    }

    private var isSessionEnding: Bool { sessionEndingUntil.map { Date() < $0 } ?? false }
    /// Checked again after every wait: logout or the module's stop can arrive while the table is read.
    private var mayFreeze: Bool { moduleRunning && !isSessionEnding }

    private func cancelPendingFreezes() {
        scan?.cancel()
        scan = nil
        freezeTask?.cancel()
        freezeTask = nil
        pendingFreeze = nil
    }

    /// A scan of every process (hundreds of `proc_pidinfo` calls); kept off the main thread.
    private static func readProcessTable() async -> [ProcessLineage] {
        await Task.detached(priority: .userInitiated) { DarwinProcessLineageReader().lineages() }.value
    }

    private func publish() {
        if frozen != controller.frozen { frozen = controller.frozen }
    }

    /// Thaws, then ends MacPocket the way the signal would have: the default action is restored and the signal
    /// sent again, so `kill` still means quit.
    private func installTerminationHandlers() {
        guard terminationSources.isEmpty else { return }
        terminationSources = Self.terminationSignals.map { number in
            // A dispatch source only sees a signal whose default action is off.
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.thawAll()
                    signal(number, SIG_DFL)
                    kill(getpid(), number)
                }
            }
            source.resume()
            return source
        }
    }

    private func removeTerminationHandlers() {
        terminationSources.forEach { $0.cancel() }
        terminationSources = []
        for number in Self.terminationSignals { signal(number, SIG_DFL) }
    }

    /// After a crash or a forced quit, resumes the apps and helpers the previous run left frozen.
    static func recoverAfterCrash() {
        AppFreezerController.recoverAfterCrash(store: .standard, apps: WorkspaceRunningApps(), signals: DarwinProcessSignaler())
    }
}

/// The regular apps NSWorkspace reports, as the freeze loop sees them.
@MainActor
private final class WorkspaceRunningApps: RunningAppsReading {
    func runningApps() -> [FreezerRunningApp] {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, !app.isTerminated, let bundleID = app.bundleIdentifier else { return nil }
            // Process paths are resolved (/Applications/Safari.app may be a link into a cryptex), so the bundle is too.
            return FreezerRunningApp(pid: app.processIdentifier, bundleID: bundleID, isFrontmost: app.processIdentifier == front,
                                     bundlePath: app.bundleURL?.resolvingSymlinksInPath().path)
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
                            .disabled(app.isActive || !service.moduleRunning || service.pendingFreeze != nil)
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
    var moduleDiagnosticResources: [String: Int] { ["observers": observers.count, "timer": timer?.isValid == true ? 1 : 0, "frozen": frozen.count,
                                                          "signalHandlers": terminationSources.count] }
}
#endif
