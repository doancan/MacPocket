import AppKit
import Combine
import CoreAudio
import MacPocketCore

struct MixerPathConfiguration: Equatable, Sendable {
    let processes: [MixerProcess]
    let launchTime: TimeInterval
    let output: MixerDeviceState
    let sources: [MixerDeviceState]
}

@MainActor
@Observable
final class VolumeMixerService {
    typealias PathBuilder = @Sendable (MixerPathConfiguration, AudioRenderGain, MixerBuildCancellation) throws -> any MixerAudioPath
    static let shared = VolumeMixerService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("VolumeMixerService")
    #endif
    /// Views that list the apps. The mixer page and the menu bar's Sound tab can be open at the same time.
    enum Viewer: Hashable { case page, menuBarTab }
    enum RowState: Equatable {
        case native, starting, restoring, active, noOutput, failed(String)
    }
    private struct Build {
        let token: UInt64
        let configuration: MixerPathConfiguration
        let gain: AudioRenderGain
        let cancellation: MixerBuildCancellation
    }
    private struct Active {
        let configuration: MixerPathConfiguration
        let path: any MixerAudioPath
        let started: TimeInterval
        var lastProgress: (UInt64, UInt64)?
        var progressedAt: TimeInterval
    }
    private struct Failed {
        let configuration: MixerPathConfiguration
        let message: String
    }

    var settings: VolumeMixerSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            apply()
            updatePolling()
            // Nothing was read while no app was changed.
            if inventory == nil { reread() }
        }
    }
    private(set) var apps: [AudioApp] = []
    private(set) var devices: [AudioOutputDevice] = []
    private(set) var defaultUID: String?
    private(set) var states: [String: RowState] = [:]
    private(set) var failure: String?
    /// A read the person asked for (Refresh, or the first one) is running. The every-second background read
    /// leaves it alone, so the Refresh button does not flicker.
    private(set) var refreshing = false
    @ObservationIgnored private(set) var moduleRunning = false
    private let defaults: UserDefaults
    private var settingsObserver: AnyCancellable?
    private let readInventory: @Sendable ([MixerRunningApp]) throws -> MixerInventory
    private let buildPath: PathBuilder
    private let observesHardware: Bool
    private let setupQueue = DispatchQueue(label: "MacPocket.mixer.setup", qos: .userInitiated)
    // Teardown must never wait behind another application's permission prompt.
    private let releaseQueue = DispatchQueue(label: "MacPocket.mixer.release", qos: .userInitiated)
    private let scanQueue = DispatchQueue(label: "MacPocket.mixer.inventory", qos: .utility)
    private let observers = AudioPropertyObservers()
    private let deviceObservers = AudioPropertyObservers()
    @ObservationIgnored private var inventory: MixerInventory?
    @ObservationIgnored private var observedDevices: [AudioObjectID] = []
    @ObservationIgnored private var taps: [String: Active] = [:]
    @ObservationIgnored private var builds: [String: Build] = [:]
    @ObservationIgnored private var retiringBuilds: [String: Set<UInt64>] = [:]
    @ObservationIgnored private var registry = MixerBuildRegistry()
    @ObservationIgnored private var releasing: Set<String> = []
    @ObservationIgnored private var failures: [String: Failed] = [:]
    @ObservationIgnored private var recoveries: [String: Int] = [:]
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var viewers: Set<Viewer> = []
    @ObservationIgnored private var scanInFlight = false
    @ObservationIgnored private var scanAgain = false
    /// A read finished since the module started, successfully or not.
    @ObservationIgnored private var hasRead = false
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private let runningApps = MixerRunningAppsCache()
    @ObservationIgnored private var workspaceObservers: [any NSObjectProtocol] = []

    init(defaults: UserDefaults = .standard, observesHardware: Bool = true,
         readInventory: @escaping @Sendable ([MixerRunningApp]) throws -> MixerInventory = { try MixerInventory.read(running: $0) },
         buildPath: @escaping PathBuilder = { configuration, gain, cancellation in
             try AppAudioTap(processes: configuration.processes, outputUID: configuration.output.device.uid,
                             gain: gain, cancellation: cancellation)
         }) {
        self.defaults = defaults
        self.readInventory = readInventory
        self.buildPath = buildPath
        self.observesHardware = observesHardware
        settings = VolumeMixerSettings.load(from: defaults)
        // Follows Settings › Import and Reset, so the next change does not save the older copy over them.
        settingsObserver = DefaultsKeyObserver.shared.follow([VolumeMixerSettings.storageKey], in: defaults, into: self, \.settings,
                                                             load: VolumeMixerSettings.load(from:))
    }

    func start() {
        guard !moduleRunning else { return }
        moduleRunning = true
        for selector in observesHardware ? [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] : [] {
            observers.add(selector) { [weak self] _, _ in MainActor.assumeIsolated { self?.reread() } }
        }
        // An app can open its audio connection before its launch is announced, and Core Audio reports nothing
        // new afterwards, so a launch or quit reads the mixer again.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            let rereads = name != NSWorkspace.didActivateApplicationNotification
            workspaceObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.runningApps.invalidate()
                    if rereads { self?.reread() }
                }
            })
        }
        reread()
        updatePolling()
    }

    func stopForModule() {
        moduleRunning = false
        generation &+= 1
        timer?.invalidate()
        timer = nil
        observers.removeAll()
        deviceObservers.removeAll()
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers = []
        runningApps.invalidate()
        observedDevices = []
        scanAgain = false
        hasRead = false
        refreshing = false
        for id in Array(builds.keys) { cancelBuild(id) }
        stopAll()
        apps = []
        devices = []
        defaultUID = nil
        inventory = nil
        states = [:]
        failures = [:]
        recoveries = [:]
        failure = nil
    }

    func stopAll() {
        for id in Array(taps.keys) { removeTap(id) }
    }

    func setViewVisible(_ visible: Bool, viewer: Viewer = .page) {
        if visible { viewers.insert(viewer) } else { viewers.remove(viewer) }
        if visible { reread() }
        updatePolling()
    }

    func setVolume(_ volume: Double, for id: String) {
        var entry = settings.entry(for: id)
        entry.volume = volume.isFinite ? min(1.5, max(0, volume)) : 1
        settings.entries[id] = entry
    }
    func toggleMute(for id: String) {
        var entry = settings.entry(for: id)
        entry.muted.toggle()
        settings.entries[id] = entry
    }
    func setOutput(_ uid: String?, for id: String) {
        var entry = settings.entry(for: id)
        entry.outputUID = uid
        entry.outputName = devices.first { $0.uid == uid }?.name
        settings.entries[id] = entry
    }
    func reset(_ id: String) {
        failures[id] = nil
        recoveries[id] = nil
        settings.entries[id] = nil
    }
    /// Whether any app, listed or not, has a volume, mute or output of its own.
    var hasChanges: Bool { settings.entries.values.contains { !$0.isNeutral } }
    /// Changed apps the list does not show, as it holds only apps using sound now.
    var unlistedChangeCount: Int {
        let listed = Set(apps.map(\.id))
        return settings.entries.count { !$0.value.isNeutral && !listed.contains($0.key) }
    }
    func resetAll() {
        failures = [:]
        recoveries = [:]
        settings.entries = [:]
    }
    func retry(_ id: String) {
        failures[id] = nil
        recoveries[id] = nil
        apply()
        refresh()
    }
    func resolution(for id: String) -> MixerOutputResolution {
        .resolve(entry: settings.entry(for: id), devices: devices, defaultUID: defaultUID)
    }

    /// Polls while the page is open, a tap needs its health checked, or a failed read (Core Audio restarting) left
    /// changed apps at their own volume until a read works again. A changed app that starts later is noticed by
    /// the process-list, device and launch listeners, so a stored volume alone keeps no timer.
    private func updatePolling() {
        let recovering = failure != nil && settings.entries.values.contains { !$0.isNeutral }
        let needed = moduleRunning && (!viewers.isEmpty || !taps.isEmpty || !builds.isEmpty || recovering)
        if !needed { timer?.invalidate(); timer = nil; return }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkHealth(); self?.reread() }
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Refresh from the page: shows that the mixer is reading.
    func refresh() {
        guard moduleRunning else { return }
        refreshing = true
        reread()
    }

    /// A read caused by a timer or a listener. Only the first one, with nothing to show yet, is shown as reading;
    /// later ones (also retries after a failed read) leave the Refresh button alone. With no view open and no app
    /// changed nothing is read, and what an earlier read found no longer counts.
    private func reread() {
        guard moduleRunning else { return }
        guard !viewers.isEmpty || hasChanges || refreshing else { inventory = nil; return }
        if !hasRead, !refreshing { refreshing = true }
        if scanInFlight { scanAgain = true; return }
        scanInFlight = true
        let running = runningApps.current(), currentGeneration = generation, read = readInventory
        scanQueue.async { [weak self] in
            let result = Result { try read(running) }
            DispatchQueue.main.async { [weak self] in self?.finishInventory(result, generation: currentGeneration) }
        }
    }

    private func finishInventory(_ result: Result<MixerInventory, Error>, generation scannedGeneration: UInt64) {
        scanInFlight = false
        guard moduleRunning else { return }
        hasRead = true
        if refreshing, !scanAgain { refreshing = false }
        if scannedGeneration == generation {
            switch result {
            case .success(let fresh):
                // Polled every second: write only changes so unchanged rows are not re-evaluated.
                inventory = fresh
                if apps != fresh.apps { apps = fresh.apps }
                let freshDevices = fresh.devices.map(\.device)
                if devices != freshDevices { devices = freshDevices }
                if defaultUID != fresh.defaultUID { defaultUID = fresh.defaultUID }
                if failure != nil { failure = nil }
                observeDevices(fresh.devices.map { $0.device.objectID })
                apply()
                checkHealth()
            case .failure(let error):
                // An unreadable inventory is not evidence that devices/apps still exist. Restore native
                // audio.
                failure = error.localizedDescription
                for id in Array(builds.keys) { cancelBuild(id) }
                stopAll()
                inventory = nil
                states = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, .failed(error.localizedDescription)) })
                updatePolling()
            }
        }
        if scanAgain || scannedGeneration != generation { scanAgain = false; reread() }
    }

    private func observeDevices(_ ids: [AudioObjectID]) {
        guard observesHardware else { return }
        let sorted = ids.sorted()
        guard observedDevices != sorted else { return }
        deviceObservers.removeAll()
        observedDevices = sorted
        for id in sorted {
            for selector in [kAudioDevicePropertyNominalSampleRate, kAudioDevicePropertyDeviceIsAlive] {
                deviceObservers.add(selector, object: id) { [weak self] _, _ in MainActor.assumeIsolated { self?.reread() } }
            }
            deviceObservers.add(kAudioDevicePropertyStreamConfiguration, object: id, scope: kAudioDevicePropertyScopeOutput) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.reread() }
            }
        }
    }

    private func configuration(for app: AudioApp) -> MixerPathConfiguration? {
        guard let inventory else { return nil }
        let resolved = resolution(for: app.id)
        guard resolved.needsTap, let output = inventory.devices.first(where: { $0.device.uid == resolved.effectiveUID }) else { return nil }
        // A silent process may temporarily report no source devices. Retain the previous source fingerprint.
        let sourceIDs = app.sourceDevices.isEmpty ? taps[app.id]?.configuration.sources.map { $0.device.objectID } ?? [] : app.sourceDevices
        return .init(processes: app.processes, launchTime: app.launchTime, output: output,
                     sources: inventory.devices.filter { sourceIDs.contains($0.device.objectID) })
    }

    private func apply() {
        defer { updatePolling() }
        guard moduleRunning, inventory != nil else { return }
        let desired = Dictionary(uniqueKeysWithValues: apps.compactMap { app in configuration(for: app).map { (app.id, $0) } })
        for (id, build) in builds where desired[id] != build.configuration { cancelBuild(id) }
        for (id, active) in taps where desired[id] != active.configuration { removeTap(id); recoveries[id] = nil }
        failures = failures.filter { desired[$0.key] == $0.value.configuration }
        var nextStates: [String: RowState] = [:]
        for app in apps {
            let id = app.id
            if releasing.contains(id) { nextStates[id] = .restoring; continue }
            guard let config = desired[id] else {
                nextStates[id] = !settings.entry(for: id).isNeutral && resolution(for: id).effectiveUID == nil ? .noOutput : .native
                continue
            }
            let gain = settings.entry(for: id).gain
            if let active = taps[id] { active.path.gain.value = gain; nextStates[id] = .active; continue }
            if let failed = failures[id] { nextStates[id] = .failed(failed.message); continue }
            nextStates[id] = .starting
            if let build = builds[id] { build.gain.value = gain; continue }
            guard !releasing.contains(id), retiringBuilds[id, default: []].isEmpty, let token = registry.begin(id) else { continue }
            let build = Build(token: token, configuration: config, gain: AudioRenderGain(gain), cancellation: MixerBuildCancellation())
            builds[id] = build
            let builder = buildPath, cleanup = releaseQueue
            setupQueue.async { [weak self] in
                let result = Result {
                    try build.cancellation.check()
                    let path = try builder(config, build.gain, build.cancellation)
                    if build.cancellation.isCancelled { path.invalidate(); throw CancellationError() }
                    return path
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { if case .success(let path) = result { cleanup.async { path.invalidate() } }; return }
                    self.finishBuild(id, result: result, build: build)
                }
            }
        }
        if states != nextStates { states = nextStates }
    }

    private func cancelBuild(_ id: String) {
        if let build = builds.removeValue(forKey: id) {
            build.cancellation.cancel()
            retiringBuilds[id, default: []].insert(build.token)
        }
        registry.invalidate(id)
    }

    private func finishBuild(_ id: String, result: Result<any MixerAudioPath, Error>, build: Build) {
        guard registry.finish(id, token: build.token) else {
            if case .success(let path) = result {
                releaseQueue.async { [weak self] in
                    path.invalidate()
                    DispatchQueue.main.async { self?.finishRetiringBuild(id, token: build.token) }
                }
            } else { finishRetiringBuild(id, token: build.token) }
            return
        }
        builds[id] = nil
        guard moduleRunning, let app = apps.first(where: { $0.id == id }), configuration(for: app) == build.configuration else {
            if case .success(let path) = result { releaseQueue.async { path.invalidate() } }
            apply()
            return
        }
        switch result {
        case .success(let path):
            path.gain.value = settings.entry(for: id).gain
            let now = ProcessInfo.processInfo.systemUptime
            taps[id] = Active(configuration: build.configuration, path: path, started: now, progressedAt: now)
        case .failure(let error):
            failures[id] = .init(configuration: build.configuration, message: error.localizedDescription)
        }
        apply()
    }

    private func finishRetiringBuild(_ id: String, token: UInt64) {
        retiringBuilds[id]?.remove(token)
        if retiringBuilds[id]?.isEmpty == true { retiringBuilds[id] = nil }
        apply()
    }

    private func removeTap(_ id: String) {
        guard let active = taps.removeValue(forKey: id) else { return }
        releasing.insert(id)
        releaseQueue.async { [weak self] in
            active.path.invalidate()
            DispatchQueue.main.async { [weak self] in
                self?.releasing.remove(id)
                self?.apply()
            }
        }
    }

    private func checkHealth(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        for id in Array(taps.keys) {
            guard var active = taps[id], let app = apps.first(where: { $0.id == id }) else { continue }
            let progress = active.path.progress
            if let progress, active.lastProgress?.0 != progress.capture && active.lastProgress?.1 != progress.output {
                active.progressedAt = now
            }
            if !app.playing { active.progressedAt = now }
            active.lastProgress = progress.map { ($0.capture, $0.output) }
            taps[id] = active
            let stalled = app.playing && now - active.progressedAt > 2
            if active.path.needsRebuild || stalled {
                let attempts = recoveries[id, default: 0]
                recoveries[id] = attempts + 1
                if attempts >= 1 {
                    failures[id] = .init(configuration: active.configuration,
                        message: String(localized: "Ses yolu durdu; uygulamanın kendi sesine dönüldü. Yeniden dene."))
                }
                removeTap(id)
                apply()
            } else if now - active.started > 10 { recoveries[id] = nil }
        }
    }

    #if DEBUG
    func diagnosticCheckHealth(after seconds: TimeInterval) {
        checkHealth(now: ProcessInfo.processInfo.systemUptime + seconds)
    }
    var moduleDiagnosticResources: [String: Int] {
        ["timer": timer?.isValid == true ? 1 : 0, "taps": taps.count, "pending": builds.count + retiringBuilds.values.reduce(0) { $0 + $1.count },
         "releasing": releasing.count, "listeners": observers.count + deviceObservers.count + workspaceObservers.count, "inventoryRead": scanInFlight ? 1 : 0,
         // Summed over the running taps: a count that keeps rising means audible gaps or skips in the mixed sound.
         "underruns": Int(clamping: taps.values.reduce(UInt64(0)) { $0 &+ ($1.path.glitches?.underruns ?? 0) }),
         "resyncs": Int(clamping: taps.values.reduce(UInt64(0)) { $0 &+ ($1.path.glitches?.resyncs ?? 0) })]
    }
    #endif
}
