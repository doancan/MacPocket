import AppKit
import MacPocketShared
import MacPocketUI
import SwiftUI

/// Quick copy's confirmation: the capture shown briefly in the corner where the preview card would open, with no
/// actions, then closed by itself. Clicks pass through it to the windows below. A new capture replaces it.
@MainActor
final class ScreenshotThumbnail {
    /// How long the picture stays before it closes.
    static let visibleDuration: Duration = .seconds(2)
    private static let edgeMargin: CGFloat = 16
    private static let slideDistance: CGFloat = 40

    private var panel: ThumbnailPanel?
    private var closeTask: Task<Void, Never>?

    func show(_ capture: ScreenshotCapture) {
        close(animated: false)
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main else { return }
        let image = NSImage(cgImage: capture.image, size: NSSize(width: CGFloat(capture.image.width) / capture.scale,
                                                                height: CGFloat(capture.image.height) / capture.scale))
        let imageSize = ScreenshotThumbnailView.imageSize(for: image.size)
        let size = ScreenshotThumbnailView.size(forImage: imageSize)
        let frame = NSRect(x: screen.visibleFrame.minX + Self.edgeMargin, y: screen.visibleFrame.minY + Self.edgeMargin,
                           width: size.width, height: size.height)
        let panel = ThumbnailPanel(contentRect: frame)
        panel.contentView = NSHostingView(rootView: ScreenshotThumbnailView(image: image, imageSize: imageSize))
        self.panel = panel
        present(panel, at: frame)
        announce()
        closeTask = Task { [weak self] in
            try? await Task.sleep(for: Self.visibleDuration)
            guard !Task.isCancelled else { return }
            self?.close(animated: true)
        }
    }

    func close(animated: Bool = false) {
        closeTask?.cancel()
        closeTask = nil
        guard let panel else { return }
        self.panel = nil
        guard animated else { panel.orderOut(nil); panel.contentView = nil; return }
        let reduceMotion = PocketReduceMotion.isEnabled
        let target = panel.frame.offsetBy(dx: reduceMotion ? 0 : -Self.slideDistance, dy: 0)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            panel.animator().alphaValue = 0
            if !reduceMotion { panel.animator().setFrame(target, display: true) }
        }, completionHandler: { MainActor.assumeIsolated { panel.orderOut(nil); panel.contentView = nil } })
    }

    /// Slides in from the screen edge it sits against, and leaves the same way; with Reduce Motion it only fades.
    private func present(_ panel: ThumbnailPanel, at frame: NSRect) {
        let reduceMotion = PocketReduceMotion.isEnabled
        panel.alphaValue = 0
        panel.setFrame(frame.offsetBy(dx: reduceMotion ? 0 : -Self.slideDistance, dy: 0), display: false)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().alphaValue = 1
            if !reduceMotion { panel.animator().setFrame(frame, display: true) }
        }
    }

    /// The picture closes before VoiceOver could reach it, so the copy is announced instead.
    private func announce() {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: String(localized: "Panoya kopyalandı"),
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

}

private final class ThumbnailPanel: OverlayPanel, ScreenshotChrome {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
    }
}

/// The picture above a "Copied to clipboard" line, on the same glass as the preview card.
package struct ScreenshotThumbnailView: View {
    /// The largest picture; the panel follows the capture's shape inside it.
    static let maximumImageSize = CGSize(width: 200, height: 124)
    /// Narrower pictures are centred on this width so the label below them fits.
    static let minimumWidth: CGFloat = 148
    private static let inset: CGFloat = 6
    private static let labelHeight: CGFloat = 22

    let image: NSImage
    let imageSize: CGSize

    /// The capture (in points) fitted into `maximumImageSize`, keeping its shape.
    package static func imageSize(for size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return maximumImageSize }
        let scale = min(maximumImageSize.width / size.width, maximumImageSize.height / size.height, 1)
        return CGSize(width: max(minimumWidth, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }

    /// The whole panel around a picture of `imageSize`.
    package static func size(forImage imageSize: CGSize) -> CGSize {
        CGSize(width: imageSize.width + inset * 2, height: imageSize.height + inset * 2 + labelHeight)
    }

    package init(image: NSImage, imageSize: CGSize) {
        self.image = image
        self.imageSize = imageSize
    }

    /// The picture's corners follow the glass card's, inset by its padding.
    private var pictureShape: ConcentricRectangle { ConcentricRectangle(corners: .concentric(minimum: .fixed(8)), isUniform: true) }

    package var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: imageSize.width, height: imageSize.height)
                .background(.quaternary)
                .clipShape(pictureShape)
            Label("Panoya kopyalandı", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .symbolRenderingMode(.multicolor)
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding([.horizontal, .top], Self.inset)
        .containerShape(.rect(cornerRadius: LiquidGlass.compactRadius))
        .adaptiveGlass(.regular, in: .rect(cornerRadius: LiquidGlass.compactRadius))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Panoya kopyalandı")
    }
}
