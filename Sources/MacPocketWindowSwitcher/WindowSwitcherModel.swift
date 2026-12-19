import AppKit
import Combine
import MacPocketCore
import SwiftUI

/// One card's image state. Cards observe their own slot, so a capture redraws that card only
/// instead of invalidating the grid and every other card.
@MainActor
@Observable
final class SwitcherThumbnailSlot {
    fileprivate(set) var image: NSImage?
    fileprivate(set) var unavailable = false
}

/// Shared window list for the keyboard switcher and the Tools detail table.
@MainActor
@Observable
package final class WindowSwitcherModel {
    package private(set) var windows: [SwitchableWindow] = [] { didSet { filteredCache = nil } }
    package private(set) var trusted = AXIsProcessTrusted()
    package private(set) var partial = false
    package private(set) var otherSpacesVisible = false
    package private(set) var spaceMetadataAvailable = false
    package private(set) var spaceMetadataPartial = false
    package private(set) var busy = false
    package private(set) var actionBusy = false
    package var failure: String?
    package var selection: String?
    /// Table search in Tools.
    package var search = "" { didSet { filteredCache = nil } }
    /// Type-to-search inside the switcher panel.
    package var sessionSearch = "" { didSet { filteredCache = nil } }
    package private(set) var isSearching = false
    /// Live thumbnails keyed by window id; only populated while the switcher is open. Views read
    /// `thumbnailSlot(for:)` instead, so these two are not observed directly.
    @ObservationIgnored package private(set) var thumbnails: [String: NSImage] = [:] {
        didSet { for (id, slot) in thumbnailSlots where slot.image !== thumbnails[id] { slot.image = thumbnails[id] } }
    }
    @ObservationIgnored private(set) var unavailableThumbnails = Set<String>() {
        didSet {
            for (id, slot) in thumbnailSlots {
                let unavailable = unavailableThumbnails.contains(id)
                if slot.unavailable != unavailable { slot.unavailable = unavailable }
            }
        }
    }
    @ObservationIgnored private var thumbnailSlots: [String: SwitcherThumbnailSlot] = [:]
    /// Application-owned Dock values, populated only while the HUD is visible.
    package private(set) var applicationBadges: [DockBadgeTarget: DockApplicationBadge] = [:]
    /// Large image of the selected window for the in-place preview.
    package private(set) var selectedPreview: (id: String, image: NSImage)?
    package var preview: NSImage?
    package var previewBusy = false
    package var previewMessage: String?
    private(set) var lastRefresh: Date?

    package private(set) var lifecycleRevision: UInt64 = 0
    @ObservationIgnored private var appliedLifecycle: WindowLifecycleSnapshot = .unavailable

    package var foregroundPID: Int32? { didSet { filteredCache = nil } }
    /// Non-nil while a switcher session runs; it replaces the table filters.
    package var sessionFilter: WindowListFilter? { didSet { filteredCache = nil } }
    /// Narrowing chosen inside the open panel, on top of `sessionFilter`.
    var sessionScope = SwitcherSessionScope() { didSet { filteredCache = nil } }
    package var sessionDisplayID: UInt32? { didSet { filteredCache = nil } }
    package var sessionOrder: WindowSortOrder? { didSet { filteredCache = nil } }
    private(set) var sessionPointerLocation: CGPoint? { didSet { filteredCache = nil } }
    private(set) var sessionPointerApplicationPID: Int32? { didSet { filteredCache = nil } }
    private(set) var exceptionRules: [SwitcherExceptionRule] { didSet { filteredCache = nil } }
    /// Selection, image and badge updates reuse the same projection. Its inputs invalidate the
    /// cache above; effective defaults ordering and locale are checked on read as they can change
    /// outside this object. One bounded value array is retained, never AX handles or images.
    @ObservationIgnored private var filteredCache: (order: WindowSortOrder,locale: String,windows: [SwitchableWindow])?
    @ObservationIgnored package let defaults: UserDefaults
    @ObservationIgnored private let badgeReader: any DockApplicationBadgeReading
    @ObservationIgnored private var badgeSessionID: UUID?
    @ObservationIgnored private var badgeWorkerID: UUID?
    @ObservationIgnored private let cursorFollower: any WindowCursorFollowing
    @ObservationIgnored private var focusGeneration = UUID()
    @ObservationIgnored private var exceptionObserver: AnyCancellable?
    @ObservationIgnored private let catalog: any WindowCatalogServing
    @ObservationIgnored private let focusObservation: any WindowFocusObserving
    @ObservationIgnored private let lifecycleObservation: any WindowLifecycleObserving
    @ObservationIgnored private let previews: any WindowPreviewCapturing
    @ObservationIgnored private let permitsCapture: @MainActor () -> Bool
    @ObservationIgnored private var activationObserver: AnyCancellable?
    @ObservationIgnored private var lifecycleObserver: AnyCancellable?
    @ObservationIgnored private var refreshTask: Task<WindowCatalogReport, Never>?
    @ObservationIgnored private var refreshID = UUID()
    @ObservationIgnored private var appliedRefreshID: UUID?
    /// Windows brought to the front while a scan was running, oldest first: that scan read the old order, so its
    /// report gets the same promotions, in the same order, when it arrives.
    @ObservationIgnored private var promotionsAwaitingScan: (refresh: UUID, windows: [(id: String, time: Date)])?
    @ObservationIgnored private var thumbnailGeneration = UUID()
    @ObservationIgnored private var visibleThumbnailIDs = Set<String>()
    /// When each cached image was captured and which window state it shows; kept across sessions with the images.
    @ObservationIgnored private var thumbnailRecords: [String: WindowThumbnailRecord] = [:]
    @ObservationIgnored private var thumbnailSessionStartedAt = Date()
    /// Windows whose capture failed, and when to try again; kept across sessions so a window that cannot be
    /// captured is not asked for again on every opening.
    @ObservationIgnored private var thumbnailFailures: [String: WindowThumbnailBackoff] = [:]
    @ObservationIgnored private var lastThumbnailSessionChange: ContinuousClock.Instant?
    /// The pixel size the running worker asks for; it grows when the cards grow.
    @ObservationIgnored private var thumbnailPixels = CGSize.zero
    /// The pixel size of each window's latest capture request, successful or not, so a failed upsize is not retried
    /// in a loop.
    @ObservationIgnored private var thumbnailRequestedPixels: [String: CGSize] = [:]
    @ObservationIgnored private var thumbnailAccessedAt: [String: Date] = [:]
    @ObservationIgnored private var thumbnailCosts: [String: Int] = [:]
    @ObservationIgnored private let thumbnailCacheBudget: Int
    @ObservationIgnored private var thumbnailRequests: AsyncStream<Void>.Continuation?
    @ObservationIgnored private var thumbnailWorkerID: UUID?
    @ObservationIgnored private var actionReconciliationTask: Task<Void, Never>?
    @ObservationIgnored private var actionReconciliationID = UUID()
    @ObservationIgnored private var thumbnailAttemptedIDs = Set<String>()
    /// Selection steps closer together than this form one burst (a held Tab repeats every 30–90 ms): after the
    /// first step, only the step the selection settles on captures the large preview.
    static let previewSettleInterval: Duration = .milliseconds(120)
    @ObservationIgnored private var lastPreviewRequest: ContinuousClock.Instant?
    @ObservationIgnored private let now: @MainActor () -> ContinuousClock.Instant
    @ObservationIgnored private let sleep: @MainActor (Duration) async throws -> Void
    package var thumbnailSessionID: UUID { thumbnailGeneration }
    /// A frozen (stopped) app cannot answer Accessibility: each call would wait out its timeout and the raise
    /// could fail. It is resumed before its window is touched.
    @ObservationIgnored private let resumeFrozen: @MainActor (pid_t) -> Void

    package init(resumeFrozen: @escaping @MainActor (pid_t) -> Void,
                 windows: [SwitchableWindow] = [], catalog: any WindowCatalogServing = WindowCatalog(),
                 focusObservation: any WindowFocusObserving = WindowFocusObservation(),
                 lifecycleObservation: any WindowLifecycleObserving = WindowLifecycleObservation(),
                 previews: any WindowPreviewCapturing = WindowPreviewProvider(),
                 thumbnailCacheBudget: Int = 64 * 1024 * 1024, defaults: UserDefaults = .standard,
                 cursorFollower: any WindowCursorFollowing = WindowCursorFollower(),
                 badgeReader: any DockApplicationBadgeReading = DockApplicationBadgeReader(),
                 permitsCapture: @escaping @MainActor () -> Bool = { WindowPreviewProvider.permitted },
                 now: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
                 sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.resumeFrozen = resumeFrozen
        self.now = now
        self.sleep = sleep
        self.cursorFollower = cursorFollower
        self.badgeReader = badgeReader
        self.defaults = defaults
        self.exceptionRules = SwitcherExceptionStore.load(defaults).rules
        self.windows = windows
        self.catalog = catalog
        self.focusObservation = focusObservation
        self.lifecycleObservation = lifecycleObservation
        self.previews = previews
        self.thumbnailCacheBudget = max(0, thumbnailCacheBudget)
        self.permitsCapture = permitsCapture
    }

    package func startObserving() {
        guard activationObserver == nil else { return }
        reloadExceptions()
        exceptionObserver = DefaultsKeyObserver.shared.observe(SwitcherExceptionStore.storageKeys, in: defaults) { [weak self] in
            self?.reloadExceptions()
        }
        focusObservation.start()
        lifecycleObservation.start()
        lifecycleObserver = NotificationCenter.default.publisher(for: WindowLifecycleObservation.didChangeNotification)
            .sink { [weak self] notification in
                guard let snapshot = notification.userInfo?[WindowLifecycleObservation.snapshotKey] as? WindowLifecycleSnapshot else { return }
                MainActor.assumeIsolated { self?.lifecycleChanged(snapshot) }
            }
        activationObserver = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let pid = app.processIdentifier
                Task { @MainActor [weak self] in await self?.catalog.noteApplicationActivation(pid) }
            }
    }

    package func stopObserving() {
        focusGeneration = UUID()
        stopApplicationBadges()
        cancelActionReconciliation()
        focusObservation.stop()
        lifecycleObservation.stop()
        lifecycleObserver = nil
        activationObserver = nil
        exceptionObserver = nil
        invalidateSnapshot()
        clearThumbnails()
    }

    /// A Space/display notification invalidates a scan that may have begun in the old environment.
    /// Callers of that scan can finish, but its report cannot overwrite the next one.
    func invalidateSnapshot() {
        refreshTask?.cancel()
        refreshTask = nil
        refreshID = UUID()
        busy = false
        // A window that could not be captured may be capturable in the new environment (another Space, a display).
        thumbnailFailures = [:]
    }

    private func lifecycleChanged(_ snapshot: WindowLifecycleSnapshot) {
        invalidateSnapshot()
        let groups = Set(windows.filter { window in
            window.windowID.map { snapshot.invalidates($0, since: appliedLifecycle) } == true
        }.compactMap { $0.nativeTab?.groupID })
        windows.removeAll { window in
            window.windowID.map { snapshot.invalidates($0, since: appliedLifecycle) } == true
                || window.nativeTab.map { groups.contains($0.groupID) } == true
        }
        let present = Set(windows.map(\.id))
        retainThumbnails(present)
        if let selectedPreview, !present.contains(selectedPreview.id) { self.selectedPreview = nil }
        preview = nil
        lifecycleRevision &+= 1
    }

    private func retainThumbnails(_ present: Set<String>) {
        if thumbnails.keys.contains(where: { !present.contains($0) }) { thumbnails = thumbnails.filter { present.contains($0.key) } }
        thumbnailRecords = thumbnailRecords.filter { present.contains($0.key) }
        thumbnailFailures = thumbnailFailures.filter { present.contains($0.key) }
        thumbnailRequestedPixels = thumbnailRequestedPixels.filter { present.contains($0.key) }
        thumbnailAccessedAt = thumbnailAccessedAt.filter { present.contains($0.key) }
        thumbnailCosts = thumbnailCosts.filter { present.contains($0.key) }
        unavailableThumbnails.formIntersection(present)
        if thumbnailSlots.keys.contains(where: { !present.contains($0) }) { thumbnailSlots = thumbnailSlots.filter { present.contains($0.key) } }
    }

    /// Stable per-window image state for a card; created on first use with the current values.
    func thumbnailSlot(for id: String) -> SwitcherThumbnailSlot {
        if let slot = thumbnailSlots[id] { return slot }
        let slot = SwitcherThumbnailSlot()
        slot.image = thumbnails[id]
        slot.unavailable = unavailableThumbnails.contains(id)
        thumbnailSlots[id] = slot
        return slot
    }

    func reloadExceptions() {
        let rules = SwitcherExceptionStore.load(defaults).rules
        if rules != exceptionRules { exceptionRules = rules }
    }

    package var order: WindowSortOrder { WindowSortOrder(rawValue: defaults.string(forKey: "switcher.sort") ?? "recent") ?? .recent }

    package var filtered: [SwitchableWindow] {
        let effectiveOrder = sessionFilter != nil ? (sessionOrder ?? order) : order
        let locale = Locale.current.identifier
        if let cached = filteredCache,cached.order == effectiveOrder,cached.locale == locale { return cached.windows }
        let result: [SwitchableWindow]
        if let filter = sessionFilter {
            result = sessionScope.apply(WindowFiltering.apply(windows, filter: sessionScope.narrowing(filter),
                context: .init(foregroundPID: foregroundPID, displayID: sessionDisplayID,
                               pointerLocation: sessionPointerLocation, pointerApplicationPID: sessionPointerApplicationPID),
                search: sessionSearch, order: effectiveOrder, exceptions: exceptionRules))
        } else {
            result = WindowFiltering.apply(windows, search: search, order: effectiveOrder, exceptions: exceptionRules)
        }
        filteredCache = (effectiveOrder,locale,result)
        return result
    }

    package var selected: SwitchableWindow? { filtered.first { $0.id == selection } }

    package func beginSearch() { if !isSearching { isSearching = true } }
    package func resetSessionSearch() {
        if !sessionSearch.isEmpty { sessionSearch = "" }
        if isSearching { isSearching = false }
    }

    func captureSessionPointer(at point: CGPoint?) {
        sessionPointerLocation = point
        sessionPointerApplicationPID = WindowFiltering.applicationUnderPointer(windows, at: point)
    }

    /// A fresh CLI inventory shares observed focus history without changing the HUD/table selection.
    func commandSnapshot() async -> WindowCatalogReport { await catalog.snapshot() }

    package func refresh() async {
        if foregroundPID == nil { foregroundPID = NSWorkspace.shared.frontmostApplication?.processIdentifier }
        let task: Task<WindowCatalogReport, Never>
        if let pending = refreshTask { task = pending }
        else {
            let pending = Task { [catalog] in await catalog.snapshot() }
            refreshTask = pending
            task = pending
            refreshID = UUID()
            busy = true
        }
        let id = refreshID
        let report = await task.value
        guard id == refreshID else { return }
        refreshTask = nil
        busy = false
        guard !Task.isCancelled, appliedRefreshID != id else { return }
        appliedRefreshID = id
        let old = selection
        windows = report.windows
        if let pending = promotionsAwaitingScan, pending.refresh == id {
            for promotion in pending.windows { windows = SwitchableWindow.promoting(promotion.id, in: windows, at: promotion.time) }
        }
        promotionsAwaitingScan = nil
        // A cold opening has no cached target. Resolve it once from the fresh list; after that
        // moving over the HUD or closing another window cannot switch the captured application.
        if sessionFilter != nil, sessionPointerApplicationPID == nil {
            sessionPointerApplicationPID = WindowFiltering.applicationUnderPointer(windows, at: sessionPointerLocation)
        }
        // Thumbnails outlive a session so the next one opens with images already in place.
        let present = Set(report.windows.map(\.id))
        retainThumbnails(present)
        appliedLifecycle = report.lifecycle
        // Observation notifies on every write, even of an equal value; the open HUD reads these flags.
        if trusted != report.accessibilityGranted { trusted = report.accessibilityGranted }
        if partial != report.partial { partial = report.partial }
        if otherSpacesVisible != report.otherSpacesVisible { otherSpacesVisible = report.otherSpacesVisible }
        if spaceMetadataAvailable != report.spaceMetadataAvailable { spaceMetadataAvailable = report.spaceMetadataAvailable }
        if spaceMetadataPartial != report.spaceMetadataPartial { spaceMetadataPartial = report.spaceMetadataPartial }
        lastRefresh = Date()
        if sessionFilter == nil, foregroundPID == ProcessInfo.processInfo.processIdentifier || foregroundPID == nil {
            foregroundPID = windows.first?.processID
        }
        if sessionFilter == nil { selection = filtered.contains { $0.id == old } ? old : filtered.first?.id }
    }

    package func applicationBadge(for window: SwitchableWindow) -> DockApplicationBadge? {
        DockBadgeTarget(window).flatMap { applicationBadges[$0] }
    }

    @discardableResult func beginApplicationBadges() -> UUID {
        let id = UUID()
        badgeSessionID = id
        badgeWorkerID = nil
        if !applicationBadges.isEmpty { applicationBadges = [:] }
        return id
    }
    func stopApplicationBadges() {
        badgeSessionID = nil
        badgeWorkerID = nil
        if !applicationBadges.isEmpty { applicationBadges = [:] }
    }
    /// Only the visible HUD owns a polling worker. Never warms badges in the background or lets a
    /// late reply from a dismissed panel replace the next session's state.
    func runApplicationBadges(session id: UUID) async {
        guard badgeSessionID == id,badgeWorkerID == nil,!Task.isCancelled else { return }
        let worker = UUID()
        badgeWorkerID = worker
        defer { if badgeWorkerID == worker { badgeWorkerID = nil } }
        while badgeSessionID == id,!Task.isCancelled {
            let requested = Set(filtered.compactMap(DockBadgeTarget.init))
            let result = requested.isEmpty ? [:] : await badgeReader.badges(for: Array(requested))
            guard badgeSessionID == id,badgeWorkerID == worker,!Task.isCancelled else { return }
            let current = Set(filtered.compactMap(DockBadgeTarget.init))
            let next = result.filter { requested.contains($0.key) && current.contains($0.key) }
            if next != applicationBadges { applicationBadges = next }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }

    @discardableResult package func focus(id: String? = nil,cursorPolicy: SwitcherCursorPolicy? = nil) async -> Bool {
        guard let target = id ?? selected?.id,!Task.isCancelled else { return false }
        let generation = UUID()
        focusGeneration = generation
        let policy = cursorPolicy ?? SwitcherCursorPolicy.load(defaults)
        let origin = policy == .never ? nil : cursorFollower.captureOrigin()
        resumeOwner(of: target)
        do {
            try await catalog.focus(target)
            // Before the guards: the window is in front even when a newer request replaced this one.
            promoteFocused(target)
            guard !Task.isCancelled,focusGeneration == generation else { return false }
            failure = nil
            if policy != .never,let origin {
                for _ in 0..<8 {
                    let destination = await catalog.focusDestination(target)
                    guard !Task.isCancelled,focusGeneration == generation else { return false }
                    if let destination {
                        let outcome = cursorFollower.follow(destination,from: origin,policy: policy)
                        if outcome != .notReady { break }
                    }
                    try await Task.sleep(for: .milliseconds(25))
                }
            }
            return true
        } catch is CancellationError { return false } catch {
            guard !Task.isCancelled,focusGeneration == generation else { return false }
            failure = error.localizedDescription
            return false
        }
    }

    /// The cached list leads with the focused window, so a switch made before the next scan goes back to the
    /// window just left instead of following the order from before this one.
    private func promoteFocused(_ id: String) {
        let time = Date()
        windows = SwitchableWindow.promoting(id, in: windows, at: time)
        guard refreshTask != nil else { promotionsAwaitingScan = nil; return }
        let earlier = promotionsAwaitingScan.flatMap { $0.refresh == refreshID ? $0.windows : nil } ?? []
        promotionsAwaitingScan = (refreshID, earlier + [(id, time)])
    }

    private func resumeOwner(of id: String) {
        if let owner = windows.first(where: { $0.id == id })?.processID { resumeFrozen(owner) }
    }

    package func action(_ action: WindowAction, id: String? = nil) async {
        guard !actionBusy, let target = id ?? selected?.id else { return }
        cancelActionReconciliation()
        let reconciliation = actionReconciliationID
        actionBusy = true
        failure = nil
        defer { actionBusy = false }
        resumeOwner(of: target)
        do {
            try await catalog.perform(action, on: target)
            failure = nil
            // Give the app a moment to apply the change before re-reading its windows.
            try? await Task.sleep(for: .milliseconds(action == .quitApplication ? 400 : 150))
            await refresh()
            if action == .close, reconciliation == actionReconciliationID,
               windows.contains(where: { $0.id == target && !$0.windowAccessible }) {
                // A closing AppKit window can remain composited after it leaves AXWindows.
                // Re-read after that animation, without holding the action lock or replaying AX.
                actionReconciliationTask = Task { [weak self] in
                    guard let self else { return }
                    defer { if actionReconciliationID == reconciliation { actionReconciliationTask = nil } }
                    for delay in [200,400,800] {
                        try? await Task.sleep(for: .milliseconds(delay))
                        guard !Task.isCancelled, actionReconciliationID == reconciliation else { return }
                        await refresh()
                        if !windows.contains(where: { $0.id == target }) { return }
                    }
                }
            }
        } catch { failure = error.localizedDescription }
    }

    func cancelActionReconciliation() {
        actionReconciliationID = UUID()
        actionReconciliationTask?.cancel()
        actionReconciliationTask = nil
    }

    func cycle(backwards: Bool, by step: Int = 1) {
        let rows = filtered
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == selection } ?? (backwards ? 0 : -1)
        let boundedStep = step % rows.count
        let next = ((current + (backwards ? -boundedStep : boundedStep)) % rows.count + rows.count) % rows.count
        selection = rows[next].id
    }

    func moveRow(backwards: Bool, columns: Int) {
        selection = WindowSwitchSelection.applying([.row(backwards: backwards)],to: filtered,preserving: selection,columns: columns)
    }

    // MARK: Thumbnails

    func thumbnailVisibilityChanged(_ id: String, visible: Bool, sessionID: UUID? = nil) {
        guard sessionID == nil || sessionID == thumbnailGeneration else { return }
        if visible { visibleThumbnailIDs.insert(id); thumbnailAccessedAt[id] = Date() }
        else { visibleThumbnailIDs.remove(id) }
        requestThumbnails()
    }

    func requestThumbnails() {
        if let selection { thumbnailAccessedAt[selection] = Date() }
        thumbnailRequests?.yield(())
    }

    private func cacheThumbnail(_ image: WindowImage, of window: SwitchableWindow) {
        let id = window.id
        thumbnails[id] = NSImage(cgImage: image.cgImage, size: .zero)
        thumbnailRecords[id] = WindowThumbnailRecord(capturedAt: image.capturedAt, key: WindowThumbnailKey(window: window))
        thumbnailAccessedAt[id] = Date()
        thumbnailCosts[id] = image.cgImage.bytesPerRow * image.cgImage.height
        var cost = thumbnailCosts.values.reduce(0, +)
        // Visible cards and selection stay available even if the viewport itself exceeds the budget.
        let evictable = thumbnailCosts.keys.filter { !visibleThumbnailIDs.contains($0) && $0 != selection }
            .sorted { (thumbnailAccessedAt[$0] ?? .distantPast) < (thumbnailAccessedAt[$1] ?? .distantPast) }
        for candidate in evictable where cost > thumbnailCacheBudget {
            cost -= thumbnailCosts.removeValue(forKey: candidate) ?? 0
            thumbnails.removeValue(forKey: candidate)
            thumbnailRecords.removeValue(forKey: candidate)
            thumbnailAccessedAt.removeValue(forKey: candidate)
            thumbnailRequestedPixels.removeValue(forKey: candidate)
        }
    }

    private func needsThumbnail(_ window: SwitchableWindow, live: Bool) -> Bool {
        // Larger cards ask again even while a failed capture waits: the failure was at the smaller size.
        if needsLargerThumbnail(window.id) { return true }
        let key = WindowThumbnailKey(window: window)
        if let backoff = thumbnailFailures[window.id], !backoff.allowsAttempt(for: key, at: now()) { return false }
        return WindowThumbnailFreshness.needsCapture(thumbnailRecords[window.id], for: key, live: live,
                                                     sessionStartedAt: thumbnailSessionStartedAt, now: Date())
    }

    /// A card is filled once it shows the window as it is now (perhaps smaller than the card), or a capture was
    /// tried this session.
    private func isThumbnailFilled(_ window: SwitchableWindow) -> Bool {
        thumbnailAttemptedIDs.contains(window.id) || (thumbnails[window.id] != nil
            && WindowThumbnailFreshness.isCurrent(thumbnailRecords[window.id], for: WindowThumbnailKey(window: window)))
    }

    /// Captured, but last asked for at a smaller size than the cards now need.
    private func needsLargerThumbnail(_ id: String) -> Bool {
        guard thumbnailRecords[id] != nil, let requested = thumbnailRequestedPixels[id] else { return false }
        return requested.width < thumbnailPixels.width || requested.height < thumbnailPixels.height
    }

    /// The cards grew (a search narrowed the list): captures from now on use `maxPixels`, and windows captured at a
    /// smaller size are captured again. A smaller size changes nothing; the sharper images stay.
    func growThumbnails(to maxPixels: CGSize) {
        guard maxPixels.width > thumbnailPixels.width || maxPixels.height > thumbnailPixels.height else { return }
        thumbnailPixels = CGSize(width: max(maxPixels.width, thumbnailPixels.width), height: max(maxPixels.height, thumbnailPixels.height))
        requestThumbnails()
    }

    /// One serial worker owns capture batches. Selection/scroll events coalesce while a batch is in
    /// flight; they do not cancel and duplicate expensive ScreenCaptureKit requests. Captures themselves
    /// run at most four at a time. Live refreshes apply only to the current viewport and selection.
    package func runThumbnails(maxPixels: CGSize, live: Bool) async {
        guard permitsCapture() else { return }
        let generation = thumbnailGeneration
        let workerID = UUID()
        thumbnailWorkerID = workerID
        // Grow only: the cards may have grown between the caller reading the layout and this worker starting.
        thumbnailPixels = CGSize(width: max(maxPixels.width, thumbnailPixels.width), height: max(maxPixels.height, thumbnailPixels.height))
        let (requests, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        thumbnailRequests = continuation
        let ticker = Task {
            guard live else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(1100)) } catch { return }
                continuation.yield(())
            }
        }
        defer {
            ticker.cancel()
            continuation.finish()
            if thumbnailWorkerID == workerID { thumbnailRequests = nil; thumbnailWorkerID = nil }
        }
        continuation.yield(())
        for await _ in requests {
            guard !Task.isCancelled, generation == thumbnailGeneration else { break }
            guard permitsCapture() else {
                thumbnails = [:]
                thumbnailRecords = [:]
                thumbnailRequestedPixels = [:]
                thumbnailCosts = [:]
                thumbnailAccessedAt = [:]
                break
            }
            let demand = WindowThumbnailPlan.targets(filtered, selection: selection, visibleIDs: visibleThumbnailIDs, limit: .max)
            // A card waiting out a failed capture does not hold back the refresh of the others.
            let fillingNewCards = demand.contains { !isThumbnailFilled($0) && needsThumbnail($0, live: live) }
            let candidates = filtered.filter {
                needsThumbnail($0, live: live) && (!fillingNewCards || !isThumbnailFilled($0) || $0.id == selection)
            }.sorted {
                // Missing or changed cards must not starve behind a slow refresh of cards that show an image.
                let leftFilled = isThumbnailFilled($0), rightFilled = isThumbnailFilled($1)
                if leftFilled != rightFilled { return !leftFilled }
                return (thumbnailRecords[$0.id]?.capturedAt ?? .distantPast) < (thumbnailRecords[$1.id]?.capturedAt ?? .distantPast)
            }
            let targets = WindowThumbnailPlan.targets(candidates, selection: selection, visibleIDs: visibleThumbnailIDs)
            await withTaskGroup(of: (SwitchableWindow, CGSize, ContinuousClock.Instant, WindowImage?).self) { group in
                var iterator = targets.makeIterator()
                var scheduled = Set<String>()
                @MainActor func nextTarget() -> SwitchableWindow? {
                    let current = filtered
                    // A key press during a slow batch jumps ahead of the remaining work as soon
                    // as a capture slot frees, including a selection outside the original batch.
                    if let selected, selected.windowID != nil, !selected.minimized,
                       !scheduled.contains(selected.id), needsThumbnail(selected, live: live) {
                        scheduled.insert(selected.id)
                        return selected
                    }
                    while let candidate = iterator.next() {
                        if !scheduled.contains(candidate.id), current.contains(where: { $0.id == candidate.id }) {
                            scheduled.insert(candidate.id)
                            return candidate
                        }
                    }
                    return nil
                }
                // Four concurrent captures keep the first pass fast without flooding ScreenCaptureKit.
                @MainActor func capture(_ window: SwitchableWindow) {
                    // The current size, which may have grown since this batch began.
                    let pixels = thumbnailPixels, startedAt = now()
                    group.addTask { [previews] in (window, pixels, startedAt, try? await previews.image(for: window, maxPixels: pixels)) }
                }
                for _ in 0..<4 {
                    guard let window = nextTarget() else { break }
                    capture(window)
                }
                for await (window, pixels, startedAt, image) in group {
                    let id = window.id
                    // Refresh can remove a closed target while its ScreenCaptureKit reply is pending.
                    if generation == thumbnailGeneration, !Task.isCancelled, permitsCapture(),
                       windows.contains(where: { $0.id == id }) {
                        thumbnailAttemptedIDs.insert(id)
                        thumbnailRequestedPixels[id] = pixels
                        if let image {
                            cacheThumbnail(image, of: window)
                            thumbnailFailures[id] = nil
                            if unavailableThumbnails.contains(id) { unavailableThumbnails.remove(id) }
                        } else {
                            // The wait counts from when the failed capture started.
                            thumbnailFailures[id] = .failed(thumbnailFailures[id], key: WindowThumbnailKey(window: window), at: startedAt)
                            unavailableThumbnails.insert(id)
                        }
                    }
                    if !Task.isCancelled, generation == thumbnailGeneration, permitsCapture(), let window = nextTarget() {
                        capture(window)
                    }
                }
            }
            // More than one batch can fit on a large display. Drain uncaptured visible cards, cached cards still to be
            // refreshed this session, and cards captured before they grew, even in snapshot mode; a failed capture
            // waits out its backoff, then a new demand or the next live tick.
            if WindowThumbnailPlan.targets(filtered, selection: selection, visibleIDs: visibleThumbnailIDs, limit: .max)
                .contains(where: { (!thumbnailAttemptedIDs.contains($0.id) && needsThumbnail($0, live: live)) || needsLargerThumbnail($0.id) }) {
                continuation.yield(())
            }
        }
    }

    /// Full-size image for the in-place preview of the selected window. The caller cancels the previous call when
    /// the selection moves; within a burst of steps the capture waits for the selection to settle.
    func loadSelectedPreview(maxPixels: CGSize) async {
        guard permitsCapture(), let window = selected, window.windowID != nil, !window.minimized else {
            selectedPreview = nil
            return
        }
        let generation = thumbnailGeneration
        // Never keep another window's full-size image while the new capture is in flight.
        selectedPreview = nil
        if let thumbnail = thumbnails[window.id] { selectedPreview = (window.id, thumbnail) }
        let requestedAt = now(), previous = lastPreviewRequest
        lastPreviewRequest = requestedAt
        if let previous, requestedAt - previous < Self.previewSettleInterval {
            do { try await sleep(Self.previewSettleInterval) } catch { return }
            guard !Task.isCancelled, generation == thumbnailGeneration, selected?.id == window.id else { return }
        }
        let image = try? await previews.image(for: window, maxPixels: maxPixels)
        guard !Task.isCancelled, generation == thumbnailGeneration, selected?.id == window.id else { return }
        guard permitsCapture() else { selectedPreview = nil; return }
        guard let image else { return }
        selectedPreview = (window.id, NSImage(cgImage: image.cgImage, size: .zero))
    }

    /// Stops in-flight captures; cached images, what they show and the size they were asked for stay for the next
    /// session.
    package func clearThumbnails() {
        thumbnailRequests?.finish()
        thumbnailRequests = nil
        thumbnailWorkerID = nil
        thumbnailGeneration = UUID()
        thumbnailSessionStartedAt = Date()
        let changedAt = now()
        if let last = lastThumbnailSessionChange, changedAt - last >= WindowThumbnailBackoff.resetGap { thumbnailFailures = [:] }
        lastThumbnailSessionChange = changedAt
        visibleThumbnailIDs = []
        thumbnailPixels = .zero
        thumbnailAttemptedIDs = []
        // A window still waiting out a failed capture keeps showing that its image is unavailable.
        unavailableThumbnails.formIntersection(thumbnailFailures.keys)
        selectedPreview = nil
        lastPreviewRequest = nil
        if !permitsCapture() {
            thumbnails = [:]; thumbnailRecords = [:]; thumbnailRequestedPixels = [:]; thumbnailCosts = [:]; thumbnailAccessedAt = [:]
            thumbnailFailures = [:]; unavailableThumbnails = []
        }
    }

    package func capturePreview() async {
        guard !previewBusy, let selected, selected.windowID != nil else { return }
        previewBusy = true
        preview = nil
        previewMessage = nil
        let id = selected.id
        let generation = thumbnailGeneration
        defer { previewBusy = false }
        do {
            let image = try await previews.image(for: selected, maxPixels: CGSize(width: 840, height: 520))
            guard !Task.isCancelled, generation == thumbnailGeneration, self.selected?.id == id else { return }
            guard permitsCapture() else { previewMessage = WindowPreviewError.permissionRequired.localizedDescription; return }
            preview = NSImage(cgImage: image.cgImage, size: .zero)
        } catch {
            guard !Task.isCancelled, generation == thumbnailGeneration, self.selected?.id == id else { return }
            previewMessage = error.localizedDescription
        }
    }

    package func excludeSelected() {
        guard let path = selected?.applicationURL?.path else { return }
        let loaded = SwitcherExceptionStore.load(defaults)
        guard loaded.error == nil else { failure = loaded.error; return }
        var rules = loaded.rules
        if !rules.contains(where: { $0.enabled && $0.target == .applicationPath && $0.value == path && $0.visibility == .alwaysHide }) {
            rules.append(.init(target: .applicationPath, value: path, visibility: .alwaysHide))
        }
        guard SwitcherExceptionStore.save(rules, defaults) else {
            failure = String(localized: "İstisna kaydedilemedi. Kural sayısını ve uygulama hedefini kontrol et.")
            return
        }
        reloadExceptions()
        selection = nil
    }
}
