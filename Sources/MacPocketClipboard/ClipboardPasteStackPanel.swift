import AppKit
import MacPocketCore
import MacPocketShared
import MacPocketUI
import SwiftUI

extension ClipboardService {
    /// The paste stack shortcut: starts a stack, pastes its next item while any is left, otherwise ends it.
    func pasteStackShortcutPressed() {
        switch ClipboardPasteStack.shortcutStep(pasteStack) {
        case .start: startPasteStack()
        case .pasteNext: pasteNextFromStack()
        case .end: endPasteStack()
        }
    }

    /// Copies from now on are collected in order; only while history is recording.
    package func startPasteStack() {
        guard moduleRunning, settings.enabled else { return }
        pasteStack = ClipboardPasteStack()
    }

    /// Pastes (or, with "paste into the app in front" off, copies) the next item; after the last one the stack ends.
    /// A paste that did not happen leaves its item next in line.
    func pasteNextFromStack() {
        guard !stackPasteInFlight, var stack = pasteStack else { return }
        let next = stack.takeNext { id in history.items.contains { $0.id == id } }
        pasteStack = stack
        guard let id = next, let item = history.items.first(where: { $0.id == id }) else {
            endPasteStack()
            return
        }
        stackPasteInFlight = true
        paste(item, finished: { [weak self] pasted in
            guard let self else { return }
            self.stackPasteInFlight = false
            guard self.pasteStack != nil else { return }
            if !pasted { self.pasteStack?.returnLast() }
            if self.pasteStack?.nextPosition == nil { self.endPasteStack() }
        })
    }

    package func endPasteStack() {
        pasteStack = nil
    }
}

/// The floating "2 of 5" counter of a running paste stack, near the bottom of the screen under the pointer. It
/// never takes focus, so its buttons act on the app being pasted into.
@MainActor
final class ClipboardPasteStackPanel {
    private weak var service: ClipboardService?
    private var panel: NSPanel?
    private static let size = NSSize(width: 340, height: 64)
    private static let bottomInset: CGFloat = 24

    init(service: ClipboardService) {
        self.service = service
    }

    func update(_ stack: ClipboardPasteStack?) {
        guard let stack, let service else {
            panel?.orderOut(nil)
            panel = nil
            return
        }
        let panel = self.panel ?? Self.makePanel()
        let isNew = self.panel == nil
        self.panel = panel
        panel.contentView = NSHostingView(rootView: ClipboardPasteStackCounter(stack: stack, pasteNext: { service.pasteNextFromStack() },
                                                                               end: { service.endPasteStack() }))
        guard isNew else { return }
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            panel.setFrame(NSRect(x: visible.midX - Self.size.width / 2, y: visible.minY + Self.bottomInset,
                                  width: Self.size.width, height: Self.size.height), display: true)
        }
        panel.orderFrontRegardless()
    }

    private static func makePanel() -> NSPanel {
        let panel = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        return panel
    }
}

struct ClipboardPasteStackCounter: View {
    let stack: ClipboardPasteStack
    let pasteNext: () -> Void
    let end: () -> Void

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            Image(systemName: "square.stack.3d.down.right").font(.title3).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Yapıştırma yığını").font(.callout.weight(.semibold))
                Text(progress).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 0)
            // Plain on the glass capsule: a glass button here would be glass on glass.
            Button("Yapıştır", action: pasteNext)
                .buttonStyle(.borderless)
                .font(.callout.weight(.semibold))
                // The panel is never key, so a plain borderless title would always look inactive.
                .foregroundStyle(stack.nextPosition == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
                .disabled(stack.nextPosition == nil)
                .help("Sıradaki öğeyi öndeki uygulamaya yapıştır")
            Button(action: end) {
                Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Yığını bitir")
            .accessibilityLabel("Yığını bitir")
        }
        .padding(.horizontal, PocketSpacing.l)
        .frame(height: 50)
        .adaptiveGlass(.regular, in: .capsule)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var progress: String {
        guard let next = stack.nextPosition else { return String(localized: "Kopyaladıkların sırayla eklenir") }
        return String(localized: "Sıradaki \(next) / \(stack.total)")
    }
}
