import AppKit
import MacPocketShared
import MacPocketUI
import SwiftUI

/// The small countdown shown while a delayed capture waits, low on the screen under the pointer. It never takes
/// the focus, so the menu or hover state being prepared stays open, and it is left out of the capture. A click on it
/// or Esc cancels.
@MainActor
final class ScreenshotCountdownHUD {
    private static let bottomMargin: CGFloat = 48

    private var panel: CountdownPanel?
    private var ticker: Task<Bool, Never>?
    private var keyMonitors: [Any] = []
    private let model = ScreenshotCountdownModel()
    var isRunning: Bool { ticker != nil }

    /// True when the countdown ran out; false when it was cancelled (by the person or by the capture being cancelled).
    func run(seconds: Int) async -> Bool {
        guard ticker == nil else { return false }
        model.cancel = { [weak self] in self?.cancel() }
        let panel = CountdownPanel(model: model)
        self.panel = panel
        model.remaining = seconds
        model.escapeCancels = ScreenshotCountdown.escapeCancels(appIsActive: NSApp?.isActive ?? false,
                                                                listensToOtherApps: CGPreflightListenEventAccess())
        place(panel)
        panel.orderFrontRegardless()
        watchForEscape()
        let ticker = Task { @MainActor [weak self] in
            await ScreenshotCountdown.run(seconds: seconds) { remaining in
                self?.model.remaining = remaining
                if ScreenshotCountdown.announces(remaining: remaining, of: seconds) { self?.announce(remaining, first: remaining == seconds) }
            }
        }
        self.ticker = ticker
        let completed = await withTaskCancellationHandler { await ticker.value } onCancel: { ticker.cancel() }
        close()
        // Lets the panel leave the screen before anything captures it.
        try? await Task.sleep(for: .milliseconds(50))
        return completed
    }

    func cancel() { ticker?.cancel() }

    private func close() {
        ticker = nil
        keyMonitors.forEach(NSEvent.removeMonitor)
        keyMonitors = []
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    private func place(_ panel: CountdownPanel) {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + Self.bottomMargin))
    }

    /// The global monitor only hears keys when macOS allows it (Input Monitoring); the local one covers MacPocket
    /// being in front. Without either, the click or the shortcut pressed again cancels.
    private func watchForEscape() {
        let escape: (NSEvent) -> Void = { [weak self] event in
            guard event.keyCode == 53 else { return }
            MainActor.assumeIsolated { self?.cancel() }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: escape) { keyMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { escape($0); return $0 }) { keyMonitors.append(local) }
    }

    /// VoiceOver cannot reach a panel that never takes the focus, so the start and the last seconds are announced.
    private func announce(_ remaining: Int, first: Bool) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        let text = first ? ScreenshotCountdownView.spokenText(remaining: remaining) : String(remaining)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

@MainActor
final class ScreenshotCountdownModel: ObservableObject {
    @Published var remaining = 0
    @Published var escapeCancels = false
    var cancel: () -> Void = {}
}

private final class CountdownPanel: OverlayPanel, ScreenshotChrome {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    @MainActor
    init(model: ScreenshotCountdownModel) {
        let hosting = NSHostingView(rootView: ScreenshotCountdownView(model: model))
        super.init(contentRect: NSRect(origin: .zero, size: hosting.fittingSize), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        contentView = hosting
    }
}

struct ScreenshotCountdownView: View {
    @ObservedObject var model: ScreenshotCountdownModel
    @PocketReduceMotion private var reduceMotion

    static func spokenText(remaining: Int) -> String {
        String(localized: "Çekim \(remaining) saniye sonra. İptal etmek için tıkla.")
    }

    var body: some View {
        Button { model.cancel() } label: {
            HStack(spacing: 8) {
                Text("Çekim \(model.remaining) sn sonra")
                    .font(.body.weight(.medium))
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .adaptiveGlass(.regular, in: .capsule)
        .animation(reduceMotion ? nil : .default, value: model.remaining)
        .padding(12)
        .help(model.escapeCancels ? Text("İptal etmek için tıkla ya da Esc’e bas") : Text("İptal etmek için tıkla"))
        .accessibilityLabel(Self.spokenText(remaining: model.remaining))
    }
}
