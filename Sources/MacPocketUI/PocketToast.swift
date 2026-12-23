import AppKit
import MacPocketShared
import SwiftUI

/// A short glass message near the top of the screen (functional layer over any app), or of `window` when the
/// message is about something in it. With an `action` (for example Undo) the message takes clicks and stays longer.
@MainActor
package enum PocketToast {
    package struct Action {
        let title: String
        let perform: @MainActor () -> Void

        package init(title: String, perform: @escaping @MainActor () -> Void) {
            self.title = title
            self.perform = perform
        }
    }

    /// Its own type, so a screenshot can tell it apart from the windows it takes.
    package final class Panel: OverlayPanel {}

    /// Names one shown message, so whoever showed it can take back that one and no other.
    package struct ID: Equatable { fileprivate let number: Int }

    private static var panel: NSPanel?
    private static var latest = ID(number: 0)
    private static var hideTask: Task<Void, Never>?
    private static let size = NSSize(width: 460, height: 64)
    /// Long enough to read the message and reach its button.
    private static let actionDuration: Duration = .seconds(5)
    private static let topInset: CGFloat = 24
    private static let minimumHeight: CGFloat = 48

    @discardableResult
    package static func show(_ text: String, symbol: String, duration: Duration = .seconds(1.8), over window: NSWindow? = nil, action: Action? = nil) -> ID {
        latest = ID(number: latest.number + 1)
        let panel = self.panel ?? {
            let created = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            created.isOpaque = false
            created.backgroundColor = .clear
            created.level = .statusBar
            created.becomesKeyOnlyIfNeeded = true
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            return created
        }()
        self.panel = panel
        panel.ignoresMouseEvents = action == nil
        let capsule = Capsule(text: text, symbol: symbol, action: action.map { action in
            Action(title: action.title) {
                panel.orderOut(nil)
                action.perform()
            }
        })
        panel.contentView = NSHostingView(rootView: capsule.frame(maxWidth: .infinity, maxHeight: .infinity))
        // A message that takes clicks is only as large as its capsule, so it never swallows clicks around it.
        let panelSize = action == nil ? size : capsuleSize(capsule)
        if let frame = frame(over: window, size: panelSize) { panel.setFrame(frame, display: true) }
        panel.orderFrontRegardless()
        hideTask?.cancel()
        let shown = action == nil ? duration : max(duration, actionDuration)
        hideTask = Task {
            try? await Task.sleep(for: shown)
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
        return latest
    }

    /// The room a capsule needs, no wider than the messages without a button.
    package static func capsuleSize(_ capsule: Capsule) -> NSSize {
        let fitting = NSHostingController(rootView: capsule).sizeThatFits(in: NSSize(width: size.width, height: .greatestFiniteMagnitude))
        return NSSize(width: min(fitting.width.rounded(.up), size.width), height: max(fitting.height.rounded(.up), minimumHeight))
    }

    /// Hides the message early; does nothing when another one has replaced it.
    package static func dismiss(_ id: ID) {
        guard id == latest else { return }
        hideTask?.cancel()
        panel?.orderOut(nil)
    }

    /// Centred under the window's toolbar when there is a visible window, else at the top of the screen under the pointer.
    private static func frame(over window: NSWindow?, size: NSSize) -> NSRect? {
        if let window, window.isVisible {
            let contentTop = window.frame.minY + window.contentLayoutRect.maxY
            return NSRect(x: window.frame.midX - size.width / 2, y: contentTop - size.height - topInset, width: size.width, height: size.height)
        }
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main else { return nil }
        return NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height - topInset,
                      width: size.width, height: size.height)
    }

    package struct Capsule: View {
        let text: String
        let symbol: String
        let action: Action?

        package init(text: String, symbol: String, action: Action?) {
            self.text = text
            self.symbol = symbol
            self.action = action
        }

        package var body: some View {
            HStack(spacing: PocketSpacing.s) {
                Image(systemName: symbol).font(.title3).accessibilityHidden(true)
                // A button leaves the text less width, so it may take another line.
                Text(verbatim: text).font(.callout.weight(.semibold)).lineLimit(action == nil ? 2 : 4)
                if let action {
                    Button(action.title, action: action.perform)
                        .buttonStyle(.pocketSecondary).controlSize(.small)
                }
            }
            .padding(.horizontal, PocketSpacing.l)
            .padding(.vertical, action == nil ? 0 : PocketSpacing.s)
            .frame(minHeight: PocketToast.minimumHeight)
            .modifier(ToastSurface())
        }
    }

    private struct ToastSurface: ViewModifier {
        @ViewBuilder
        func body(content: Content) -> some View {
            content.adaptiveGlass(.regular, in: .capsule)
        }
    }
}
