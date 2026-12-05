import AppKit
import ApplicationServices
import MacPocketCore

@MainActor
final class DockPreviewService: ObservableObject {
    static let shared = DockPreviewService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("DockPreviewService")
    #endif
    @Published var settings = DockPreviewSettings.load() {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            applySettingsChange(from: oldValue)
        }
    }
    @Published private(set) var trusted = AXIsProcessTrusted()
    @Published private(set) var captureAllowed = WindowPreviewProvider.permitted
    @Published private(set) var windows: [SwitchableWindow] = []
    @Published private(set) var thumbnails: [String: NSImage] = [:]
    @Published private(set) var unavailableImages: Set<String> = []
    @Published private(set) var target: DockHoverItem?
    @Published var selectedID: String?
    @Published private(set) var loading = false
    @Published private(set) var partial = false
    @Published private(set) var otherSpacesVisible = false
    @Published private(set) var message: String?
    @Published private(set) var actionBusyID: String?
    @Published private(set) var monitorFailed = false
    @Published private(set) var layout = DockPreviewLayout.compute(count: 1, icon: .zero, visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 800),
                                                                   edge: .bottom)
    /// Keyboard hints only make sense once the panel has key focus (after a click); a hover-opened panel has none.
    @Published private(set) var panelIsKey = false
    @Published private(set) var hiddenMinimized = 0
    /// "Küçültülmüşleri Göster" in an empty panel reveals them for this panel only; the setting stays as chosen.
    @Published private(set) var revealMinimized = false
    private(set) var moduleRunning = false
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var appObserver: NSObjectProtocol?
    private var defaultsObserver: NSObjectProtocol?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var pointerTask: Task<Void, Never>?
    private var hoverTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var catalogTask: Task<Void, Never>?
    private var thumbnailTask: Task<Void, Never>?
    private var actionTask: Task<Void, Never>?
    private var resolver = DockItemResolver()
    private var catalog = WindowCatalog()
    private var previews = WindowPreviewProvider()
    private var applicationCommander: any DockApplicationCommanding
    private var hoverPolicy = DockHoverPolicy()
    /// Opening order needs observed creation events; the shared lifecycle observation runs only while previews are
    /// on with that order chosen.
    private let lifecycleObservation = WindowLifecycleObservation()
    private var lifecycleLeased = false
    /// The last catalog read, kept so order and filter changes re-project without another read.
    private var catalogWindows: [SwitchableWindow] = []
    private var candidate: DockHoverItem?
    private var session = UUID()
    private var monitorSession = UUID()
    private var pointer = CGPoint.zero
    private var visibleIDs: Set<String> = []
    private var attemptedIDs: Set<String> = []
    private var menuDepth = 0
    private var keyboardPointer: CGPoint?
    #if DEBUG
    private var diagnosticMode = false
    private(set) var diagnosticIgnoredEvents: [String] = []
    #endif
    private lazy var panel = DockPreviewPanelController(service: self)
    private init(applicationCommander: any DockApplicationCommanding = DockApplicationCommander()) {
        self.applicationCommander = applicationCommander
    }

    var edge: DockEdge {
        DockEdge(rawValue: UserDefaults.standard.persistentDomain(forName: "com.apple.dock")?["orientation"] as? String ?? "bottom") ?? .bottom
    }
    var selected: SwitchableWindow? { windows.first { $0.id == selectedID } }
    var menuIsOpen: Bool { menuDepth > 0 }

    func start() {
        guard !moduleRunning, PocketModule.dockPreview.isAvailable() else { return }
        moduleRunning = true
        settings = DockPreviewSettings.load()
        appObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                #if DEBUG
                if self?.diagnosticMode == true { self?.diagnosticIgnoredEvents.append("applicationActivated"); return }
                #endif
                self?.updatePermissions()
            }
        }
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let saved = DockPreviewSettings.load()
                if self.settings != saved { self.settings = saved }
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let processID = app?.processIdentifier
                let bundleID = app?.bundleIdentifier
                MainActor.assumeIsolated {
                    #if DEBUG
                    if self?.diagnosticMode == true { self?.diagnosticIgnoredEvents.append(name.rawValue); return }
                    #endif
                    self?.handleWorkspaceChange(name, processID: processID, bundleID: bundleID)
                }
            })
        }
        workspaceObservers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        })
        updatePermissions()
    }

    private func applySettingsChange(from old: DockPreviewSettings) {
        if settings.enabled != old.enabled || settings.excludedPaths != old.excludedPaths {
            close()
            reconcileMonitoring()
            return
        }
        if settings.thumbnails != old.thumbnails || settings.live != old.live || settings.previewSize != old.previewSize {
            restartThumbnails()
        }
        if settings.windowOrder != old.windowOrder { reconcileLifecycleLease() }
        if settings.windowOrder != old.windowOrder || settings.showMinimized != old.showMinimized
            || settings.currentSpaceOnly != old.currentSpaceOnly || settings.previewSize != old.previewSize {
            reproject()
        }
    }

    func handleWorkspaceChange(_ name: Notification.Name, processID: Int32?, bundleID: String?) {
        if name == NSWorkspace.didActivateApplicationNotification, processID == getpid() { return }
        if (name == NSWorkspace.didActivateApplicationNotification || name == NSWorkspace.activeSpaceDidChangeNotification), actionBusyID != nil { return }
        if name == NSWorkspace.didTerminateApplicationNotification, let processID, bundleID != "com.apple.dock",
           target?.processIDs.contains(processID) != true, candidate?.processIDs.contains(processID) != true { return }
        close()
        if name == NSWorkspace.didTerminateApplicationNotification { resolver = DockItemResolver() }
    }

    func stopForModule() {
        moduleRunning = false
        close()
        removeMonitors()
        if let appObserver { NotificationCenter.default.removeObserver(appObserver) }
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        appObserver = nil
        defaultsObserver = nil
        for observer in workspaceObservers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        workspaceObservers = []
        hoverPolicy = DockHoverPolicy()
        resolver = DockItemResolver()
        catalog = WindowCatalog()
        previews = WindowPreviewProvider()
    }

    func updatePermissions() {
        trusted = AXIsProcessTrusted()
        captureAllowed = WindowPreviewProvider.permitted
        if !trusted { close() }
        if !captureAllowed {
            thumbnailTask?.cancel()
            thumbnailTask = nil
            if !thumbnails.isEmpty { thumbnails = [:] }
            attemptedIDs = []
            if !unavailableImages.isEmpty { unavailableImages = [] }
        } else { scheduleThumbnails() }
        reconcileMonitoring()
    }

    func requestAccessibility() {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        updatePermissions()
    }

    private func reconcileMonitoring() {
        guard moduleRunning, settings.enabled, trusted else { removeMonitors(); monitorFailed = false; return }
        guard globalMonitor == nil, localMonitor == nil else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated { self?.handlePointer(event) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated { self?.handlePointer(event) }
            return event
        }
        monitorFailed = globalMonitor == nil || localMonitor == nil
        if monitorFailed { removeMonitors() }
        reconcileLifecycleLease()
    }

    private func reconcileLifecycleLease() {
        let wanted = globalMonitor != nil && settings.windowOrder == .creation
        guard wanted != lifecycleLeased else { return }
        lifecycleLeased = wanted
        if wanted { lifecycleObservation.start() } else { lifecycleObservation.stop() }
    }

    private func removeMonitors() {
        monitorSession = UUID()
        pointerTask?.cancel()
        pointerTask = nil
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        reconcileLifecycleLease()
    }

    private func handlePointer(_ event: NSEvent) {
        guard moduleRunning, settings.enabled, menuDepth == 0 else { return }
        pointer = NSEvent.mouseLocation
        let inside = panel.frame?.contains(pointer) == true && panel.isVisible
        if event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .scrollWheel {
            // Idle clicks and scrolls happen all the time; only a preview or a pending one has anything to dismiss.
            if !inside, panel.isVisible || candidate != nil { dismiss() }
            return
        }
        if inside { hideTask?.cancel(); hideTask = nil; return }
        let bridge = target.map { item in panel.frame.map { DockPreviewGeometry.keepsOpen(point: pointer, icon: item.iconFrame, panel: $0, edge: edge) } ?? false } ?? false
        if bridge { hideTask?.cancel(); hideTask = nil } else { scheduleHide() }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }),
              DockPreviewGeometry.nearDock(pointer, screen: screen.frame, edge: edge) else {
            _ = hoverPolicy.decide(hovered: nil, shown: nil)
            cancelPendingHover()
            return
        }
        requestPointerProbe()
    }

    private func requestPointerProbe() {
        guard moduleRunning, settings.enabled, trusted, pointerTask == nil,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }),
              DockPreviewGeometry.nearDock(pointer, screen: screen.frame, edge: edge) else { return }
        let generation = monitorSession
        pointerTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
            guard let self else { return }
            guard let primary = NSScreen.screens.first?.frame.maxY else { pointerTask = nil; return }
            let point = pointer
            let item = await resolver.item(at: point, primaryHeight: primary)
            guard !Task.isCancelled, monitorSession == generation, moduleRunning else { return }
            pointerTask = nil
            guard hypot(pointer.x - point.x, pointer.y - point.y) < 24 else { requestPointerProbe(); return }
            if let item, !settings.isExcluded(item.applicationURL) { receiveHover(item) }
            else { _ = hoverPolicy.decide(hovered: nil, shown: nil); cancelPendingHover() }
        }
    }

    private func cancelPendingHover() {
        if candidate != nil { candidate = nil }
        hoverTask?.cancel()
        hoverTask = nil
    }

    private func receiveHover(_ item: DockHoverItem) {
        switch hoverPolicy.decide(hovered: item.applicationURL, shown: panel.isVisible ? target?.applicationURL : nil) {
        case .ignore:
            cancelPendingHover()
            return
        case .keep:
            hideTask?.cancel()
            hideTask = nil
            target = item
            return
        case .switchNow:
            show(item, focus: false)
            return
        case .schedule:
            hideTask?.cancel()
            hideTask = nil
        }
        if candidate?.applicationURL == item.applicationURL, hoverTask != nil { candidate = item; return }
        hoverTask?.cancel()
        candidate = item
        let generation = monitorSession
        hoverTask = Task { [weak self] in
            guard let self else { return }
            do { try await Task.sleep(for: .milliseconds(settings.hoverDelayMilliseconds)) } catch { return }
            guard generation == monitorSession, moduleRunning, let item = candidate,
                  item.iconFrame.insetBy(dx: -10, dy: -10).contains(NSEvent.mouseLocation) else { hoverTask = nil; return }
            hoverTask = nil
            show(item, focus: false)
        }
    }

    private func scheduleHide() {
        guard panel.isVisible, hideTask == nil else { return }
        hideTask = Task { [weak self] in
            guard let self else { return }
            do { try await Task.sleep(for: .milliseconds(settings.hideDelayMilliseconds)) } catch { return }
            close()
        }
    }

    func menuChanged(_ open: Bool) {
        menuDepth = max(0, menuDepth + (open ? 1 : -1))
        if open { hideTask?.cancel(); hideTask = nil }
    }

    func show(_ item: DockHoverItem, focus: Bool) {
        close()
        guard moduleRunning else { return }
        target = item
        loading = true
        captureAllowed = WindowPreviewProvider.permitted
        updateLayout(anchor: item.iconFrame)
        panel.show(focus: focus)
        let generation = session
        catalogTask = Task { [weak self] in
            guard let self else { return }
            repeat {
                let report = await catalog.snapshot(processIDs: target?.processIDs ?? item.processIDs, includingCurrentApplication: true, matchingApplicationURL: item.applicationURL)
                guard !Task.isCancelled, generation == session, moduleRunning else { return }
                apply(report)
                do { try await Task.sleep(for: .milliseconds(2500)) } catch { return }
            } while generation == session
        }
    }

    private func apply(_ report: WindowCatalogReport) {
        catalogWindows = report.windows
        if loading { loading = false }
        if partial != report.partial { partial = report.partial }
        if otherSpacesVisible != report.otherSpacesVisible { otherSpacesVisible = report.otherSpacesVisible }
        reproject()
    }

    /// Re-applies order, minimized and Space filters to the last catalog read, so a settings change shows at once.
    private func reproject() {
        guard target != nil else { return }
        var options = settings
        if revealMinimized { options.showMinimized = true }
        let projection = DockPreviewProjection(catalogWindows, settings: options)
        let previous = windows.map(\.id)
        if windows != projection.windows { windows = projection.windows }
        if hiddenMinimized != projection.hiddenMinimized { hiddenMinimized = projection.hiddenMinimized }
        let next = DockPreviewSelection.retained(selectedID, previous: previous, current: windows.map(\.id))
        if selectedID != next { selectedID = next }
        let live = Set(windows.map(\.id))
        visibleIDs.formIntersection(live)
        if thumbnails.keys.contains(where: { !live.contains($0) }) { thumbnails = thumbnails.filter { live.contains($0.key) } }
        if !unavailableImages.isSubset(of: live) { unavailableImages.formIntersection(live) }
        if let target { updateLayout(anchor: target.iconFrame) }
        scheduleThumbnails()
    }

    func showMinimizedInThisPanel() {
        guard !revealMinimized else { return }
        revealMinimized = true
        reproject()
    }

    /// The panel's frame and card grid for the current window count and size; the panel view reads it.
    private func updateLayout(anchor: CGRect) {
        guard !menuIsOpen else { return }
        let midpoint = CGPoint(x: anchor.midX, y: anchor.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(midpoint) }) ?? NSScreen.main else { return }
        let computed = DockPreviewLayout.compute(count: windows.count, icon: anchor, visibleFrame: screen.visibleFrame, edge: edge,
                                                 size: settings.previewSize)
        if layout != computed { layout = computed }
        panel.place(computed.frame)
    }

    func setVisible(_ id: String, _ visible: Bool) {
        if visible { visibleIDs.insert(id) }
        else { visibleIDs.remove(id); thumbnails[id] = nil; attemptedIDs.remove(id); unavailableImages.remove(id) }
        scheduleThumbnails()
    }

    private func scheduleThumbnails() {
        #if DEBUG
        if diagnosticMode { return }
        #endif
        guard moduleRunning, panel.isVisible, settings.thumbnails, captureAllowed, thumbnailTask == nil else { return }
        let generation = session
        thumbnailTask = Task { [weak self] in
            guard let self else { return }
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            repeat {
                guard WindowPreviewProvider.permitted else {
                    captureAllowed = false
                    thumbnails = [:]
                    attemptedIDs = []
                    unavailableImages = []
                    thumbnailTask = nil
                    return
                }
                let capture = settings.previewSize.metrics.capturePixels
                let targets = windows.filter { visibleIDs.contains($0.id) && !$0.minimized && $0.windowID != nil && (settings.live || !attemptedIDs.contains($0.id)) }.prefix(16)
                await withTaskGroup(of: (String, WindowImage?).self) { group in
                    var iterator = targets.makeIterator()
                    for _ in 0..<3 {
                        guard let window = iterator.next() else { break }
                        group.addTask { [previews] in (window.id, try? await previews.image(for: window, maxPixels: capture)) }
                    }
                    for await (id, image) in group {
                        guard !Task.isCancelled, generation == session else { group.cancelAll(); return }
                        if visibleIDs.contains(id) {
                            attemptedIDs.insert(id)
                            if let image { thumbnails[id] = NSImage(cgImage: image.cgImage, size: .zero); unavailableImages.remove(id) }
                            else { thumbnails[id] = nil; unavailableImages.insert(id) }
                        }
                        if let window = iterator.next() {
                            group.addTask { [previews] in (window.id, try? await previews.image(for: window, maxPixels: capture)) }
                        }
                    }
                }
                guard !Task.isCancelled, generation == session else { return }
                if !settings.live, windows.allSatisfy({ !visibleIDs.contains($0.id) || $0.minimized || $0.windowID == nil || attemptedIDs.contains($0.id) }) { break }
                do { try await Task.sleep(for: .milliseconds(settings.live ? 1300 : 80)) } catch { return }
            } while generation == session
            if generation == session { thumbnailTask = nil }
        }
    }

    private func restartThumbnails() {
        thumbnailTask?.cancel()
        thumbnailTask = nil
        attemptedIDs = []
        if !settings.thumbnails || !captureAllowed {
            if !thumbnails.isEmpty { thumbnails = [:] }
            if !unavailableImages.isEmpty { unavailableImages = [] }
        }
        scheduleThumbnails()
    }

    /// A dismissal the person chose (a click outside, Escape, the close button, a chosen window): the icon under
    /// the pointer does not reopen until the pointer leaves it.
    func dismiss() {
        hoverPolicy.dismissed(target?.applicationURL ?? candidate?.applicationURL)
        close()
    }

    func close() {
        #if DEBUG
        diagnosticMode = false
        #endif
        monitorSession = UUID()
        pointerTask?.cancel()
        pointerTask = nil
        session = UUID()
        hoverTask?.cancel()
        hoverTask = nil
        hideTask?.cancel()
        hideTask = nil
        catalogTask?.cancel()
        catalogTask = nil
        thumbnailTask?.cancel()
        thumbnailTask = nil
        actionTask?.cancel()
        actionTask = nil
        // Only changed values are assigned: every @Published assignment re-renders observers, and close() runs on
        // every dismissal path, often with nothing open.
        if candidate != nil { candidate = nil }
        if target != nil { target = nil }
        if !windows.isEmpty { windows = [] }
        catalogWindows = []
        if !thumbnails.isEmpty { thumbnails = [:] }
        if selectedID != nil { selectedID = nil }
        visibleIDs = []
        attemptedIDs = []
        if !unavailableImages.isEmpty { unavailableImages = [] }
        keyboardPointer = nil
        if message != nil { message = nil }
        if loading { loading = false }
        if actionBusyID != nil { actionBusyID = nil }
        if hiddenMinimized != 0 { hiddenMinimized = 0 }
        if revealMinimized { revealMinimized = false }
        if panelIsKey { panelIsKey = false }
        menuDepth = 0
        panel.close()
        catalog = WindowCatalog()
        previews = WindowPreviewProvider()
    }

    func moveSelection(_ step: Int) {
        guard !windows.isEmpty else { return }
        keyboardPointer = NSEvent.mouseLocation
        let index = windows.firstIndex { $0.id == selectedID } ?? 0
        selectedID = windows[(index + step % windows.count + windows.count) % windows.count].id
    }

    func selectFromHover(_ id: String) {
        #if DEBUG
        if diagnosticMode { return }
        #endif
        if let point = keyboardPointer, hypot(point.x - NSEvent.mouseLocation.x, point.y - NSEvent.mouseLocation.y) < 3 { return }
        keyboardPointer = nil
        // Hover reports every pointer move; reassigning the same value would re-render the whole panel each time.
        if selectedID != id { selectedID = id }
    }

    enum Action { case focus, window(WindowAction), layout(WindowLayoutAction) }
    func perform(_ action: Action, on window: SwitchableWindow) {
        guard moduleRunning, actionTask == nil, windows.contains(where: { $0.id == window.id }) else { return }
        let generation = session
        let catalog = catalog
        actionBusyID = window.id
        actionTask = Task { [weak self] in
            guard let self else { return }
            do {
                switch action {
                case .focus: try await catalog.focus(window.id)
                case .window(let command): try await catalog.perform(command, on: window.id)
                case .layout(let layout): try await catalog.layout(layout, on: window.id, gap: WindowLayoutSettings.load(from: .standard).gap)
                }
                guard !Task.isCancelled, generation == session else { return }
                if case .focus = action { dismiss(); return }
                try await Task.sleep(for: .milliseconds(180))
                if let target {
                    let report = await catalog.snapshot(processIDs: target.processIDs, includingCurrentApplication: true, matchingApplicationURL: target.applicationURL)
                    guard !Task.isCancelled, generation == session else { return }
                    apply(report)
                }
            } catch {
                if generation == session, !(error is CancellationError) { message = error.localizedDescription }
            }
            if generation == session { actionTask = nil; actionBusyID = nil }
        }
    }

    /// Application actions from the header menu. They need no window, so they also work in the empty state.
    func perform(_ command: DockApplicationCommand) {
        guard moduleRunning, actionTask == nil, let target else { return }
        let generation = session
        let commander = applicationCommander
        actionBusyID = target.applicationURL.path
        actionTask = Task { [weak self] in
            do {
                try await commander.perform(command, application: target.applicationURL, processIDs: target.processIDs)
                guard let self, !Task.isCancelled, generation == session else { return }
                dismiss()
            } catch {
                guard let self, generation == session else { return }
                if !(error is CancellationError) { message = error.localizedDescription }
                actionTask = nil
                actionBusyID = nil
            }
        }
    }

    func middleClicked(_ id: String) {
        guard settings.middleClickCloses, let window = windows.first(where: { $0.id == id }), window.canClose else { return }
        perform(.window(.close), on: window)
    }

    /// Keyboard commands from the panel; it receives keys only while it has key focus.
    func handle(_ command: DockPreviewCommand) {
        switch command {
        case .dismiss: dismiss()
        case .move(let step): moveSelection(step)
        case .activateSelected: if let selected { perform(.focus, on: selected) }
        case .activate(let index): if windows.indices.contains(index) { perform(.focus, on: windows[index]) }
        case .closeSelected: if let selected, selected.canClose { perform(.window(.close), on: selected) }
        case .toggleMinimizeSelected:
            if let selected, selected.canMinimize { perform(.window(selected.minimized ? .restore : .minimize), on: selected) }
        }
    }

    func panelKeyChanged(_ isKey: Bool) {
        if panelIsKey != isKey { panelIsKey = isKey }
    }

    func excludeTarget() {
        guard let url = target?.applicationURL else { return }
        settings = settings.excluding(url)
    }

    #if DEBUG
    func diagnosticShow(_ item: DockHoverItem, windows: [SwitchableWindow], images: [String: NSImage] = [:]) {
        close()
        diagnosticMode = true
        diagnosticIgnoredEvents = []
        target = item
        catalogWindows = windows
        reproject()
        thumbnails = images
        panel.show(focus: true)
    }

    /// Seeds panel state for off-screen rendering without ordering a window onto the screen.
    func diagnosticSeed(_ item: DockHoverItem, windows: [SwitchableWindow], images: [String: NSImage] = [:], visibleFrame: CGRect,
                        isKey: Bool, message: String? = nil, loading: Bool = false) {
        close()
        diagnosticMode = true
        target = item
        catalogWindows = windows
        var options = settings
        if revealMinimized { options.showMinimized = true }
        let projection = DockPreviewProjection(windows, settings: options)
        self.windows = projection.windows
        hiddenMinimized = projection.hiddenMinimized
        thumbnails = images
        selectedID = self.windows.first?.id
        panelIsKey = isKey
        self.message = message
        self.loading = loading
        layout = DockPreviewLayout.compute(count: self.windows.count, icon: item.iconFrame, visibleFrame: visibleFrame, edge: .bottom,
                                           size: settings.previewSize)
    }

    /// Lets the audit record application commands instead of hiding or quitting a real app.
    func diagnosticReplaceCommander(_ commander: any DockApplicationCommanding) { applicationCommander = commander }
    var diagnosticWindow: NSWindow? { panel.window }
    var diagnosticKeyboardState: [String: Bool] { panel.diagnosticKeyboardState }
    var moduleDiagnosticResources: [String: Int] {
        var result = ["globalMonitor": globalMonitor == nil ? 0 : 1, "localMonitor": localMonitor == nil ? 0 : 1,
         "observers": workspaceObservers.count + (appObserver == nil ? 0 : 1) + (defaultsObserver == nil ? 0 : 1),
         "pointer": pointerTask == nil ? 0 : 1, "hover": hoverTask == nil ? 0 : 1, "hide": hideTask == nil ? 0 : 1,
         "catalog": catalogTask == nil ? 0 : 1, "thumbnails": thumbnailTask == nil ? 0 : 1, "action": actionTask == nil ? 0 : 1,
         "images": thumbnails.count, "visiblePanel": panel.isVisible ? 1 : 0, "lifecycleLease": lifecycleLeased ? 1 : 0]
        result.merge(panel.diagnosticResources, uniquingKeysWith: { _, new in new })
        return result
    }
    #endif
}
