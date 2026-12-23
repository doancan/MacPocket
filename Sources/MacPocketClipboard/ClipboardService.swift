import AppKit
import ApplicationServices
import Combine
import ImageIO
import MacPocketCore

/// Watches the general pasteboard and keeps the clipboard history.
///
/// macOS has no pasteboard change notification, so `changeCount` is polled (only while the feature is on).
/// Writes MacPocket makes itself are remembered by change count and never re-recorded. Images are stored
/// as PNG named by content hash; with "save to disk" off they live only in memory.
@MainActor
package final class ClipboardService: ObservableObject {
    package private(set) var moduleRunning = false

    @Published package var settings: ClipboardSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            apply(old: oldValue)
        }
    }
    /// A saved history file is still on disk while "save to disk" is off: an import or reset switched it off, or the
    /// file is left from an earlier run. Nothing writes to it then, and switching storage on reads it instead of
    /// replacing it with the history in memory. Only the person turning the setting off, or clearing the history,
    /// deletes it.
    @Published package private(set) var savedHistoryKept = false
    private var eraseSavedHistoryOnSwitchOff = false
    /// How `history` relates to the history saved on disk. Disk storage may only be erased, and written, once the
    /// saved history is in memory.
    private var storedHistory = StoredHistory.notRead
    /// Identifies the latest read of the saved history; a background read that finishes after a newer one, or after
    /// it was called off, is dropped.
    private var storedHistoryRead: UInt64 = 0
    /// "Clear" was chosen while the saved history was being read; it applies once the history is in. True when pinned
    /// items go too.
    private var clearAfterStoredHistoryRead: Bool?
    @Published package private(set) var history = ClipboardHistory() {
        didSet {
            if history != oldValue {
                historyNeedsSave = true
                storageRevision &+= 1
                searchRevision &+= 1
                let snapshot = history, revision = searchRevision, index = searchIndex
                searchPreparation?.cancel()
                searchPreparation = Task { try? await index.prepare(snapshot, revision: revision) }
            }
        }
    }
    @Published package private(set) var lastError: String?
    /// Whether macOS lets the history read what other apps copy; anything but `.allowed` pauses recording.
    @Published package private(set) var pasteAccess = ClipboardPasteAccess.allowed
    /// Copies made while set are left out of the history. Never saved: quitting, turning history off or stopping the
    /// module ends it.
    @Published package private(set) var pause: ClipboardPause?
    /// Copies collected since the paste stack started; nil when none is running. Never saved.
    @Published package var pasteStack: ClipboardPasteStack? { didSet { pasteStackPanel?.update(pasteStack) } }
    /// A stack item is on its way into the app; the shortcut waits for it, so a quick second press can't replace the
    /// clipboard before the first ⌘V lands.
    var stackPasteInFlight = false
    /// The floating counter; nil in tests, which drive the stack without showing a panel.
    var pasteStackPanel: ClipboardPasteStackPanel?
    /// Set while a settings view records a new shortcut, so pressing it doesn't open the panel.
    package var recordingShortcut = false { didSet { registerShortcut() } }
    @Published package private(set) var shortcutRegistered = false
    /// The text of an image is being read; one is read at a time.
    @Published private(set) var isReadingText = false

    private let host: ClipboardHost
    private let defaults: UserDefaults
    private var settingsObserver: AnyCancellable?
    private let archive: ClipboardArchive
    private let pasteboard: NSPasteboard
    private let archiveWriter: ClipboardArchiveWriter
    private let readPasteAccess: @MainActor () -> ClipboardPasteAccess
    private let readText: @Sendable (CGImage) throws -> String
    private let openURL: @MainActor (URL) -> Bool
    private var historyNeedsSave = false
    private var storageRevision: UInt64 = 0
    private var saveRequest: UInt64 = 0
    private var backgroundSaveInFlight = false
    private var saveAgainWhenReady = false
    private let searchIndex = ClipboardSearchIndex()
    private var searchRevision: UInt64 = 0
    private var searchPreparation: Task<Void, Never>?
    private var pollTimer: Timer?
    private var pauseEnd: Task<Void, Never>?
    private var clearTimer: Timer?
    /// Fires when the next copied credential is due to leave the history.
    private var secretTimer: Timer?
    /// The pasteboard change the clear timer may empty: the last copy the history kept or MacPocket wrote back.
    /// A later copy the history ignored (too large, images off, an excluded app) is in no history and stays.
    private var clearableChangeCount: Int?
    private var saveTask: Task<Void, Never>?
    private var lastChangeCount: Int
    private var ownChangeCount: Int?
    private var memoryImages: [String: Data] = [:]
    /// Copies read from the pasteboard but not yet in the history (an image is decoded off the main thread).
    /// They run one after another, so the history keeps the order the copies were made in.
    private var captureChain: Task<Void, Never>?
    private var pendingCaptures = 0
    /// Bumped when the history is erased, cleared, switched between disk and memory or turned off: a capture
    /// still being prepared then is dropped instead of reappearing.
    private var captureGeneration: UInt64 = 0
    /// Bounded by decoded pixel bytes so a few 4K/5K pastes cannot pin hundreds of MiB; evicted
    /// images are re-read from the archive on demand.
    private let imageCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        cache.countLimit = 48
        return cache
    }()
    /// Row thumbnails, decoded off the main thread at `thumbnailPixelSize`; a few KiB each, so a count limit is enough.
    private let thumbnailCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 200
        return cache
    }()
    private var observers: [NSObjectProtocol] = []
    private lazy var hotKey = host.makePanelHotKey { [weak self] in self?.togglePanel() }
    private lazy var panel = host.makePanel(self)
    private lazy var pasteStackHotKey = host.makePasteStackHotKey { [weak self] in self?.pasteStackShortcutPressed() }

    private static let pollInterval: TimeInterval = 0.4
    /// nspasteboard.org markers, plus the older transient markers of text expanders that put text on the
    /// pasteboard only for a moment.
    private static let concealedTypes: Set<String> = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                                                      "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword",
                                                      "de.petermaurer.TransientPasteboardType", "com.typeit4me.clipping",
                                                      "Pasteboard generator type"]
    private static let sourceType = NSPasteboard.PasteboardType("org.nspasteboard.source")

    package init(host: ClipboardHost, defaults: UserDefaults = .standard, archive: ClipboardArchive? = nil,
                 pasteboard: NSPasteboard = .general, archiveWriter: ClipboardArchiveWriter? = nil,
                 pasteAccess: (@MainActor () -> ClipboardPasteAccess)? = nil,
                 readText: @escaping @Sendable (CGImage) throws -> String = ScreenTextReader.text(in:),
                 openURL: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.host = host
        self.defaults = defaults
        self.archive = archive ?? .standard
        self.archiveWriter = archiveWriter ?? ClipboardArchiveWriter(archive: self.archive)
        self.pasteboard = pasteboard
        self.readText = readText
        self.openURL = openURL
        readPasteAccess = pasteAccess ?? { ClipboardPasteAccess(systemBehavior: pasteboard.accessBehavior) }
        let stored = ClipboardSettings.load(from: defaults)
        settings = stored
        savedHistoryKept = !stored.saveToDisk && FileManager.default.fileExists(atPath: self.archive.historyFile.path)
        lastChangeCount = pasteboard.changeCount
        pasteStackPanel = ClipboardPasteStackPanel(service: self)
        // Follows Settings › Import and Reset, so the next change does not save the older copy over them.
        settingsObserver = DefaultsKeyObserver.shared.follow([ClipboardSettings.storageKey], in: defaults, into: self, \.settings,
                                                             load: ClipboardSettings.load(from:))
    }

    /// With the module: stops watching the pasteboard and lets go of the decoded images. A history saved to disk is
    /// let go too (it is read again when the module starts); a history kept only in memory stays, or it would be lost.
    package func stopForModule() {
        moduleRunning = false
        deactivate()
        imageCache.removeAllObjects()
        thumbnailCache.removeAllObjects()
        // `activate` reads a saved history back only while clipboard history is on.
        guard settings.enabled, settings.saveToDisk, !historyNeedsSave else { return }
        invalidatePendingSave()
        history = ClipboardHistory()
        storedHistory = .notRead
        // The emptied history only stands in for the saved one; it must never be written over it.
        historyNeedsSave = false
        memoryImages = [:]
    }

    package func start() {
        guard !moduleRunning, PocketModule.clipboard.isAvailable() else { return }
        moduleRunning = true
        if settings.enabled { activate() }
    }

    // MARK: Lifecycle

    /// The "save to disk" toggle. Switching it off here is the person's request to remove the saved history; the same
    /// change arriving from Settings › Import or Reset (through `settings`) keeps the file.
    package func setSaveToDisk(_ on: Bool) {
        eraseSavedHistoryOnSwitchOff = !on
        defer { eraseSavedHistoryOnSwitchOff = false }
        settings.saveToDisk = on
    }

    private func apply(old: ClipboardSettings) {
        if settings.saveToDisk != old.saveToDisk { switchStorage() }
        if settings.enabled != old.enabled {
            settings.enabled ? activate() : deactivate()
            return
        }
        guard settings.enabled else { return }
        if settings.capacity < old.capacity || settings.retentionDays != old.retentionDays || settings.saveToDisk != old.saveToDisk {
            enforceLimits()
        }
        if settings.shortcut != old.shortcut || settings.pasteStackShortcut != old.pasteStackShortcut { registerShortcut() }
        if settings.clearClipboardAfterMinutes != old.clearClipboardAfterMinutes { scheduleClear() }
    }

    private func activate() {
        guard moduleRunning else { return }
        if settings.saveToDisk, storedHistory != .read {
            loadStoredHistoryInBackground()
        } else {
            enforceLimits()
        }
        refreshPasteAccess()
        lastChangeCount = pasteboard.changeCount
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
        observeSleepAndLock()
        registerShortcut()
    }

    private func deactivate() {
        cancelStoredHistoryRead()
        resumeHistory()
        endPasteStack()
        captureGeneration &+= 1
        pollTimer?.invalidate()
        pollTimer = nil
        clearTimer?.invalidate()
        clearTimer = nil
        // Nothing would remove credentials on time while the history is off, so they go now.
        _ = history.removeExpiredSecrets(now: .distantFuture)
        secretTimer?.invalidate()
        secretTimer = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0); DistributedNotificationCenter.default().removeObserver($0) }
        observers = []
        hotKey.unregister()
        pasteStackHotKey.unregister()
        shortcutRegistered = false
        panel.close()
        flushSave()
    }

    private func registerShortcut() {
        guard moduleRunning, settings.enabled, !recordingShortcut else {
            hotKey.unregister()
            pasteStackHotKey.unregister()
            shortcutRegistered = false
            return
        }
        shortcutRegistered = hotKey.register(settings.shortcut)
        if let stackShortcut = settings.pasteStackShortcut { _ = pasteStackHotKey.register(stackShortcut) } else { pasteStackHotKey.unregister() }
    }

    private func observeSleepAndLock() {
        guard observers.isEmpty else { return }
        let clear: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.settings.clearClipboardOnSleepOrLock else { return }
                self.clearSystemClipboard()
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: clear))
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: clear))
        observers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"),
                                                                             object: nil, queue: .main, using: clear))
    }

    // MARK: Pause

    /// Leaves copies out of the history until the pause ends; only while history is recording.
    package func pauseHistory(_ pause: ClipboardPause) {
        guard moduleRunning, settings.enabled else { return }
        self.pause = pause
        pauseEnd?.cancel()
        guard case .until(let end) = pause else { return }
        pauseEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self, self.pause == pause else { return }
            self.resumeHistory()
        }
    }

    package func resumeHistory() {
        pauseEnd?.cancel()
        pauseEnd = nil
        pause = nil
    }

    // MARK: Capture

    func poll() {
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        if count == ownChangeCount { return }
        if let pause {
            let (skip, remaining) = pause.handleCopy(at: Date())
            if remaining == nil { resumeHistory() }
            if skip { return }
        }
        // Reading the setting raises no alert. With "ask" every read would show one, so the copy is skipped instead.
        refreshPasteAccess()
        guard pasteAccess.canReadInBackground else { return }
        guard let read = readPasteboard() else { return }
        // The clipboard state this copy is: the clear timer it starts may empty only that state, even when the
        // copy is recorded later, after an image was prepared.
        let copy = CopyMoment(at: Date(), changeCount: count)
        switch read {
        case var .ready(capture):
            var moment = copy
            // An excluded app's copy is never touched, so the pasteboard is left as that app wrote it.
            if settings.cleanCopiedLinks, !settings.excludes(sourceBundleID: capture.sourceBundleID),
               case let .link(url) = capture.content,
               let cleaned = LinkCleaner(extraParameters: settings.extraTrackingParameters).clean(url) {
                capture.content = .link(cleaned)
                writeToPasteboard(.link(cleaned), plain: true)
                moment.changeCount = pasteboard.changeCount
            }
            let ready = capture, readyMoment = moment
            if pendingCaptures == 0 {
                record(ready, at: readyMoment)
            } else {
                enqueueCapture(at: readyMoment) { .ready(ready) }
            }
        case let .image(data, sourceBundleID, sourceName):
            let maximumBytes = settings.maximumImageBytes
            let disk = settings.saveToDisk ? archive : nil
            enqueueCapture(at: copy) {
                await Task.detached(priority: .utility) {
                    Self.prepareImage(data, maximumBytes: maximumBytes, storingIn: disk, sourceBundleID: sourceBundleID, sourceName: sourceName)
                }.value
            }
        }
    }

    /// When a copy was made and the pasteboard change count it left.
    private struct CopyMoment {
        let at: Date
        var changeCount: Int
    }

    /// What one pasteboard change holds: a capture that is ready, or image bytes still to be decoded.
    private enum PasteboardRead {
        case ready(ClipboardCapture)
        case image(Data, sourceBundleID: String?, sourceName: String?)
    }

    private enum PreparedCapture: Sendable {
        case ready(ClipboardCapture)
        /// `storedOnDisk`: the PNG was already written to the archive.
        case image(ClipboardCapture, png: Data, storedOnDisk: Bool)
        case failed(String)
        case skipped
    }

    private func readPasteboard() -> PasteboardRead? {
        let types = Set((pasteboard.types ?? []).map(\.rawValue))
        // Passwords and one-time codes are marked concealed or transient by their writers: never read them.
        guard types.isDisjoint(with: Self.concealedTypes) else { return nil }
        let source = copySource(markedTypes: types)
        if let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            return .ready(ClipboardCapture(content: .files(files), sourceBundleID: source?.bundleID, sourceName: source?.name))
        }
        if let text = pasteboard.string(forType: .string) {
            return .ready(ClipboardCapture.text(text, sourceBundleID: source?.bundleID, sourceName: source?.name))
        }
        guard settings.keepImages, !settings.excludes(sourceBundleID: source?.bundleID) else { return nil }
        // Only the raw bytes are read here; decoding, encoding and hashing run off the main thread, whose run loop
        // also serves MacPocket's event taps.
        guard let data = imageData(), data.count <= settings.maximumImageBytes * 4 else { return nil }
        return .image(data, sourceBundleID: source?.bundleID, sourceName: source?.name)
    }

    /// PNG when the writer offers it (stored as is), otherwise the writer's first image type.
    private func imageData() -> Data? {
        let available = pasteboard.types ?? []
        let imageTypes = Set(NSImage.imageTypes)
        let type = available.first { $0 == .png } ?? available.first { imageTypes.contains($0.rawValue) }
        return type.flatMap { pasteboard.data(forType: $0) }
    }

    /// The app that wrote the copy: its own `org.nspasteboard.source` mark when it set one, otherwise the app in front.
    private func copySource(markedTypes types: Set<String>) -> ClipboardSource? {
        let front = NSWorkspace.shared.frontmostApplication
        let frontmost = front.map { ClipboardSource(bundleID: $0.bundleIdentifier, name: $0.localizedName) }
        let marked = types.contains(Self.sourceType.rawValue) ? pasteboard.string(forType: Self.sourceType) : nil
        return ClipboardSource.resolve(marked: marked, frontmost: frontmost) { bundleID in
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { FileManager.default.displayName(atPath: $0.path) }
        }
    }

    nonisolated private static func prepareImage(_ data: Data, maximumBytes: Int, storingIn archive: ClipboardArchive?,
                                                 sourceBundleID: String?, sourceName: String?) -> PreparedCapture {
        // ImageIO reads PNG, TIFF, JPEG, HEIC and the like; AppKit also draws PDF and other vector types.
        guard let encoded = ClipboardImageEncoder.encode(data)
                ?? NSImage(data: data)?.tiffRepresentation.flatMap(ClipboardImageEncoder.encode) else { return .skipped }
        guard encoded.png.count <= maximumBytes else { return .skipped }
        let capture = ClipboardCapture(content: .image(encoded.reference), sourceBundleID: sourceBundleID, sourceName: sourceName)
        guard let archive else { return .image(capture, png: encoded.png, storedOnDisk: false) }
        do { _ = try archive.storeImage(encoded.png, named: encoded.fileName) } catch { return .failed(error.localizedDescription) }
        return .image(capture, png: encoded.png, storedOnDisk: true)
    }

    private func enqueueCapture(at copy: CopyMoment, _ prepare: @escaping @Sendable () async -> PreparedCapture) {
        let previous = captureChain, generation = captureGeneration
        pendingCaptures += 1
        captureChain = Task { [weak self] in
            await previous?.value
            let prepared = await prepare()
            self?.finishCapture(prepared, at: copy, generation: generation)
        }
    }

    private func finishCapture(_ prepared: PreparedCapture, at copy: CopyMoment, generation: UInt64) {
        pendingCaptures -= 1
        let current = generation == captureGeneration
        switch prepared {
        case .skipped: return
        case let .failed(message): if current { report(message) }
        case let .ready(capture): if current { record(capture, at: copy) }
        case let .image(capture, png, storedOnDisk):
            guard case let .image(reference) = capture.content else { return }
            if current, settings.saveToDisk == storedOnDisk {
                if !storedOnDisk { memoryImages[reference.fileName] = png }
                record(capture, at: copy)
            }
            // A capture that was dropped or ignored must not leave its file or bytes behind.
            if !history.references(imageNamed: reference.fileName) { forgetImage(reference.fileName, onDisk: storedOnDisk) }
        }
    }

    private func record(_ capture: ClipboardCapture, at copy: CopyMoment) {
        let outcome = history.record(capture, at: copy.at, settings: settings)
        deleteImages(outcome.orphanedImages)
        switch outcome.result {
        case .ignored: return
        case .added(let id), .refreshed(let id): pasteStack?.add(id)
        }
        scheduleSave()
        scheduleClear(for: copy.changeCount)
        scheduleSecretExpiry()
    }

    private func scheduleSecretExpiry() {
        secretTimer?.invalidate()
        secretTimer = nil
        guard let due = history.nextSecretExpiry else { return }
        let timer = Timer(fire: due, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.removeExpiredSecrets() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        secretTimer = timer
    }

    func removeExpiredSecrets(now: Date = Date()) {
        if history.removeExpiredSecrets(now: now) { scheduleSave() }
        scheduleSecretExpiry()
    }

    /// Returns once every copy read so far is in the history.
    func waitForPendingCaptures() async {
        while pendingCaptures > 0, let chain = captureChain { await chain.value }
    }

    func image(for reference: ClipboardImageReference) -> NSImage? {
        if let cached = imageCache.object(forKey: reference.fileName as NSString) { return cached }
        let data = memoryImages[reference.fileName] ?? (try? Data(contentsOf: archive.imageURL(reference.fileName)))
        guard let data, let image = NSImage(data: data) else { return nil }
        imageCache.setObject(image, forKey: reference.fileName as NSString,
                             cost: max(1, reference.pixelWidth) * max(1, reference.pixelHeight) * 4)
        return image
    }

    /// Longest side of a row thumbnail: the rows show 30–34 pt, so 2x is 68 px.
    nonisolated static let thumbnailPixelSize = ImageThumbnail.maxPixelSize(displayPoints: 34, scale: 2)

    package func cachedThumbnail(for reference: ClipboardImageReference) -> NSImage? {
        thumbnailCache.object(forKey: reference.fileName as NSString)
    }

    /// Longest side of the panel's full preview: the panel is 580 × 460 pt, so 2x of its width is enough.
    nonisolated static let previewPixelSize = ImageThumbnail.maxPixelSize(displayPoints: 580, scale: 2)

    /// The image at the panel's preview size, decoded off the main thread and not cached: stepping through large
    /// screenshots must neither stall the panel nor keep full-size images in memory.
    package func previewImage(for reference: ClipboardImageReference) async -> NSImage? {
        let inMemory = memoryImages[reference.fileName]
        let url = archive.imageURL(reference.fileName)
        let decoded = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let data = inMemory ?? (try? Data(contentsOf: url)) else { return nil }
            return ImageThumbnail.make(from: data, maxPixelSize: Self.previewPixelSize)
        }.value
        guard let decoded, !Task.isCancelled else { return nil }
        return NSImage(cgImage: decoded, size: .zero)
    }

    /// A row-sized thumbnail. The file read and the decode happen off the main thread; nil when the image is gone.
    package func thumbnail(for reference: ClipboardImageReference) async -> NSImage? {
        if let cached = cachedThumbnail(for: reference) { return cached }
        let name = reference.fileName
        let inMemory = memoryImages[name]
        let url = archive.imageURL(name)
        let decoded = await Task.detached(priority: .utility) { () -> CGImage? in
            guard let data = inMemory ?? (try? Data(contentsOf: url)) else { return nil }
            return ImageThumbnail.make(from: data, maxPixelSize: Self.thumbnailPixelSize)
        }.value
        guard let decoded else { return nil }
        // Cached even when the row that asked went away while scrolling, so the next row does not decode it again.
        let image = NSImage(cgImage: decoded, size: .zero)
        thumbnailCache.setObject(image, forKey: name as NSString)
        return Task.isCancelled ? nil : image
    }

    /// Reads macOS's paste setting for MacPocket again, e.g. when the Clipboard page opens after a change in System Settings.
    package func refreshPasteAccess() {
        let current = readPasteAccess()
        if current != pasteAccess { pasteAccess = current }
    }

    // MARK: Using items

    func search(_ query: String, kind: ClipboardContent.Kind?) async throws -> [ClipboardItem] {
        let revision = searchRevision, snapshot = history
        let items = try await searchIndex.search(query, kind: kind, in: snapshot, revision: revision)
        try Task.checkCancellation()
        guard searchRevision == revision else { throw CancellationError() }
        return items
    }

    /// Puts the item back on the pasteboard. `plain` drops formatting (and turns files into their paths).
    @discardableResult
    package func copy(_ item: ClipboardItem, plain: Bool = false) -> Bool {
        guard moduleRunning, writeToPasteboard(item.content, plain: plain) else {
            report(String(localized: "Pano öğesi kopyalanamadı. Kaynak dosya silinmiş veya erişilemez olabilir."))
            return false
        }
        history.markUsed(item.id, at: Date())
        scheduleSave()
        scheduleClear(for: pasteboard.changeCount)
        return true
    }

    /// Opens a copied web link in the default browser.
    func openLink(_ item: ClipboardItem) {
        guard moduleRunning, let url = item.webLink else { return }
        if !openURL(url) { report(String(localized: "\(url.absoluteString) açılamadı.")) }
    }

    /// Reads the text in a copied image on this Mac, away from the main thread, and puts it on the pasteboard, where it
    /// is recorded like any other copy. nil when there is nothing to say: another image is being read, or the result came
    /// too late (the item or the module is gone, or something newer was copied meanwhile and must not be replaced).
    func copyText(of item: ClipboardItem) async -> ClipboardTextCopyOutcome? {
        guard moduleRunning, !isReadingText, item.hasReadableImage, case let .image(reference) = item.content else { return nil }
        isReadingText = true
        defer { isReadingText = false }
        let inMemory = memoryImages[reference.fileName], url = archive.imageURL(reference.fileName)
        let readText = readText, changeCount = pasteboard.changeCount
        let outcome = await Task.detached(priority: .userInitiated) { () -> ClipboardTextCopyOutcome in
            guard let data = inMemory ?? (try? Data(contentsOf: url)), let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return .imageMissing }
            do {
                let text = try readText(image).trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? .noText : .copied(text)
            } catch {
                return .failed(error.localizedDescription)
            }
        }.value
        guard moduleRunning, pasteboard.changeCount == changeCount, history.items.contains(where: { $0.id == item.id }) else { return nil }
        if case let .copied(text) = outcome {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
        return outcome
    }

    /// Copies the item and, when allowed, pastes it into the app in front by sending ⌘V. `target` is the app
    /// to paste into when MacPocket itself became active while choosing (a click in the menu bar popover
    /// activates MacPocket); it is brought back to the front before the keystroke is sent. `onProblem` also hears
    /// why the paste did not happen, for a caller whose window is gone by then (the Command Bar). `finished` hears
    /// once whether the item was pasted (or, with pasting off, copied for ⌘V).
    package func paste(_ item: ClipboardItem, plain: Bool = false, into target: NSRunningApplication? = nil,
                       onProblem: (@MainActor (String) -> Void)? = nil, finished: (@MainActor (Bool) -> Void)? = nil) {
        guard copy(item, plain: plain) else {
            if let lastError { onProblem?(lastError) }
            finished?(false)
            return
        }
        guard settings.pasteOnSelect else {
            finished?(true)
            return
        }
        guard accessibilityTrusted() else {
            let message = String(localized: "Kopyalandı. Doğrudan yapıştırmak için MacPocket’e Erişilebilirlik izni ver; şimdilik ⌘V ile yapıştır.")
            report(message)
            onProblem?(message)
            finished?(false)
            return
        }
        if let target, target.processIdentifier != getpid() {
            pasteAfterActivating(target, onProblem: onProblem, finished: finished)
            return
        }
        // Let the panel give focus back before the keystroke arrives.
        let target = frontmostApplication()
        let pid = target?.processIdentifier
        let launch = target?.launchDate
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.focusReturnDelay)
            guard let self, self.moduleRunning, let pid, pid != getpid() else {
                finished?(false)
                return
            }
            finished?(await self.sendPasteKeystroke(to: pid, launchedAt: launch, onProblem: onProblem))
        }
    }

    /// The modifier keys held right now; a test supplies its own.
    var heldModifiers: @MainActor () -> CGEventFlags = { CGEventSource.flagsState(.combinedSessionState) }
    /// System hooks a test replaces, so no test ever sends a keystroke.
    var accessibilityTrusted: @MainActor () -> Bool = { AXIsProcessTrusted() }
    var frontmostApplication: @MainActor () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication }
    var postPasteKeystroke: @MainActor () -> Void = { ClipboardService.sendPasteKeystroke() }
    /// How long a shortcut's keys may stay down before the paste is given up (the item stays copied).
    var modifierReleaseLimit: Duration = .seconds(2)
    private static let focusReturnDelay: Duration = .milliseconds(80)
    private static let pasteBlockingModifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]

    /// Waits until ⌘, ⌃, ⌥ and ⇧ are up: a paste sent while a shortcut's keys are still held (the paste stack's
    /// ⌃⌥V) would reach the app as ⌃⌥⌘V.
    func waitForModifierRelease(limit: Duration? = nil) async -> Bool {
        let deadline = ContinuousClock.now + (limit ?? modifierReleaseLimit)
        while !heldModifiers().intersection(Self.pasteBlockingModifiers).isEmpty {
            guard ContinuousClock.now < deadline else { return false }
            do { try await Task.sleep(for: Self.activationPoll) } catch { return false }
        }
        return true
    }

    /// Sends ⌘V once the keys are up, only to the app that was in front when the paste was chosen. True when sent.
    private func sendPasteKeystroke(to pid: pid_t, launchedAt launch: Date?, onProblem: (@MainActor (String) -> Void)?) async -> Bool {
        guard await waitForModifierRelease() else {
            let message = String(localized: "Kopyalandı; kısayol tuşları bırakılmadığı için yapıştırılamadı. ⌘V ile yapıştır.")
            report(message)
            onProblem?(message)
            return false
        }
        guard moduleRunning, frontmostApplication()?.processIdentifier == pid,
              NSRunningApplication(processIdentifier: pid)?.launchDate == launch else { return false }
        postPasteKeystroke()
        return true
    }

    /// How long the target app may take to come to the front before the paste is given up (the item stays
    /// copied).
    private static let activationTimeout: Duration = .seconds(1)
    private static let activationPoll: Duration = .milliseconds(40)

    private func pasteAfterActivating(_ target: NSRunningApplication, onProblem: (@MainActor (String) -> Void)?,
                                      finished: (@MainActor (Bool) -> Void)?) {
        let pid = target.processIdentifier, launch = target.launchDate
        target.activate()
        Task { @MainActor [weak self] in
            let deadline = ContinuousClock.now + Self.activationTimeout
            while ContinuousClock.now < deadline {
                guard let self, self.moduleRunning, NSRunningApplication(processIdentifier: pid)?.launchDate == launch else {
                    finished?(false)
                    return
                }
                if self.frontmostApplication()?.processIdentifier == pid {
                    // The app is in front; give its key window a moment to take focus.
                    try? await Task.sleep(for: Self.activationPoll)
                    finished?(await self.sendPasteKeystroke(to: pid, launchedAt: launch, onProblem: onProblem))
                    return
                }
                try? await Task.sleep(for: Self.activationPoll)
            }
            let message = String(localized: "Kopyalandı; hedef uygulama öne gelmediği için yapıştırılamadı. ⌘V ile yapıştır.")
            self?.report(message)
            onProblem?(message)
            finished?(false)
        }
    }

    static func sendPasteKeystroke() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let virtualKeyV: CGKeyCode = 9
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: virtualKeyV, keyDown: keyDown)
            event?.flags = .maskCommand
            event?.post(tap: .cgAnnotatedSessionEventTap)
        }
    }

    package func setPinned(_ pinned: Bool, _ item: ClipboardItem) {
        history.setPinned(pinned, for: item.id)
        scheduleSave()
    }

    package func remove(_ item: ClipboardItem) {
        deleteImages(history.remove(item.id))
        scheduleSave()
    }

    package func clearHistory(includingPinned: Bool) {
        captureGeneration &+= 1
        if storedHistory == .loading { clearAfterStoredHistoryRead = includingPinned || clearAfterStoredHistoryRead == true }
        deleteImages(history.clear(includingPinned: includingPinned))
        if savedHistoryKept { clearKeptHistory(includingPinned: includingPinned) }
        // An unread saved history still points to its images.
        if settings.saveToDisk, storedHistory == .read { archive.removeUnreferencedImages(keeping: history) }
        scheduleSave()
    }

    /// Removes tracking parameters from a stored link.
    package func cleanLink(_ item: ClipboardItem) {
        guard case let .link(url) = item.content,
              let cleaned = LinkCleaner(extraParameters: settings.extraTrackingParameters).clean(url) else { return }
        history.replaceContent(of: item.id, with: .link(cleaned))
        scheduleSave()
    }

    package func canClean(_ item: ClipboardItem) -> Bool {
        guard case let .link(url) = item.content else { return false }
        return LinkCleaner(extraParameters: settings.extraTrackingParameters).clean(url) != nil
    }

    @discardableResult
    private func writeToPasteboard(_ content: ClipboardContent, plain: Bool) -> Bool {
        // Resolve an image before clearing the current clipboard: its backing file may have disappeared.
        var resolvedImage: NSImage?
        if case let .image(reference) = content {
            resolvedImage = image(for: reference)
            guard resolvedImage != nil else { return false }
        }
        pasteboard.clearContents()
        let written: Bool
        switch content {
        case let .text(text): written = pasteboard.setString(text, forType: .string)
        case let .link(url):
            if !plain { _ = pasteboard.writeObjects([url as NSURL]) }
            written = pasteboard.setString(url.absoluteString, forType: .string)
        case let .files(urls):
            if plain { written = pasteboard.setString(urls.map(\.path).joined(separator: "\n"), forType: .string) }
            else { written = pasteboard.writeObjects(urls.map { $0 as NSURL }) }
        case .image:
            written = resolvedImage.map { pasteboard.writeObjects([$0]) } ?? false
        }
        ownChangeCount = pasteboard.changeCount
        lastChangeCount = pasteboard.changeCount
        return written
    }

    // MARK: Clearing the system clipboard

    private func scheduleClear(for changeCount: Int) {
        clearableChangeCount = changeCount
        scheduleClear()
    }

    private func scheduleClear() {
        clearTimer?.invalidate()
        clearTimer = nil
        guard settings.enabled, let minutes = settings.clearClipboardAfterMinutes else { return }
        let timer = Timer(timeInterval: Double(minutes) * 60, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.clearExpiredClipboard() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clearTimer = timer
    }

    /// Runs when the clear timer fires: empties the clipboard only while it still holds the content the history kept.
    func clearExpiredClipboard() {
        guard let clearableChangeCount, pasteboard.changeCount == clearableChangeCount else { return }
        clearSystemClipboard()
    }

    /// Empties the system clipboard; the history keeps its copy.
    package func clearSystemClipboard() {
        guard moduleRunning else { return }
        pasteboard.clearContents()
        ownChangeCount = pasteboard.changeCount
        lastChangeCount = pasteboard.changeCount
    }

    // MARK: Storage

    /// What `history` is next to the history saved on disk.
    private enum StoredHistory {
        /// An empty stand-in: the saved history has not been read (the module is off or has not started).
        case notRead
        /// Being read in the background. Copies made meanwhile wait in the capture chain behind the read.
        case loading
        /// The saved history, or what replaces it on purpose (storage switched to disk, everything erased).
        case read
        /// The saved file is still there but could not be read. Writing would put what memory holds over it, pinned
        /// items included, so the history stays in memory until a later read succeeds.
        case unreadable
    }

    /// Reads the saved history (up to 64 MB of text) off the main thread. The read takes a place in the capture chain,
    /// so copies made meanwhile are recorded into the history it returns, in the order they were made, and nothing is
    /// written before it is in.
    func loadStoredHistoryInBackground() {
        invalidatePendingSave()
        storedHistory = .loading
        storedHistoryRead &+= 1
        let read = storedHistoryRead, writer = archiveWriter, previous = captureChain
        pendingCaptures += 1
        captureChain = Task { [weak self] in
            await previous?.value
            let loaded: Result<ClipboardHistory, any Error>
            do { loaded = .success(try await writer.load()) } catch { loaded = .failure(error) }
            self?.finishStoredHistoryRead(loaded, read: read)
        }
    }

    private func finishStoredHistoryRead(_ loaded: Result<ClipboardHistory, any Error>, read: UInt64) {
        pendingCaptures -= 1
        guard read == storedHistoryRead else { return }
        adoptStoredHistory(loaded)
        enforceLimits()
    }

    /// Reads the saved history before the caller goes on; for a storage switch, which needs it before erasing the disk.
    func loadStoredHistory() {
        invalidatePendingSave()
        storedHistoryRead &+= 1
        adoptStoredHistory(Result { try archiveWriter.loadSynchronously() })
    }

    private func adoptStoredHistory(_ loaded: Result<ClipboardHistory, any Error>) {
        switch loaded {
        case let .success(saved):
            history = saved
            storedHistory = .read
            historyNeedsSave = false
            if let includingPinned = clearAfterStoredHistoryRead { deleteImages(history.clear(includingPinned: includingPinned)) }
            if settings.saveToDisk { archive.removeUnreferencedImages(keeping: history) }
        case let .failure(error):
            // A file that no longer decodes was moved aside, so nothing is left to protect. One that could not be
            // read at all is still in place.
            storedHistory = FileManager.default.fileExists(atPath: archive.historyFile.path) ? .unreadable : .read
            report(String(localized: "Pano geçmişi okunamadı: \(error.localizedDescription)"))
        }
        clearAfterStoredHistoryRead = nil
    }

    /// Drops a background read still running: its history must not arrive after the module stopped or was erased.
    private func cancelStoredHistoryRead() {
        guard storedHistory == .loading else { return }
        storedHistoryRead &+= 1
        storedHistory = .notRead
        clearAfterStoredHistoryRead = nil
    }

    private func enforceLimits() {
        deleteImages(history.prune(olderThan: settings.retentionDays, now: Date()))
        deleteImages(history.enforceCapacity(settings.capacity, budget: settings.memoryBudget))
        scheduleSave()
    }

    private func switchStorage() {
        captureGeneration &+= 1
        invalidatePendingSave()
        if settings.saveToDisk, savedHistoryKept {
            useKeptHistory()
            return
        }
        if settings.saveToDisk {
            for (name, data) in memoryImages { _ = try? archive.storeImage(data, named: name) }
            memoryImages = [:]
            historyNeedsSave = true
            // The history in memory replaces what is on disk, unless that is a saved history that could not be read.
            if storedHistory != .unreadable { storedHistory = .read }
            flushSave()
        } else {
            // Keep what is shown, but move it into memory and erase it from disk. Before the module started, or
            // after it stopped, memory holds only a stand-in: the saved history is read first so it is not lost.
            if storedHistory != .read {
                loadStoredHistory()
                guard storedHistory == .read else {
                    // Unreadable, not gone: the file is still there.
                    savedHistoryKept = FileManager.default.fileExists(atPath: archive.historyFile.path)
                    return
                }
            }
            for item in history.items {
                if case let .image(reference) = item.content,
                   let data = try? Data(contentsOf: archive.imageURL(reference.fileName)) { memoryImages[reference.fileName] = data }
            }
            if eraseSavedHistoryOnSwitchOff {
                eraseKeptHistory()
            } else {
                savedHistoryKept = FileManager.default.fileExists(atPath: archive.historyFile.path)
            }
        }
    }

    /// Storage is on again and a history was kept on disk: that file is the history. What was copied meanwhile lived only
    /// in memory; it goes on top of the file's items, and the result is saved.
    private func useKeptHistory() {
        savedHistoryKept = false
        let memoryOnly = history, memoryOnlyImages = memoryImages
        memoryImages = [:]
        storedHistory = .notRead
        loadStoredHistory()
        guard storedHistory == .read else {
            // The file could not be read: it stays as it is and memory keeps what it had.
            memoryImages = memoryOnlyImages
            return
        }
        history.merge(newerItemsOf: memoryOnly)
        for (name, data) in memoryOnlyImages { _ = try? archive.storeImage(data, named: name) }
        flushSave()
    }

    /// Clearing while the saved file is kept: unpinned items go from it too, pinned ones stay, as with storage on.
    private func clearKeptHistory(includingPinned: Bool) {
        guard !includingPinned else { return eraseKeptHistory() }
        do {
            var kept = try archiveWriter.loadSynchronously()
            let orphaned = kept.clear(includingPinned: false)
            storageRevision &+= 1
            try archiveWriter.saveSynchronously(kept, revision: storageRevision)
            archive.deleteImages(orphaned)
        } catch { report(error.localizedDescription) }
    }

    private func eraseKeptHistory() {
        do {
            try archiveWriter.eraseAllSynchronously()
            savedHistoryKept = false
        } catch { report(error.localizedDescription) }
    }

    private func forgetImage(_ name: String, onDisk: Bool) {
        memoryImages[name] = nil
        if onDisk, storedHistory == .read { archive.deleteImages([name]) }
    }

    private func deleteImages(_ names: [String]) {
        guard !names.isEmpty else { return }
        for name in names {
            memoryImages[name] = nil
            imageCache.removeObject(forKey: name as NSString)
            thumbnailCache.removeObject(forKey: name as NSString)
        }
        // Files are named by content, so a saved history not read yet may point to the same file. The next read
        // removes the ones it does not use.
        if settings.saveToDisk, storedHistory == .read { archive.deleteImages(names) }
    }

    /// Unsaved changes that may go to disk: only over the saved history once it was read.
    private var mayWriteHistory: Bool { settings.saveToDisk && historyNeedsSave && storedHistory == .read }

    /// Coalesces bursts of copies into one write a second later.
    private func scheduleSave() {
        guard mayWriteHistory else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.saveInBackground()
        }
    }

    /// At most one automatic snapshot is retained; changes during a write stay dirty in `history`.
    func saveInBackground() {
        saveTask?.cancel()
        saveTask = nil
        guard mayWriteHistory else { return }
        guard !backgroundSaveInFlight else { saveAgainWhenReady = true; return }
        saveRequest &+= 1
        let request = saveRequest, revision = storageRevision
        backgroundSaveInFlight = true
        archiveWriter.save(history, revision: revision) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.saveRequest == request else { return }
                self.backgroundSaveInFlight = false
                if self.storageRevision == revision {
                    switch result {
                    case .success: self.historyNeedsSave = false
                    case let .failure(error):
                        self.report(String(localized: "Pano geçmişi kaydedilemedi: \(error.localizedDescription)"))
                    }
                }
                let again = self.saveAgainWhenReady
                self.saveAgainWhenReady = false
                if again { self.saveInBackground() }
            }
        }
    }

    private func invalidatePendingSave() {
        saveTask?.cancel()
        saveTask = nil
        saveRequest &+= 1
        storageRevision &+= 1
        backgroundSaveInFlight = false
        saveAgainWhenReady = false
    }

    func flushSave() {
        saveTask?.cancel()
        saveTask = nil
        saveRequest &+= 1
        backgroundSaveInFlight = false
        saveAgainWhenReady = false
        guard mayWriteHistory else { return }
        do {
            try archiveWriter.saveSynchronously(history, revision: storageRevision)
            historyNeedsSave = false
        } catch { report(String(localized: "Pano geçmişi kaydedilemedi: \(error.localizedDescription)")) }
    }

    /// Deletes everything stored, including pinned items and images.
    package func eraseEverything() {
        cancelStoredHistoryRead()
        captureGeneration &+= 1
        invalidatePendingSave()
        history = ClipboardHistory()
        // Nothing is kept anywhere now, so the empty history is the real one.
        storedHistory = .read
        memoryImages = [:]
        imageCache.removeAllObjects()
        thumbnailCache.removeAllObjects()
        do {
            try archiveWriter.eraseAllSynchronously()
            historyNeedsSave = false
            savedHistoryKept = false
        } catch { report(error.localizedDescription) }
    }

    private func report(_ message: String) {
        lastError = message
    }

    package func dismissError() { lastError = nil }

    // MARK: Panel

    package func togglePanel() {
        guard moduleRunning, settings.enabled else { return }
        panel.toggle()
    }
}

extension ClipboardPasteAccess {
    init(systemBehavior: NSPasteboard.AccessBehavior) {
        switch systemBehavior {
        case .ask: self.init(.ask)
        case .alwaysDeny: self.init(.alwaysDeny)
        case .alwaysAllow: self.init(.alwaysAllow)
        case .default: self.init(.notAskedYet)
        @unknown default: self.init(.notAskedYet)
        }
    }
}

#if DEBUG
extension ClipboardService {
    /// Lets a test drive `poll()` on a private pasteboard without the poll timer, the global shortcut and the
    /// sleep observers that `start()` installs.
    func runWithoutSystemHooksForTesting() {
        moduleRunning = true
        pasteStackPanel = nil
    }

    package var moduleDiagnosticResources: [String: Int] { ["pollTimer": pollTimer?.isValid == true ? 1 : 0, "clearTimer": clearTimer?.isValid == true ? 1 : 0, "secretTimer": secretTimer?.isValid == true ? 1 : 0, "observers": observers.count, "shortcut": shortcutRegistered ? 1 : 0, "pauseTimer": pauseEnd == nil ? 0 : 1] }
}
#endif
