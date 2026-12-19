import AppKit
import MacPocketCore
import MacPocketUI

/// What an open session shows: the screen and panel size, thumbnails, app badges and the selected window's preview.
extension WindowSwitcherHotkeyController {
    static func displayID(_ screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// Search or refresh can filter out the selected window; keep a valid selection so ↩ always has a target.
    func listChanged() {
        relayout()
        guard sessionID != nil else { return }
        hoverAnchor = pointerLocation()
        let visible = model.filtered
        if !visible.contains(where: { $0.id == model.selection }) { model.selection = visible.first?.id }
        model.requestThumbnails()
    }

    func screenForSession() -> NSScreen? {
        let screens = NSScreen.screens
        let descriptors = screens.compactMap { screen in Self.displayID(screen).map { ($0, screen.frame) } }
        var activeFrame: CGRect?
        if presentation.screen == .activeWindow, let pid = previousApplication?.processIdentifier {
            let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
            for row in rows {
                guard row[kCGWindowOwnerPID as String] as? Int32 == pid, row[kCGWindowLayer as String] as? Int == 0,
                      let bounds = row[kCGWindowBounds as String] as? [String: Any], let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                      frame.width > 40, frame.height > 40 else { continue }
                activeFrame = Self.cocoaRect(frame)
                break
            }
        }
        let id = presentation.screen.displayID(screens: descriptors, pointer: pointerLocation(),
            activeWindowFrame: activeFrame, primaryDisplayID: CGMainDisplayID())
        return screens.first { Self.displayID($0) == id } ?? screens.first
    }

    func relayout(force: Bool = false) {
        guard force || sessionID != nil else { return }
        let area = (sessionScreen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let next = SwitcherLayout.compute(count: max(1, model.filtered.count), style: style, available: area.size,
                                          autoSize: autoSize, scale: sizeScale)
        if next != layout { layout = next }
        presenter.place(size: next.panelSize, centeredIn: area)
        // Cards that grow (a search narrows the list) need sharper images than the worker started with.
        if thumbnailTask != nil, style == .thumbnails { model.growThumbnails(to: thumbnailPixels(for: next)) }
    }

    func startApplicationBadges() {
        badgeTask?.cancel()
        badgeTask = nil
        model.stopApplicationBadges()
        guard sessionID != nil,presenter.isVisible,presentation.showBadges else { return }
        let epoch = model.beginApplicationBadges()
        badgeTask = Task { [weak self] in await self?.model.runApplicationBadges(session: epoch) }
    }

    func startThumbnails() {
        thumbnailTask?.cancel()
        guard style == .thumbnails else { return }
        let size = thumbnailPixels(for: layout)
        let live = liveThumbnails
        thumbnailTask = Task { [weak self] in await self?.model.runThumbnails(maxPixels: size, live: live) }
    }

    private func thumbnailPixels(for layout: SwitcherLayout) -> CGSize {
        let scale = sessionScreen?.backingScaleFactor ?? 2
        return CGSize(width: layout.itemSize.width * scale, height: layout.itemSize.height * scale)
    }

    func selectionChanged() {
        guard sessionID != nil else { return }
        model.requestThumbnails()
        if let window = model.selected, NSWorkspace.shared.isVoiceOverEnabled {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: "\(window.application), \(window.title)", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        updatePreview()
    }

    /// Shows the selected window at its real position and size behind the switcher.
    func updatePreview() {
        previewTask?.cancel()
        // Hide the old target immediately, including while the new target's capture is pending.
        presenter.hidePreview()
        guard sessionID != nil, previewSelectedEnabled, let window = model.selected, let frame = window.frame, !window.minimized else {
            presenter.hidePreview()
            return
        }
        let screenFrame = (NSScreen.screens.first { $0.frame.intersects(Self.cocoaRect(frame)) } ?? NSScreen.main)
        let scale = screenFrame?.backingScaleFactor ?? 2
        previewTask = Task { [weak self] in
            guard let self else { return }
            await model.loadSelectedPreview(maxPixels: CGSize(width: frame.width * scale, height: frame.height * scale))
            guard !Task.isCancelled, sessionID != nil, let preview = model.selectedPreview, preview.id == window.id else {
                if !Task.isCancelled { presenter.hidePreview() }
                return
            }
            let duration = SwitcherMotionPlan(presentation: presentation, reduceMotion: PocketReduceMotion.isEnabled).preview
            presenter.showPreview(preview.image, at: Self.cocoaRect(frame), animationDuration: duration)
        }
    }

    /// CoreGraphics (top-left origin) → AppKit (bottom-left origin) global coordinates.
    static func cocoaRect(_ rect: CGRect) -> NSRect {
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? rect.maxY
        return NSRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func coreGraphicsPoint(_ point: NSPoint) -> CGPoint {
        CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
    }
}
