import AppKit
import Combine
import MacPocketCore
import MacPocketShared
import MacPocketUI
import UniformTypeIdentifiers
@preconcurrency import ScreenCaptureKit

/// MacPocket's screenshot tool: shortcuts, freezing the screens, capturing an area, window or screen with
/// ScreenCaptureKit, then saving, copying, the preview card and the history.
@MainActor
package final class ScreenshotService: ObservableObject {
    let host: ScreenshotHost
    package private(set) var moduleRunning = false

    @Published package var settings: ScreenshotSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            registerShortcuts()
        }
    }
    @Published package private(set) var history: ScreenshotHistory
    /// Modes whose shortcut macOS refused or that macOS's own screenshot shortcuts also use.
    @Published package private(set) var failedShortcuts: Set<ScreenshotMode> = []
    /// A screenshot app that takes over ⇧⌘3/4/5 while running (e.g. CleanShot X).
    @Published package private(set) var conflictingApp: String?
    /// Who else answers each mode's shortcut, for the warning next to it.
    @Published package private(set) var shortcutHolders: [ScreenshotMode: ScreenshotShortcutHolder] = [:]
    @Published package private(set) var message: String?
    @Published package private(set) var busy = false
    /// The last capture while it exists only in memory (not saved, or its save panel was cancelled).
    @Published package private(set) var latestCapture: ScreenshotCapture?
    /// The last capture once it is saved: kept as its file and read again for "Son Çekimi Sabitle", so a 5K or
    /// scrolling capture is not held in memory after its preview closes.
    @Published package private(set) var latestSaved: ScreenshotHistoryEntry?
    package var recordingShortcut = false { didSet { registerShortcuts() } }
    package private(set) lazy var pins = ScreenshotPins(service: self)
    private lazy var quickAccess = ScreenshotQuickAccess(service: self)
    private let thumbnail = ScreenshotThumbnail()

    private var hotKeys: [ScreenshotMode: any ScreenshotHotKeyRegistering] = [:]
    private var observers: [NSObjectProtocol] = []
    private var overlay: ScreenshotSelectionOverlay?
    private var captureTask: Task<Void, Never>?
    private var captureID: UUID?
    /// Where the focus was when the capture started (or when its delay ran out), for giving it back when the capture
    /// ends: the selection overlay and the save panel bring MacPocket forward.
    private var focusBeforeCapture: ScreenshotFocusReturn?
    private let countdown = ScreenshotCountdownHUD()
    /// Tests replace the countdown and the freezing of the screens to see their order; nil uses the real ones.
    var runCountdown: (@MainActor (Int) async -> Bool)?
    var freeze: () async throws -> [FrozenScreen] = { try await ScreenshotService.freezeScreens() }
    /// Tests answer here instead of the save panel of "Ask each time"; nil opens the panel.
    var chooseSaveLocation: (@MainActor (ScreenshotCapture) async throws -> URL?)?
    private var scrollingSession: ScrollingScreenshotSession?
    private static let previousAreaKey = "MacPocket.screenshot.previousArea"
    /// The folder last chosen in the save panel ("Ask each time"): a path on this Mac, kept out of export and import.
    package static let askFolderKey = "MacPocket.screenshot.askFolder"
    private let defaults: UserDefaults
    private let returnFocus: @MainActor (ScreenshotFocusReturn) -> Void
    private var settingsObserver: AnyCancellable?

    /// The app passes `.app` and the standard preferences; tests pass their own.
    package convenience init(host: ScreenshotHost, defaults: UserDefaults = .standard) {
        self.init(host: host, defaults: defaults, returnFocus: Self.giveFocusBack)
    }

    /// Tests pass their own `returnFocus` to see who gets the focus when a capture ends.
    init(host: ScreenshotHost, defaults: UserDefaults, returnFocus: @escaping @MainActor (ScreenshotFocusReturn) -> Void) {
        self.host = host
        self.returnFocus = returnFocus
        self.defaults = defaults
        settings = ScreenshotSettings.load(from: defaults)
        (history, message) = Self.storedHistory(at: host.historyURL)
        history.prune(now: Date()) { FileManager.default.fileExists(atPath: $0) }
        // Follows Settings › Import and Reset, so the next change does not save the older copy over them.
        settingsObserver = DefaultsKeyObserver.shared.follow([ScreenshotSettings.storageKey], in: defaults, into: self, \.settings,
                                                             load: ScreenshotSettings.load(from:))
    }

    package func stopForModule() {
        moduleRunning = false
        cancelCapture()
        pins.closeAll()
        latestCapture = nil
        latestSaved = nil
        quickAccess.closeAll()
        thumbnail.close()
        ScreenshotEditor.closeAll()
        hotKeys.values.forEach { $0.unregister() }
        hotKeys = [:]
        overlay?.finish(nil)
        overlay = nil
        observers.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        failedShortcuts = []
        failedRegistrations = []
        shortcutHolders = [:]
    }

    package func start() {
        guard !moduleRunning, PocketModule.screenshot.isAvailable() else { return }
        moduleRunning = true
        registerShortcuts()
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkConflicts() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkConflicts() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancelCapture() }
        })
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancelCapture() }
            })
        }
    }

    /// macOS's own screenshot shortcuts and screenshot apps aren't refused by `RegisterEventHotKey`; look
    /// them up.
    func checkConflicts() {
        let system = ScreenshotShortcutConflicts.system(settings.shortcuts, symbolicHotKeys: SystemShortcuts.readStored())
        failedShortcuts = failedRegistrations.union(system)
        conflictingApp = ScreenshotShortcutConflicts.runningApp(bundleIDs: NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        shortcutHolders = ScreenshotShortcutConflicts.holders(settings.shortcuts, system: system, refused: failedRegistrations, runningApp: conflictingApp)
    }

    private var failedRegistrations: Set<ScreenshotMode> = []

    private func registerShortcuts() {
        guard moduleRunning else { return }
        var failed: Set<ScreenshotMode> = []
        for mode in ScreenshotMode.allCases {
            let hotKey = hotKeys[mode] ?? host.makeHotKey(mode) { [weak self] in self?.capture(mode) }
            hotKeys[mode] = hotKey
            if let combo = settings.shortcuts[mode], !recordingShortcut {
                if !hotKey.register(combo) { failed.insert(mode) }
            } else {
                hotKey.unregister()
            }
        }
        failedRegistrations = failed
        checkConflicts()
    }

    /// Seconds to wait before a capture: the delay asked for this once, else the setting; nil starts at once.
    static func effectiveDelay(requested: ScreenshotDelay?, setting: ScreenshotDelay) -> Int? {
        (requested ?? setting).seconds
    }

    package var folder: URL {
        settings.folder.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }

    package func dismissMessage() { message = nil }

    /// Tells why a capture or its saving did not work: on the page, and over the screen, since most captures start
    /// from a shortcut with the page closed.
    private func report(_ text: String) {
        message = text
        host.notify(text, "exclamationmark.triangle")
    }

    // MARK: Capturing

    /// Starts a capture. `delay` is for this capture only (`.off` starts at once); without it the setting decides.
    /// Asked again while a delay counts down, it cancels that capture instead.
    package func capture(_ mode: ScreenshotMode, delay: ScreenshotDelay? = nil) {
        if countdown.isRunning { cancelCapture(); return }
        guard moduleRunning, !busy, overlay == nil, !ScreenshotSelectionOverlay.isOpen else { return }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            report(String(localized: "Ekran görüntüsü almak için MacPocket’e Ekran Kaydı izni ver; sonra tekrar dene."))
            return
        }
        let seconds = Self.effectiveDelay(requested: delay, setting: settings.captureDelay)
        beginCapture { [weak self] in await self?.run(mode, after: seconds) }
    }

    /// Resolves once the running capture, if any, has ended and given the focus back.
    func waitForCaptureToEnd() async { await captureTask?.value }

    @discardableResult func beginCapture(_ operation: @escaping @MainActor () async -> Void) -> Bool {
        guard moduleRunning, !busy, overlay == nil else { return false }
        busy = true
        let id = UUID()
        captureID = id
        noteFocusBeforeCapture()
        captureTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.captureID == id {
                    self.returnFocusAfterCapture()
                    self.busy = false; self.captureTask = nil; self.captureID = nil; self.scrollingSession = nil; self.focusBeforeCapture = nil
                }
            }
            await operation()
        }
        return true
    }

    /// Read before the selection overlay activates MacPocket.
    private func noteFocusBeforeCapture() {
        focusBeforeCapture = ScreenshotFocusReturn(previousApp: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                                   wasHidden: NSApp?.isHidden ?? false, ownApp: getpid())
    }

    /// Every capture ends here, whether it was taken, cancelled or failed.
    private func returnFocusAfterCapture() {
        guard var focus = focusBeforeCapture else { return }
        focus.ownAppIsActive = NSApp?.isActive ?? false
        returnFocus(focus)
    }

    func run(_ mode: ScreenshotMode, after delaySeconds: Int?) async {
        do {
            if let delaySeconds {
                // Before the screens freeze, so a menu opened during the wait is in the frozen picture. The person
                // may have moved to another app meanwhile: the focus goes back to where they are when it ends.
                let completed: Bool
                if let runCountdown { completed = await runCountdown(delaySeconds) } else { completed = await countdown.run(seconds: delaySeconds) }
                guard completed else { return }
                try Task.checkCancellation()
                noteFocusBeforeCapture()
            }
            switch mode {
            case .fullscreen:
                guard let display = Self.displayUnderPointer() else { return }
                let image = try await Self.captureDisplay(display)
                try await finish(image, mode: .fullscreen, scale: Self.scale(for: display, image: image))
            case .previousArea:
                try await capturePreviousArea()
            case .area, .window, .allInOne, .scrolling:
                let screens = try await freeze()
                let selection = try await select(on: screens, mode: mode)
                try await handle(selection, screens: screens, mode: mode)
            }
        } catch is CancellationError {
        } catch {
            guard moduleRunning, !Task.isCancelled else { return }
            report(String(localized: "Ekran görüntüsü alınamadı: \(error.localizedDescription)"))
        }
    }

    package func cancelCapture() {
        captureTask?.cancel()
        overlay?.finish(nil)
        scrollingSession?.cancel()
    }

    package var canSuspendModule: Bool { !busy && !ScreenshotEditor.hasUnsavedChanges && !pins.items.contains { $0.working } }

    private func handle(_ selection: ScreenshotSelection?, screens: [FrozenScreen], mode: ScreenshotMode) async throws {
        switch selection {
        case nil:
            return
        case let .area(display, rect):
            guard let screen = screens.first(where: { $0.display == display }),
                  let pixels = ScreenshotGeometry.pixelRect(rect, scale: screen.scale, imageSize: CGSize(width: screen.image.width, height: screen.image.height)),
                  let crop = screen.image.cropping(to: pixels) else { return }
            savePreviousArea(display: display, rect: rect)
            try await finish(crop, mode: .area, scale: screen.scale)
        case let .fullscreen(display):
            if let screen = screens.first(where: { $0.display == display }) { try await finish(screen.image, mode: .fullscreen, scale: screen.scale) }
        case let .window(id):
            let result = try await Self.captureWindow(id)
            try await finish(result.image, mode: .window, scale: result.scale)
        case let .scrolling(display, rect):
            try Task.checkCancellation()
            guard let screen = screens.first(where: { $0.display == display }) else { throw CaptureError.noDisplay }
            let rect = rect.intersection(CGRect(origin: .zero, size: screen.frame.size))
            guard rect.width * screen.scale >= 32, rect.height * screen.scale >= 64 else { throw ScrollScreenshotStitcher.Failure.invalidFrame }
            savePreviousArea(display: display, rect: rect)
            let area = ScreenshotGeometry.globalRect(rect, onScreenFrame: screen.frame)
            let session = ScrollingScreenshotSession()
            scrollingSession = session
            defer { session.cancel() }
            session.prepare(near: area)
            let source = try await ScrollingScreenshotSession.source(displayID: display, rect: rect, scale: screen.scale)
            try await performScrolling(session, frame: area, source: source, scale: screen.scale)
        case .previousArea:
            try await capturePreviousArea(frozen: screens)
        }
    }

    private func performScrolling(_ session: ScrollingScreenshotSession, frame: CGRect, source: @escaping ScrollingScreenshotSession.FrameSource, scale: CGFloat) async throws {
        guard let result = try await session.run(frame: frame, source: source) else { return }
        let shortened: String? = if result.partial { String(localized: "Son hareket eşleşmedi; yalnız doğrulanmış bölümler kaydedildi.") }
            else if result.limited { String(localized: "Yakalama sınırına ulaşıldı; şimdiye kadarki bölümler kaydedildi.") }
            else { nil }
        try await finish(result.image, mode: .scrolling, scale: scale, notice: shortened)
    }

    private func select(on screens: [FrozenScreen], mode: ScreenshotMode) async throws -> ScreenshotSelection? {
        try Task.checkCancellation()
        // Screen Recording may have opened its picker while the screens froze.
        guard !ScreenshotSelectionOverlay.isOpen else { return nil }
        let overlay = ScreenshotSelectionOverlay(screens: screens, windows: Self.windowsOnScreen(), startInWindowMode: mode == .window,
                                                 showsModeBar: mode == .allInOne, hasPreviousArea: loadPreviousArea() != nil)
        if mode == .scrolling { overlay.setScrollingMode(true) }
        self.overlay = overlay
        defer { self.overlay = nil }
        return await withCheckedContinuation { continuation in
            overlay.begin { continuation.resume(returning: $0) }
        }
    }

    private func capturePreviousArea(frozen: [FrozenScreen]? = nil) async throws {
        guard let previous = loadPreviousArea() else {
            report(String(localized: "Henüz önceki bir alan yok; önce bir alan seç."))
            return
        }
        let image: CGImage
        if let screen = frozen?.first(where: { $0.display == previous.display }) {
            image = screen.image
        } else {
            image = try await Self.captureDisplay(previous.display)
        }
        let scale = frozen?.first { $0.display == previous.display }?.scale ?? Self.scale(for: previous.display, image: image)
        guard let pixels = ScreenshotGeometry.pixelRect(previous.rect, scale: scale, imageSize: CGSize(width: image.width, height: image.height)),
              let crop = image.cropping(to: pixels) else { return }
        try await finish(crop, mode: .previousArea, scale: scale)
    }

    // MARK: After capture

    /// `notice` tells what the picture lacks. A failed save is told instead of it, so one capture shows one notice.
    func finish(_ image: CGImage, mode: ScreenshotMode, scale: CGFloat, notice: String? = nil) async throws {
        try Task.checkCancellation()
        guard moduleRunning else { return }
        let settings = settings
        let plan = ScreenshotAfterCapture(settings)
        var capture = ScreenshotCapture(image: image, scale: scale, fileURL: nil, date: Date(), mode: mode)
        let png = plan.copiesToClipboard ? try await ScreenshotAsyncOutput.encode(image, format: .png, quality: 1, scale: Double(scale)) : nil
        try Task.checkCancellation()
        guard moduleRunning else { return }
        // Copied before the save step, so the clipboard has the capture while a save panel waits and after it
        // is cancelled.
        if let png { NSPasteboard.general.clearContents(); NSPasteboard.general.setData(png, forType: .png) }
        if settings.playSound { NSSound(contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif", byReference: true)?.play() }
        if plan.preview == .thumbnail { thumbnail.show(capture) }
        // The picture is taken: a display change or sleep that interrupts saving leaves it unsaved, as cancelling the
        // panel does. Only stopping the tool discards it.
        var problem = notice
        do {
            capture.fileURL = try await save(capture, to: plan.destination, settings: settings, encodedPNG: png)
        } catch is CancellationError {
        } catch {
            problem = String(localized: "Ekran görüntüsü kaydedilemedi: \(error.localizedDescription)")
        }
        guard moduleRunning else { return }
        let outcome = plan.outcome(savedFile: capture.fileURL)
        if let url = outcome.savedFile {
            latestCapture = nil
            latestSaved = history.entries.first { $0.path == url.path }
        } else {
            latestCapture = capture
            latestSaved = nil
        }
        if plan.preview == .card { quickAccess.show(capture) }
        if let problem { report(problem) }
    }

    /// The saved file, or nil when the destination saves nothing or the save panel was cancelled.
    private func save(_ capture: ScreenshotCapture, to destination: ScreenshotSaveDestination, settings: ScreenshotSettings,
                      encodedPNG: Data?) async throws -> URL? {
        switch destination {
        case .none:
            return nil
        case .folder:
            return try await saveAsync(capture, encodedData: settings.format == .png ? encodedPNG : nil)
        case .ask:
            let chosen = if let chooseSaveLocation { try await chooseSaveLocation(capture) } else { try await askSaveLocation(for: capture, format: settings.format) }
            guard let url = chosen else { return nil }
            try await ScreenshotAsyncOutput.write(capture.image, to: url, format: settings.format, quality: settings.quality, scale: Double(capture.scale))
            if moduleRunning { noteSaved(url, image: capture.image, mode: capture.mode) }
            return url
        }
    }

    /// A save panel opened at the folder last chosen in it, with the usual name filled in. Nil when cancelled.
    /// Cancelling the capture (sleep, a display change, stopping the module) closes the panel.
    private func askSaveLocation(for capture: ScreenshotCapture, format: ScreenshotFormat) async throws -> URL? {
        try Task.checkCancellation()
        let directory = defaults.string(forKey: Self.askFolderKey).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? folder
        let name = ScreenshotFiles.url(in: directory, at: capture.date, prefix: String(localized: "Ekran Resmi"), format: format) {
            FileManager.default.fileExists(atPath: $0.path)
        }.lastPathComponent
        let panel = Self.makeSavePanel(directory: directory, name: name, format: format)
        // A menu bar app is not active after a shortcut: bring it forward so the panel shows and takes the
        // keyboard. The focus goes back when the capture ends.
        NSApp.activate(ignoringOtherApps: true)
        let response = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                panel.begin { continuation.resume(returning: $0) }
                panel.makeKeyAndOrderFront(nil)
            }
        } onCancel: {
            Task { @MainActor in panel.cancel(nil) }
        }
        try Task.checkCancellation()
        guard response == .OK, let url = panel.url else { return nil }
        defaults.set(url.deletingLastPathComponent().path, forKey: Self.askFolderKey)
        return url
    }

    static func giveFocusBack(_ focus: ScreenshotFocusReturn) {
        if let app = focus.appToActivate { NSRunningApplication(processIdentifier: app)?.activate() }
        if focus.hidesAgain { NSApp.hide(nil) }
    }

    static func makeSavePanel(directory: URL, name: String, format: ScreenshotFormat) -> NSSavePanel {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .png]
        panel.canCreateDirectories = true
        panel.directoryURL = directory
        panel.nameFieldStringValue = name
        // Opens on the Space the person is on, full-screen ones included, instead of switching to the Space of
        // MacPocket's last window: the capture was taken there.
        panel.collectionBehavior.formUnion([.moveToActiveSpace, .fullScreenAuxiliary])
        return panel
    }

    func saveAsync(_ capture: ScreenshotCapture, encodedData: Data? = nil) async throws -> URL {
        if let url = capture.fileURL, FileManager.default.fileExists(atPath: url.path) { return url }
        let settings = settings, folder = folder, prefix = String(localized: "Ekran Resmi")
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let data = try encodedData ?? ScreenshotEncoder.encode(capture.image, as: settings.format, quality: settings.quality, scale: Double(capture.scale))
            return try ScreenshotFileWriter.write(data, folder: folder, date: capture.date, prefix: prefix, format: settings.format)
        }
        let url = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        // A save interrupted after its file was written still belongs in the history while the tool runs.
        if !Task.isCancelled || moduleRunning { noteSaved(url, image: capture.image, mode: capture.mode) }
        return url
    }

    /// Pins the last capture, reading it from its file when it was saved.
    package func pinLatest() async {
        if let latestCapture {
            pin(latestCapture)
            return
        }
        guard let entry = latestSaved, moduleRunning, !busy else { return }
        do {
            let capture = try await ScreenshotAsyncOutput.load(entry)
            guard moduleRunning else { return }
            pin(capture)
        } catch is CancellationError {
        } catch {
            report(String(localized: "Son çekim sabitlenemedi: \(error.localizedDescription)"))
        }
    }

    @discardableResult package func pin(_ capture: ScreenshotCapture) -> Bool {
        guard moduleRunning, !busy else { return false }
        return pins.pin(capture)
    }

    package func removeFromHistory(_ id: UUID) {
        history.remove(id)
        saveHistory()
    }

    /// Re-saves the history after an edit added or updated a file.
    func noteSaved(_ url: URL, image: CGImage, mode: ScreenshotMode) {
        history.add(ScreenshotHistoryEntry(path: url.path, date: Date(), mode: mode, pixelWidth: image.width, pixelHeight: image.height))
        saveHistory()
    }

    private func saveHistory() {
        do { try JSONEncoder().encode(history).write(to: host.historyURL, options: .atomic) } catch {
            report(String(localized: "Çekim geçmişi kaydedilemedi: \(error.localizedDescription)"))
        }
    }

    /// The saved history. A file that can't be read (damaged, or from a newer version) is moved aside, since the next
    /// capture saves a new one in its place, and the page says so.
    private static func storedHistory(at url: URL) -> (ScreenshotHistory, message: String?) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (ScreenshotHistory(), nil) }
        do {
            return (try JSONDecoder().decode(ScreenshotHistory.self, from: Data(contentsOf: url)), nil)
        } catch {
            let base = url.deletingPathExtension()
            var kept = base.appendingPathExtension("unreadable.json"), number = 2
            while FileManager.default.fileExists(atPath: kept.path) {
                kept = base.appendingPathExtension("unreadable-\(number).json")
                number += 1
            }
            do {
                try FileManager.default.moveItem(at: url, to: kept)
                return (ScreenshotHistory(), String(localized: "Çekim geçmişi okunamadı; eski dosya “\(kept.lastPathComponent)” adıyla saklandı."))
            } catch {
                return (ScreenshotHistory(), String(localized: "Çekim geçmişi okunamadı: \(error.localizedDescription)"))
            }
        }
    }

    // MARK: Previous area

    private struct PreviousArea: Codable { var display: CGDirectDisplayID; var rect: CGRect }

    private func savePreviousArea(display: CGDirectDisplayID, rect: CGRect) {
        if let data = try? JSONEncoder().encode(PreviousArea(display: display, rect: rect)) { defaults.set(data, forKey: Self.previousAreaKey) }
    }

    private func loadPreviousArea() -> PreviousArea? {
        guard let area = defaults.data(forKey: Self.previousAreaKey).flatMap({ try? JSONDecoder().decode(PreviousArea.self, from: $0) }),
              NSScreen.screens.contains(where: { $0.displayID == area.display }) else { return nil }
        return area
    }

    // MARK: ScreenCaptureKit

    /// Every display at the same moment: one content query, then all displays captured side by side.
    /// Also used by the screen ruler (Grab from Screen), which measures on the same frozen pictures.
    package static func freezeScreens() async throws -> [FrozenScreen] {
        let screens = NSScreen.screens.compactMap { screen in screen.displayID.map { (display: $0, frame: screen.frame) } }
        try Task.checkCancellation()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let excluded = Self.chromeWindows(in: content)
        var filters: [CGDirectDisplayID: SCContentFilter] = [:]
        for screen in screens {
            guard let display = content.displays.first(where: { $0.displayID == screen.display }) else { throw CaptureError.noDisplay }
            filters[screen.display] = SCContentFilter(display: display, excludingWindows: excluded)
        }
        let images = try await withThrowingTaskGroup(of: (CGDirectDisplayID, CGImage).self) { group in
            for (display, filter) in filters {
                group.addTask { (display, try await Self.capture(filter)) }
            }
            var images: [CGDirectDisplayID: CGImage] = [:]
            for try await (display, image) in group { images[display] = image }
            return images
        }
        try Task.checkCancellation()
        // Keep NSScreen's order: the overlay and the selection look screens up in it.
        return screens.compactMap { screen in
            images[screen.display].map { FrozenScreen(display: screen.display, frame: screen.frame, scale: Self.scale(for: screen.display, image: $0), image: $0) }
        }
    }

    /// The display at native resolution, without the pointer and without MacPocket's screenshot chrome.
    static func captureDisplay(_ id: CGDirectDisplayID) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw CaptureError.noDisplay }
        return try await capture(SCContentFilter(display: display, excludingWindows: chromeWindows(in: content)))
    }

    private static func chromeWindows(in content: SCShareableContent) -> [SCWindow] {
        let chrome = Set(NSApp.windows.filter { $0 is ScreenshotChrome && $0.isVisible }.map { CGWindowID($0.windowNumber) })
        return content.windows.filter { chrome.contains($0.windowID) }
    }

    private static func capture(_ filter: SCContentFilter) async throws -> CGImage {
        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = Int(filter.contentRect.width * scale)
        configuration.height = Int(filter.contentRect.height * scale)
        configuration.showsCursor = false
        configuration.captureResolution = .best
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    /// One window on its own, with its shadow and a transparent background.
    static func captureWindow(_ id: CGWindowID) async throws -> (image: CGImage, scale: CGFloat) {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.noWindow }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = Int(filter.contentRect.width * scale)
        configuration.height = Int(filter.contentRect.height * scale)
        configuration.showsCursor = false
        configuration.captureResolution = .best
        configuration.ignoreShadowsSingleWindow = false
        configuration.shouldBeOpaque = false
        return (try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration), scale)
    }

    private static func scale(for display: CGDirectDisplayID, image: CGImage) -> CGFloat {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == display }), screen.frame.width > 0 else { return 1 }
        return CGFloat(image.width) / screen.frame.width
    }

    enum CaptureError: LocalizedError {
        case noDisplay, noWindow
        var errorDescription: String? {
            switch self {
            case .noDisplay: String(localized: "Ekran bulunamadı.")
            case .noWindow: String(localized: "Pencere artık açık değil.")
            }
        }
    }

    /// Normal windows on screen, front to back, in AppKit global coordinates; MacPocket's chrome is left out.
    static func windowsOnScreen() -> [FrozenWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let chrome = Set(NSApp.windows.filter { $0 is ScreenshotChrome }.map { CGWindowID($0.windowNumber) })
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let number = info[kCGWindowNumber as String] as? CGWindowID, !chrome.contains(number),
                  let boundsInfo = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo as CFDictionary),
                  bounds.width > 40, bounds.height > 40,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            return FrozenWindow(id: number, frame: NSRect(x: bounds.minX, y: primaryHeight - bounds.maxY, width: bounds.width, height: bounds.height))
        }
    }

    private static func displayUnderPointer() -> CGDirectDisplayID? {
        (NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main)?.displayID
    }
}

/// One capture handed to the preview card and the editor.
package struct ScreenshotCapture: Identifiable, Sendable {
    package let id = UUID()
    package var image: CGImage
    package var scale: CGFloat
    package var fileURL: URL?
    package let date: Date
    package let mode: ScreenshotMode

    package init(image: CGImage, scale: CGFloat, fileURL: URL?, date: Date, mode: ScreenshotMode) {
        self.image = image
        self.scale = scale
        self.fileURL = fileURL
        self.date = date
        self.mode = mode
    }
}

#if DEBUG
extension ScreenshotService {
    /// Runs a scrolling capture from synthetic frames. Only the app's module checks call it; they run only when
    /// asked for on the command line.
    @discardableResult package func diagnosticCapture(_ session: ScrollingScreenshotSession, source: @escaping ScrollingScreenshotSession.FrameSource) -> Bool {
        beginCapture { [weak self] in
            guard let self else { return }
            self.scrollingSession = session
            defer { session.cancel() }
            do {
                try await self.performScrolling(session, frame: CGRect(x: 120, y: 160, width: 400, height: 300), source: source, scale: 2)
            } catch is CancellationError {} catch { self.message = error.localizedDescription }
        }
    }
    package var moduleDiagnosticResources: [String: Int] {
        var resources = pins.diagnosticResources
        resources.merge(["observers": observers.count, "hotKeys": hotKeys.count, "overlay": overlay == nil ? 0 : 1,
                         "captureTask": captureTask == nil ? 0 : 1, "scrollHUD": scrollingSession?.diagnosticResources ?? 0,
                         "editors": ScreenshotEditor.diagnosticWindows], uniquingKeysWith: { _, new in new })
        return resources
    }
}
#endif
