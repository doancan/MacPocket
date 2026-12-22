import AppKit
import MacPocketCore

/// Global shortcuts that move and resize the focused window.
@MainActor
final class WindowLayoutService: ObservableObject {
    static let shared = WindowLayoutService(defaults: .standard, system: .live, arrangements: .shared)
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("WindowLayoutService")
    #endif
    private(set) var moduleRunning = false

    @Published var settings: WindowLayoutSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            registerShortcuts()
            arrangements.update(running: moduleRunning, settings: settings)
        }
    }
    /// Shortcuts macOS refused (usually taken by another app).
    @Published private(set) var refused: [WindowLayoutAction] = []
    /// Size presets whose shortcut macOS refused.
    @Published private(set) var refusedPresets: Set<WindowSizePreset.ID> = []
    @Published private(set) var message: String?
    /// Suspends every shortcut while one is being recorded in Settings.
    var recording = false { didSet { registerShortcuts() } }

    private var hotKeys: [WindowLayoutAction: PocketGlobalHotKey] = [:]
    private var presetHotKeys: [WindowSizePreset.ID: PocketGlobalHotKey] = [:]
    private let defaults: UserDefaults
    private let system: WindowLayoutSystem
    private let arrangements: WindowArrangementService
    private let mover: WindowLayoutMover
    /// The press being carried out. Every other press waits for it, so presses apply in order and a cycle steps on
    /// from the frame the previous press left.
    private var running: (id: UInt64, task: Task<Void, Never>)?
    /// The one press allowed to wait behind the running one. A newer press replaces it, so an app that stops
    /// answering never builds a backlog that replays through every position once it recovers.
    private var waiting: (id: UInt64, task: Task<Void, Never>)?
    /// Every press not finished yet, so turning the module off stops each one, including the one in progress.
    private var unfinished: [UInt64: Task<Void, Never>] = [:]
    private var nextPress: UInt64 = 0

    init(defaults: UserDefaults, system: WindowLayoutSystem, arrangements: WindowArrangementService) {
        self.defaults = defaults
        self.system = system
        self.arrangements = arrangements
        mover = WindowLayoutMover(focusedWindow: system.focusedWindow)
        settings = WindowLayoutSettings.load(from: defaults)
    }

    func stopForModule() {
        moduleRunning = false
        hotKeys.values.forEach { $0.unregister() }
        hotKeys = [:]
        presetHotKeys.values.forEach { $0.unregister() }
        presetHotKeys = [:]
        refused = []
        refusedPresets = []
        // A cancelled press stops before it moves the window.
        unfinished.values.forEach { $0.cancel() }
        let mover = mover
        enqueue({ await mover.forgetLastPress(); return .stopped }, preset: nil)
        arrangements.update(running: false, settings: settings)
    }

    func start() {
        guard !moduleRunning, PocketModule.windowLayout.isAvailable(in: defaults) else { return }
        moduleRunning = true
        registerShortcuts()
        arrangements.update(running: true, settings: settings)
    }

    private func registerShortcuts() {
        let active = moduleRunning && settings.enabled && !recording
        let conflicts = Set(settings.conflicts)
        var refused: [WindowLayoutAction] = []
        for action in WindowLayoutAction.allCases {
            let hotKey = hotKeys[action] ?? PocketGlobalHotKey(owner: .windowLayout(action)) { [weak self] in self?.perform(action) }
            hotKeys[action] = hotKey
            guard active, !conflicts.contains(action), let combo = settings.shortcut(for: action) else {
                hotKey.unregister()
                continue
            }
            if !hotKey.register(combo) { refused.append(action) }
        }
        self.refused = refused
        registerPresetShortcuts(active: active)
    }

    private func registerPresetShortcuts(active: Bool) {
        let conflicts = settings.presetConflicts
        let presets = settings.sizePresets
        for (id, hotKey) in presetHotKeys where !presets.contains(where: { $0.id == id }) {
            hotKey.unregister()
            presetHotKeys[id] = nil
        }
        var refused: Set<WindowSizePreset.ID> = []
        for (index, preset) in presets.enumerated() {
            let id = preset.id
            let hotKey = presetHotKeys[id] ?? PocketGlobalHotKey(owner: .windowSizePreset(preset, index: index)) { [weak self] in
                self?.resize(to: id)
            }
            presetHotKeys[id] = hotKey
            guard active, !conflicts.contains(id), let combo = preset.shortcut else {
                hotKey.unregister()
                continue
            }
            if !hotKey.register(combo) { refused.insert(id) }
        }
        refusedPresets = refused
    }

    // MARK: Performing

    @discardableResult
    func perform(_ action: WindowLayoutAction) -> Task<Void, Never>? {
        guard moduleRunning else { return nil }
        guard system.accessibilityTrusted() else {
            message = String(localized: "Pencereleri taşımak için MacPocket’e Erişilebilirlik izni ver.")
            return nil
        }
        let mover = mover, pressedAt = Date(), settings = settings, screens = system.screens()
        return enqueue({ await mover.place(action, pressedAt: pressedAt, settings: settings, screens: screens) }, preset: nil)
    }

    /// Gives the focused window the preset's exact size (in points), keeping its top-left corner or centring it.
    @discardableResult
    func resize(to presetID: WindowSizePreset.ID) -> Task<Void, Never>? {
        guard moduleRunning, let preset = settings.sizePresets.first(where: { $0.id == presetID }) else { return nil }
        guard system.accessibilityTrusted() else {
            message = String(localized: "Pencereleri taşımak için MacPocket’e Erişilebilirlik izni ver.")
            return nil
        }
        let mover = mover, size = CGSize(width: preset.width, height: preset.height)
        let centered = settings.centersSizedWindows, screens = system.screens()
        return enqueue({ await mover.resize(to: size, centered: centered, screens: screens) }, preset: preset)
    }

    /// Runs `move` once the running press has finished, then reports its outcome here on the main actor. At most
    /// one press waits: a newer one takes its place, and the replaced press does nothing.
    @discardableResult
    private func enqueue(_ move: @escaping @Sendable () async -> WindowLayoutOutcome, preset: WindowSizePreset?) -> Task<Void, Never> {
        let id = nextPress
        nextPress &+= 1
        let previous = running?.task
        let press = Task { [weak self] in
            defer { self?.finish(id) }
            await previous?.value
            guard !Task.isCancelled else { return }
            let outcome = await move()
            guard !Task.isCancelled else { return }
            self?.show(outcome, preset: preset)
        }
        // Added before the press can run: it starts on the main actor only after this method returns.
        unfinished[id] = press
        if running == nil {
            running = (id, press)
        } else {
            waiting?.task.cancel()
            waiting = (id, press)
        }
        return press
    }

    private func finish(_ id: UInt64) {
        unfinished[id] = nil
        guard running?.id == id else { return }
        running = waiting
        waiting = nil
    }

    private func show(_ outcome: WindowLayoutOutcome, preset: WindowSizePreset?) {
        switch outcome {
        case .placed, .stopped:
            break
        case .failed:
            system.beep()
        case .refused:
            message = String(localized: "Bu pencere taşınmaya veya yeniden boyutlandırılmaya izin vermiyor.")
        case let .placedAtOtherSize(placed):
            // The screen is smaller than the preset, or the app has its own minimum or maximum size.
            guard let preset else { return }
            message = String(localized: "Pencere \(preset.title) olamadı; \(Int(placed.width.rounded())) × \(Int(placed.height.rounded())) oldu.")
        }
    }

    func dismissMessage() { message = nil }
}

#if DEBUG
extension WindowLayoutService {
    var moduleDiagnosticResources: [String: Int] {
        ["hotKeys": hotKeys.count + presetHotKeys.count].merging(arrangements.moduleDiagnosticResources) { $1 }
    }
}
#endif
