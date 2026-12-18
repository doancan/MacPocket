import AppKit
import ApplicationServices
import MacPocketCore

/// Global shortcuts that move and resize the focused window.
@MainActor
final class WindowLayoutService: ObservableObject {
    static let shared = WindowLayoutService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("WindowLayoutService")
    #endif
    private(set) var moduleRunning = false

    @Published var settings: WindowLayoutSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: .standard)
            registerShortcuts()
            WindowArrangementService.shared.update(running: moduleRunning, settings: settings)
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
    private var lastPress: (action: WindowLayoutAction, step: Int, at: Date, window: FocusedWindow)?
    /// Frames before each change, newest last, so Restore can step back. Bounded.
    private var undo: [(window: FocusedWindow, frame: CGRect)] = []
    private static let undoLimit = 50

    private init() {
        settings = WindowLayoutSettings.load(from: .standard)
    }

    func stopForModule() {
        moduleRunning = false
        hotKeys.values.forEach { $0.unregister() }
        hotKeys = [:]
        presetHotKeys.values.forEach { $0.unregister() }
        presetHotKeys = [:]
        refused = []
        refusedPresets = []
        lastPress = nil
        WindowArrangementService.shared.update(running: false, settings: settings)
    }

    func start() {
        guard !moduleRunning, PocketModule.windowLayout.isAvailable() else { return }
        moduleRunning = true
        registerShortcuts()
        WindowArrangementService.shared.update(running: true, settings: settings)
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

    func perform(_ action: WindowLayoutAction) {
        guard moduleRunning else { return }
        guard AXIsProcessTrusted() else {
            message = String(localized: "Pencereleri taşımak için MacPocket’e Erişilebilirlik izni ver.")
            return
        }
        guard let window = FocusedWindow.current(), let axFrame = window.frame,
              let primaryHeight = NSScreen.screens.first?.frame.maxY else {
            NSSound.beep()
            return
        }
        let frame = WindowLayoutGeometry.flip(axFrame, primaryHeight: primaryHeight)
        guard let screen = Self.screen(for: frame) else { return }

        if action == .restore {
            guard let index = undo.lastIndex(where: { $0.window.isSame(as: window) }) else { NSSound.beep(); return }
            let previous = undo.remove(at: index).frame
            window.setFrame(WindowLayoutGeometry.flip(previous, primaryHeight: primaryHeight))
            lastPress = nil
            return
        }

        let target: CGRect?
        switch action {
        case .nextDisplay, .previousDisplay:
            lastPress = nil
            target = Self.neighbour(of: screen, forward: action == .nextDisplay)
                .map { WindowLayoutGeometry.move(frame, from: screen.visibleFrame, to: $0.visibleFrame) }
        default:
            let previous = lastPress.flatMap { $0.window.isSame(as: window) ? ($0.action, $0.step, $0.at) : nil }
            let step = WindowLayoutGeometry.nextStep(previous: previous, action: action, now: Date(), cycling: settings.cycleOnRepeat)
            target = WindowLayoutGeometry.frame(for: action, in: screen.visibleFrame, gap: settings.gap, step: step, current: frame)
            lastPress = (action, step, Date(), window)
        }
        guard let target else { NSSound.beep(); return }
        guard window.setFrame(WindowLayoutGeometry.flip(target, primaryHeight: primaryHeight)) else {
            message = String(localized: "Bu pencere taşınmaya veya yeniden boyutlandırılmaya izin vermiyor.")
            return
        }
        remember(window, frame)
        keepOnScreen(window, target: target, area: screen.visibleFrame, primaryHeight: primaryHeight)
    }

    /// Gives the focused window the preset's exact size (in points), keeping its top-left corner or centring it.
    func resize(to presetID: WindowSizePreset.ID) {
        guard moduleRunning, let preset = settings.sizePresets.first(where: { $0.id == presetID }) else { return }
        guard AXIsProcessTrusted() else {
            message = String(localized: "Pencereleri taşımak için MacPocket’e Erişilebilirlik izni ver.")
            return
        }
        guard let window = FocusedWindow.current(), let axFrame = window.frame,
              let primaryHeight = NSScreen.screens.first?.frame.maxY else {
            NSSound.beep()
            return
        }
        let frame = WindowLayoutGeometry.flip(axFrame, primaryHeight: primaryHeight)
        guard let screen = Self.screen(for: frame) else { return }
        let area = screen.visibleFrame
        let target = WindowLayoutGeometry.sized(CGSize(width: preset.width, height: preset.height), from: frame, in: area,
                                                centered: settings.centersSizedWindows)
        lastPress = nil
        guard window.setFrame(WindowLayoutGeometry.flip(target, primaryHeight: primaryHeight)) else {
            message = String(localized: "Bu pencere taşınmaya veya yeniden boyutlandırılmaya izin vermiyor.")
            return
        }
        remember(window, frame)
        keepOnScreen(window, target: target, area: area, primaryHeight: primaryHeight)
        let placed = window.frame.map { WindowLayoutGeometry.flip($0, primaryHeight: primaryHeight).size }
        if let placed, abs(placed.width - CGFloat(preset.width)) > 1 || abs(placed.height - CGFloat(preset.height)) > 1 {
            // The screen is smaller than the preset, or the app has its own minimum or maximum size.
            message = String(localized: "Pencere \(preset.title) olamadı; \(Int(placed.width.rounded())) × \(Int(placed.height.rounded())) oldu.")
        }
    }

    /// An app with a minimum size keeps a larger window than the target; it is moved against the edge the target
    /// hugs, so no part of it ends up off the screen.
    private func keepOnScreen(_ window: FocusedWindow, target: CGRect, area: CGRect, primaryHeight: CGFloat) {
        guard let placed = window.frame.map({ WindowLayoutGeometry.flip($0, primaryHeight: primaryHeight) }),
              placed.width > target.width + 1 || placed.height > target.height + 1 else { return }
        window.setFrame(WindowLayoutGeometry.flip(WindowLayoutGeometry.fit(placed.size, toward: target, in: area), primaryHeight: primaryHeight))
    }

    private func remember(_ window: FocusedWindow, _ frame: CGRect) {
        // A cycle of repeated presses counts as one change: keep only the frame before the first press.
        if let last = undo.last, last.window.isSame(as: window), lastPress.map({ $0.step > 0 }) == true { return }
        undo.append((window, frame))
        if undo.count > Self.undoLimit { undo.removeFirst(undo.count - Self.undoLimit) }
    }

    /// The screen holding most of the window.
    private static func screen(for frame: CGRect) -> NSScreen? {
        NSScreen.screens.max { $0.frame.intersection(frame).area < $1.frame.intersection(frame).area } ?? NSScreen.main
    }

    /// Screens ordered left to right (then top to bottom), wrapping around.
    private static func neighbour(of screen: NSScreen, forward: Bool) -> NSScreen? {
        let ordered = NSScreen.screens.sorted { ($0.frame.minX, -$0.frame.maxY) < ($1.frame.minX, -$1.frame.maxY) }
        guard ordered.count > 1, let index = ordered.firstIndex(of: screen) else { return nil }
        return ordered[(index + (forward ? 1 : ordered.count - 1)) % ordered.count]
    }

    func dismissMessage() { message = nil }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}

#if DEBUG
extension WindowLayoutService {
    var moduleDiagnosticResources: [String: Int] {
        ["hotKeys": hotKeys.count + presetHotKeys.count].merging(WindowArrangementService.shared.moduleDiagnosticResources) { $1 }
    }
}
#endif
