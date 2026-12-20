import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import MacPocketCore
import Synchronization
import MacPocketUI

/// Tools → Metin Kısayolları: expands a typed trigger into its text in any app.
///
/// A listen-only keyboard tap on its own thread feeds `TypingBuffer` and matches there, so typing never waits for
/// MacPocket; only a match hops to the main thread, which checks Secure Input, the focused field and the app again
/// before `TextSnippetInserter` replaces the trigger. The tap exists only while the module runs, expansion is on, at
/// least one snippet can expand and Accessibility is granted. What is typed stays in the buffer's few characters in
/// memory: it is never logged or written anywhere.
@MainActor
final class TextSnippetService: ObservableObject {
    static let shared = TextSnippetService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("TextSnippetService")
    #endif

    @Published private(set) var moduleRunning = false
    @Published var settings: TextSnippetSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            pushTapState()
            configure()
        }
    }
    @Published private(set) var snippets: [TextSnippet] = []
    /// Every snippet's issues, recomputed with each change.
    @Published private(set) var issues: [UUID: [TextSnippetIssue]] = [:]
    @Published private(set) var tapActive = false
    @Published private(set) var trusted = AXIsProcessTrusted()
    /// The snippet file could not be read at launch and was set aside; shown until the person dismisses it.
    @Published var readProblem: String?
    /// The last save failed; cleared by the next save that works.
    @Published private(set) var saveProblem: String?
    /// The snippet file exists but could not be read and could not be set aside (or is from a newer version): the
    /// library is read-only until MacPocket can read it, so it is never overwritten.
    @Published private(set) var libraryLocked = false
    /// Set when an expansion was skipped for a reason the person may not see (for the page and diagnostics).
    @Published private(set) var lastSkipReason: SkipReason?

    enum SkipReason: Equatable {
        case secureInput, passwordField, clipboardUnavailable
    }

    var status: TextSnippetStatus {
        TextSnippetStatus(moduleRunning: moduleRunning, enabled: settings.enabled, hasExpandableSnippets: !expandable.isEmpty,
                          trusted: trusted, tapInstalled: tapActive)
    }

    private(set) var expandable: [TextSnippet] = []
    private let defaults: UserDefaults
    private let store: TextSnippetStore
    private let inserter = TextSnippetInserter()
    private let tapState = Mutex(TapState())
    private var tap: KeyEventTap?
    private var creationFailed = false
    private var permissionWatch: AnyCancellable?
    private var activationObserver: NSObjectProtocol?
    /// Settings › Import and Reset write the preferences directly; this follows them while the module runs.
    private var settingsObserver: AnyCancellable?
    private var appObserver: NSObjectProtocol?
    private var layoutObserver: NSObjectProtocol?
    private var saveTask: Task<Void, Never>?
    private var libraryLoaded = false

    /// What the tap thread reads for every key press; written on the main thread under the lock.
    private struct TapState {
        var buffer = TypingBuffer(capacity: 0)
        var matcher = TextSnippetMatcher(snippets: [])
        var reader = TextSnippetKeyReader()
        var snippetsByID: [UUID: TextSnippet] = [:]
        var settings = TextSnippetSettings()
        var frontmostBundleID: String?
        /// MacPocket itself is frontmost: its own fields (the trigger editor) never expand; the page's try-it field
        /// expands on its own.
        var frontmostIsSelf = false
        /// Between a match and the end of its insertion: keys typed meanwhile are not matched.
        var expanding = false
        /// A key or click arrived while `expanding`: it reached the app after the trigger, so deleting the trigger's
        /// length would remove the wrong characters, and the expansion is abandoned.
        var interrupted = false
    }

    /// `shared` in the app; tests pass their own preferences and file.
    init(defaults: UserDefaults = .standard, store: TextSnippetStore = TextSnippetStore()) {
        self.defaults = defaults
        self.store = store
        settings = TextSnippetSettings.load(from: defaults)
    }

    // MARK: - Module

    func start() {
        guard !moduleRunning, PocketModule.textSnippets.isAvailable() else { return }
        moduleRunning = true
        loadLibraryIfNeeded()
        reloadSettings()
        settingsObserver = DefaultsKeyObserver.shared.observe(TextSnippetSettings.storageKeys, in: defaults) { [weak self] in
            self?.reloadSettings()
        }
        observeActivation()
        configure(retryFailedTap: true)
    }

    func stopForModule() {
        moduleRunning = false
        removeTap()
        permissionWatch = nil
        settingsObserver = nil
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
        inserter.restorePendingClipboard()
        flushSave()
    }

    /// The switch, from Shortcuts. While the module is off nothing follows the stored preferences, so they are read
    /// first: an import or reset made meanwhile must not be overwritten with the older copy.
    func setEnabled(_ enabled: Bool) {
        reloadSettings()
        settings.enabled = enabled
    }

    private func reloadSettings() {
        let stored = TextSnippetSettings.load(from: defaults)
        if stored != settings { settings = stored }
    }

    /// Installs or removes the tap to match the module, the switch, the snippets and the permission.
    func configure(retryFailedTap: Bool = false) {
        let wasTrusted = trusted
        let nowTrusted = AccessibilityTrustMonitor.shared.isTrusted()
        if trusted != nowTrusted { trusted = nowTrusted }
        if retryFailedTap || trusted != wasTrusted { creationFailed = false }
        let wanted = TextSnippetStatus.wantsTap(moduleRunning: moduleRunning, enabled: settings.enabled,
                                                hasExpandableSnippets: !expandable.isEmpty, trusted: trusted)
        if wanted && tap == nil && !creationFailed { installTap() }
        if !wanted && tap != nil { removeTap() }
        if tapActive != (tap != nil) { tapActive = tap != nil }
        let watching = moduleRunning && settings.enabled
        if watching, permissionWatch == nil {
            permissionWatch = AccessibilityTrustMonitor.shared.watch { [weak self] in self?.configure() }
        } else if !watching {
            permissionWatch = nil
        }
    }

    private func observeActivation() {
        guard activationObserver == nil else { return }
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                                                    queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.configure(retryFailedTap: true) }
        }
    }

    // MARK: - Library

    func loadLibraryIfNeeded() {
        guard !libraryLoaded else { return }
        libraryLoaded = true
        do {
            snippets = try store.load()
        } catch let error as TextSnippetStoreError where error.isNewerVersion {
            // A newer MacPocket wrote it: leave it in place for that version and change nothing here.
            libraryLocked = true
            readProblem = String(localized: "Kayıtlı metin kısayolları MacPocket’in daha yeni bir sürümünden; bu sürümde değiştirilemez.")
            snippets = []
        } catch {
            // Never overwrite what could not be read: set it aside and start a new file.
            let reason = error.localizedDescription
            if let aside = try? store.moveAside() {
                readProblem = String(localized: "Kayıtlı metin kısayolları okunamadı (\(reason)). Dosya \(aside.lastPathComponent) adıyla destek klasöründe saklandı.")
            } else {
                libraryLocked = true
                readProblem = String(localized: "Kayıtlı metin kısayolları okunamadı: \(reason)")
            }
            snippets = []
        }
        libraryChanged(save: false)
    }

    /// Adds an empty, enabled snippet with a free trigger and returns its id.
    @discardableResult
    func addSnippet() -> UUID? {
        guard !libraryLocked, snippets.count < TextSnippetValidation.maximumSnippetCount else { return nil }
        let triggers = Set(snippets.map(\.trigger))
        let trigger = (1...).lazy.map { ";yeni\($0)" }.first { !triggers.contains($0) } ?? ";yeni"
        let snippet = TextSnippet(trigger: trigger, expansion: "")
        snippets.append(snippet)
        libraryChanged()
        return snippet.id
    }

    func update(_ snippet: TextSnippet) {
        guard !libraryLocked, let index = snippets.firstIndex(where: { $0.id == snippet.id }), snippets[index] != snippet else { return }
        snippets[index] = snippet
        libraryChanged()
    }

    func delete(_ ids: Set<UUID>) {
        guard !libraryLocked, !ids.isEmpty else { return }
        snippets.removeAll { ids.contains($0.id) }
        libraryChanged()
    }

    /// Puts back snippets removed by `delete`, at their old positions where possible (undo), up to the library limit;
    /// what does not fit is reported instead of being written into a file that would not load.
    func restore(_ removed: [(index: Int, snippet: TextSnippet)]) {
        guard !libraryLocked else { return }
        var restoredAll = true
        for entry in removed.sorted(by: { $0.index < $1.index }) where !snippets.contains(where: { $0.id == entry.snippet.id }) {
            guard snippets.count < TextSnippetValidation.maximumSnippetCount else { restoredAll = false; continue }
            snippets.insert(entry.snippet, at: min(entry.index, snippets.count))
        }
        libraryChanged()
        guard !restoredAll else { return }
        PocketToast.show(String(localized: "Kısayol sınırına ulaşıldı; silinenlerin bir kısmı geri alınamadı."),
                         symbol: "exclamationmark.triangle")
    }

    func exportData() throws -> Data { try TextSnippetStore.encode(snippets) }

    func importData(_ data: Data) throws -> TextSnippetImport.Result {
        guard !libraryLocked else { throw TextSnippetStoreError.unreadable }
        let result = TextSnippetImport.merge(try TextSnippetStore.decode(data), into: snippets)
        // Refused here, before anything changes, rather than when the larger library fails to save.
        _ = try TextSnippetStore.encode(result.library)
        snippets = result.library
        libraryChanged()
        return result
    }

    private func libraryChanged(save: Bool = true) {
        issues = TextSnippetValidation.issues(in: snippets)
        expandable = snippets.filter { snippet in snippet.isEnabled && !(issues[snippet.id] ?? []).contains(where: \.isError) }
        pushTapState()
        if save { scheduleSave() }
        configure()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.flushSave()
        }
    }

    private func flushSave() {
        guard let saveTask, !libraryLocked else { return }
        saveTask.cancel()
        self.saveTask = nil
        do {
            try store.save(snippets)
            if saveProblem != nil { saveProblem = nil }
        } catch {
            saveProblem = String(localized: "Metin kısayolları kaydedilemedi: \(error.localizedDescription)")
        }
    }

    // MARK: - Tap

    private func pushTapState() {
        let matcher = TextSnippetMatcher(snippets: expandable)
        let byID = Dictionary(expandable.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let settings = settings
        tapState.withLock { state in
            state.matcher = matcher
            state.snippetsByID = byID
            state.settings = settings
            state.buffer = TypingBuffer(capacity: matcher.longestTrigger)
        }
    }

    private func installTap() {
        let mask = CGEventMask((1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.leftMouseDown.rawValue)
                               | (1 << CGEventType.rightMouseDown.rawValue) | (1 << CGEventType.otherMouseDown.rawValue))
        refreshFrontmostApp()
        refreshLayout()
        // Appended at the tail: keys another MacPocket tap swallows (Screen Cleaning) never reach the buffer.
        guard let tap = KeyEventTap(name: "MacPocket.TextSnippets", mask: mask, options: .listenOnly, place: .tailAppendEventTap,
                                    onDisabled: { [weak self] in self?.forgetTyping() }, filter: { [weak self] type, event in
            self?.handleOnTapThread(type, event)
            return true
        }) else {
            creationFailed = true
            return
        }
        self.tap = tap
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                        object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshFrontmostApp() }
        }
        layoutObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLayout() }
        }
    }

    private func removeTap() {
        tap?.stop()
        tap = nil
        if let appObserver { NSWorkspace.shared.notificationCenter.removeObserver(appObserver) }
        appObserver = nil
        if let layoutObserver { DistributedNotificationCenter.default().removeObserver(layoutObserver) }
        layoutObserver = nil
        tapState.withLock { state in
            state.buffer.reset()
            state.reader.reset()
            state.expanding = false
        }
        if tapActive { tapActive = false }
    }

    /// Another app means another field: start over. A window or field change inside one app is noticed through the
    /// click, Tab or shortcut that causes it, not here.
    private func refreshFrontmostApp() {
        let app = NSWorkspace.shared.frontmostApplication
        let bundleID = app?.bundleIdentifier
        let isSelf = app?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        tapState.withLock { state in
            state.frontmostBundleID = bundleID
            state.frontmostIsSelf = isSelf
            state.buffer.reset()
            state.reader.reset()
        }
    }

    private func refreshLayout() {
        let layout = SystemKeyboardLayout.currentKeyLayoutData().map(KeyLayoutData.init(data:))
        let keyboardType = UInt32(LMGetKbdType())
        tapState.withLock { state in
            state.reader.layout = layout
            state.reader.keyboardType = keyboardType
            state.reader.reset()
        }
    }

    /// Keys were missed (macOS switched the tap off for a moment): what the buffer holds may not end at the caret.
    nonisolated private func forgetTyping() {
        tapState.withLock { state in
            state.buffer.reset()
            state.reader.reset()
        }
    }

    /// Runs for every key press and click while the tap exists; must stay cheap and never wait for the main thread.
    nonisolated private func handleOnTapThread(_ type: CGEventType, _ event: CGEvent) {
        let marker = event.getIntegerValueField(.eventSourceUserData)
        // Keys MacPocket posts (this tool's own insertion, the Command Bar's paste) are not typing.
        if marker == PocketSyntheticKey.marker { return }
        let match: TextSnippetMatch? = tapState.withLock { state in
            if state.expanding { state.interrupted = true }
            guard type == .keyDown, marker != SystemInputActions.marker, !state.expanding, !state.frontmostIsSelf else {
                state.buffer.reset()
                state.reader.reset()
                return nil
            }
            let input = state.reader.read(keyCode: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags,
                                          eventText: Self.text(of: event))
            let bundleID = state.frontmostBundleID
            let settings = state.settings
            let snippets = state.snippetsByID
            let found = state.buffer.handle(input, matcher: state.matcher) { id in
                snippets[id].map { TextSnippetPolicy.allows($0, in: bundleID, settings: settings) } ?? false
            }
            if found != nil {
                state.expanding = true
                state.interrupted = false
            }
            return found
        }
        guard let match else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.expand(match) }
        }
    }

    nonisolated private static func text(of event: CGEvent) -> String {
        var length = 0
        var characters = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: characters.count, actualStringLength: &length, unicodeString: &characters)
        return String(utf16CodeUnits: characters, count: length)
    }

    // MARK: - Expansion

    private func expand(_ match: TextSnippetMatch) {
        defer { tapState.withLock { $0.expanding = false } }
        guard tap != nil, let snippet = expandable.first(where: { $0.id == match.snippetID }) else { return }
        // A paste still waiting to be undone goes back first, so `{clipboard}` reads the person's own clipboard.
        inserter.restorePendingClipboard()
        // The tap saw the key before these were true or false again; checked at the moment of acting.
        if IsSecureEventInputEnabled() { return skip(.secureInput) }
        let frontmost = NSWorkspace.shared.frontmostApplication
        // A MacPocket panel (Command Bar, Clipboard) takes keys while another app stays frontmost.
        guard NSApp.keyWindow == nil, let frontmost, frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              TextSnippetPolicy.allows(snippet, in: frontmost.bundleIdentifier, settings: settings) else { return }
        if Self.focusedFieldIsSecure(in: frontmost.processIdentifier) { return skip(.passwordField) }
        let clipboard = TextSnippetTemplate.usesClipboard(snippet.expansion) ? NSPasteboard.general.string(forType: .string) : nil
        let rendered = TextSnippetTemplate.render(snippet.expansion, context: .init(date: Date(), locale: pocketLocale, clipboard: clipboard))
        guard let plan = inserter.prepare(rendered) else {
            skip(.clipboardUnavailable)
            PocketToast.show(String(localized: "Metin kısayolu açılamadı: pano kopyalanamadı."), symbol: "exclamationmark.triangle")
            return
        }
        // Checked last, just before the first key is sent: a key typed after the trigger has already reached the app.
        guard !tapState.withLock({ $0.interrupted }) else { return }
        guard inserter.perform(plan, rendered, replacingCharacters: match.triggerLength) else {
            skip(.clipboardUnavailable)
            return
        }
        lastSkipReason = nil
        recordUse(of: snippet.id)
    }

    private func skip(_ reason: SkipReason) {
        if lastSkipReason != reason { lastSkipReason = reason }
    }

    private func recordUse(of id: UUID) {
        guard let index = snippets.firstIndex(where: { $0.id == id }) else { return }
        snippets[index].useCount += 1
        snippets[index].lastUsed = Date()
        // Counts change nothing the matcher reads; only the file and the list.
        scheduleSave()
    }

    /// Whether the app's focused element is a password field. A short timeout, set on this app's element only (on
    /// the system-wide element it would change every Accessibility call MacPocket makes): an app that does not answer
    /// is not a reason to hold up typing, and Secure Input covers password fields that turn it on.
    private static func focusedFieldIsSecure(in pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        let element = unsafeDowncast(focused, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(element, 0.1)
        var subrole: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole) == .success else { return false }
        return (subrole as? String) == kAXSecureTextFieldSubrole
    }
}

#if DEBUG
extension TextSnippetService {
    var moduleDiagnosticResources: [String: Int] {
        ["tap": tap == nil ? 0 : 1, "settingsObserver": settingsObserver == nil ? 0 : 1, "appObserver": appObserver == nil ? 0 : 1, "layoutObserver": layoutObserver == nil ? 0 : 1,
         "permissionWatch": permissionWatch == nil ? 0 : 1]
    }
}
#endif
