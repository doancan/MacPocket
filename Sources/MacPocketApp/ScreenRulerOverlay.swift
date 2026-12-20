import AppKit
import MacPocketCore
import MacPocketScreenshot
import MacPocketShared
import MacPocketUI

/// Covers every screen with its frozen picture and measures on it: hovering shows how far the surface under the
/// pointer reaches left, right, up and down; dragging measures an area. ⌘C copies the size in points, Esc closes.
@MainActor
final class ScreenRulerOverlay {
    private var panels: [RulerPanel] = []
    private var onClose: (() -> Void)?

    init(screens: [FrozenScreen]) {
        panels = screens.map { screen in
            let panel = RulerPanel(screen: screen)
            panel.rulerView.owner = self
            return panel
        }
    }

    func begin(onClose: @escaping () -> Void) {
        self.onClose = onClose
        NSApp.activateUnlessHidden()
        let pointer = NSEvent.mouseLocation
        panels.forEach { $0.orderFrontRegardless() }
        (panels.first { NSMouseInRect(pointer, $0.frame, false) } ?? panels.first)?.makeKey()
        NSCursor.crosshair.push()
    }

    func pointerMoved() { panels.forEach { $0.rulerView.needsDisplay = true } }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        PocketToast.show(String(localized: "Panoya kopyalandı: \(text)"), symbol: "ruler")
    }

    func close() {
        guard let onClose else { return }
        self.onClose = nil
        NSCursor.pop()
        panels.forEach { $0.orderOut(nil) }
        panels = []
        onClose()
    }
}

private final class RulerPanel: OverlayPanel, ScreenshotChrome {
    let rulerView: RulerView

    init(screen: FrozenScreen) {
        rulerView = RulerView(screen: screen)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        contentView = rulerView
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
}

final class RulerView: NSView {
    weak var owner: ScreenRulerOverlay?
    private let screen: FrozenScreen
    private lazy var picture = NSImage(cgImage: screen.image, size: screen.frame.size)
    private var dragStart: NSPoint?
    private var dragCurrent: NSPoint?
    /// The last dragged area, kept on screen until the next drag.
    private var measured: NSRect?
    /// The row and column through the pointer, read again only when the pointer reaches another pixel.
    private var row: (y: Int, pixels: [UInt32])?
    private var column: (x: Int, pixels: [UInt32])?
    /// What ⌘C copies: the dragged area, else the gaps around the pointer.
    private(set) var copyText: String?
    #if DEBUG
    /// Lets a render test place the pointer and a dragged area without moving the real pointer.
    var pointerForTesting: NSPoint?
    func measureForTesting(_ rect: NSRect) { measured = rect }
    #endif

    private static let lineColor = NSColor.systemPink
    private static let tickLength: CGFloat = 6

    init(screen: FrozenScreen) {
        self.screen = screen
        super.init(frame: NSRect(origin: .zero, size: screen.frame.size))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self))
        window?.makeFirstResponder(self)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    // MARK: Events

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { owner?.close(); return } // Esc
        super.keyDown(with: event)
    }

    /// ⌘C arrives as a key equivalent, before the main menu's Copy item can take it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              event.charactersIgnoringModifiers == "c" else { return super.performKeyEquivalent(with: event) }
        if let copyText { owner?.copy(copyText) }
        return true
    }

    override func mouseMoved(with event: NSEvent) { owner?.pointerMoved() }
    override func mouseEntered(with event: NSEvent) { window?.makeKey(); owner?.pointerMoved() }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        dragStart = point
        dragCurrent = point
        measured = nil
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragStart != nil else { return }
        dragCurrent = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = dragStart, let end = dragCurrent else { return }
        dragStart = nil
        dragCurrent = nil
        let rect = ScreenshotGeometry.rect(from: start, to: end)
        // A click without a drag measures nothing; the gaps around the pointer stay.
        measured = rect.width >= 1 || rect.height >= 1 ? rect : nil
        needsDisplay = true
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        picture.draw(in: bounds)
        var pointer = window.map { $0.convertPoint(fromScreen: NSEvent.mouseLocation) } ?? .zero
        #if DEBUG
        if let pointerForTesting { pointer = pointerForTesting }
        #endif
        copyText = nil
        if let start = dragStart, let current = dragCurrent {
            drawArea(ScreenshotGeometry.rect(from: start, to: current))
        } else if let measured {
            drawArea(measured)
        }
        if bounds.contains(pointer), dragStart == nil { drawGaps(at: pointer) }
        drawHint()
    }

    private func pixels(_ length: CGFloat) -> Int { Int((length * screen.scale).rounded()) }

    private func drawArea(_ rect: NSRect) {
        Self.lineColor.withAlphaComponent(0.15).setFill()
        rect.fill()
        Self.lineColor.setStroke()
        let border = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
        let width = pixels(rect.width), height = pixels(rect.height)
        copyText = ScreenRuler.copyText(widthPixels: width, heightPixels: height, scale: screen.scale)
        drawLabel(ScreenRuler.label(widthPixels: width, heightPixels: height, scale: screen.scale), near: NSPoint(x: rect.maxX, y: rect.minY))
    }

    /// Lines from the pointer to the nearest edge in each direction, with the spans they make.
    private func drawGaps(at point: NSPoint) {
        let pixelX = Int(point.x * screen.scale), pixelY = Int((bounds.height - point.y) * screen.scale)
        let horizontal = ScreenRuler.run(in: rowPixels(at: pixelY), at: pixelX)
        let vertical = ScreenRuler.run(in: columnPixels(at: pixelX), at: pixelY)
        guard horizontal.length > 0, vertical.length > 0 else { return }
        let scale = screen.scale
        let left = CGFloat(pixelX - horizontal.before) / scale, right = CGFloat(pixelX + horizontal.after + 1) / scale
        let top = bounds.height - CGFloat(pixelY - vertical.before) / scale
        let bottom = bounds.height - CGFloat(pixelY + vertical.after + 1) / scale
        let path = NSBezierPath()
        path.lineWidth = 1
        let y = point.y.rounded(.down) + 0.5, x = point.x.rounded(.down) + 0.5
        path.move(to: NSPoint(x: left, y: y))
        path.line(to: NSPoint(x: right, y: y))
        path.move(to: NSPoint(x: x, y: bottom))
        path.line(to: NSPoint(x: x, y: top))
        for end in [left, right] {
            path.move(to: NSPoint(x: end, y: y - Self.tickLength / 2))
            path.line(to: NSPoint(x: end, y: y + Self.tickLength / 2))
        }
        for end in [bottom, top] {
            path.move(to: NSPoint(x: x - Self.tickLength / 2, y: end))
            path.line(to: NSPoint(x: x + Self.tickLength / 2, y: end))
        }
        Self.lineColor.setStroke()
        path.stroke()
        if copyText == nil {
            copyText = ScreenRuler.copyText(widthPixels: horizontal.length, heightPixels: vertical.length, scale: scale)
        }
        drawLabel(ScreenRuler.label(widthPixels: horizontal.length, heightPixels: vertical.length, scale: scale), near: point)
    }

    private func rowPixels(at y: Int) -> [UInt32] {
        if let row, row.y == y { return row.pixels }
        let pixels = Self.readPixels(screen.image, CGRect(x: 0, y: y, width: screen.image.width, height: 1))
        row = (y, pixels)
        return pixels
    }

    private func columnPixels(at x: Int) -> [UInt32] {
        if let column, column.x == x { return column.pixels }
        let pixels = Self.readPixels(screen.image, CGRect(x: x, y: 0, width: 1, height: screen.image.height))
        column = (x, pixels)
        return pixels
    }

    /// One line of the frozen image as packed 8-bit RGBA pixels; empty when the line lies outside it.
    private static func readPixels(_ image: CGImage, _ line: CGRect) -> [UInt32] {
        guard let crop = image.cropping(to: line), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        let width = crop.width, height = crop.height
        var pixels = [UInt32](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : []
    }

    private func drawHint() {
        let text = String(localized: "Sürükle: alanı ölç    ⌘C: boyutu kopyala    Esc: kapat")
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium),
                                                         .foregroundColor: NSColor.white]
        let string = NSAttributedString(string: text, attributes: attributes)
        let size = string.size()
        let box = NSRect(x: (bounds.width - size.width) / 2 - 10, y: 24, width: size.width + 20, height: size.height + 10)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
        string.draw(at: NSPoint(x: box.minX + 10, y: box.minY + 5))
    }

    private func drawLabel(_ text: String, near point: NSPoint) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let size = string.size()
        var box = NSRect(x: point.x + 10, y: point.y - size.height - 16, width: size.width + 12, height: size.height + 6)
        box.origin.x = min(max(4, box.origin.x), bounds.width - box.width - 4)
        box.origin.y = min(max(4, box.origin.y), bounds.height - box.height - 4)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
        string.draw(at: NSPoint(x: box.minX + 6, y: box.minY + 3))
    }
}
