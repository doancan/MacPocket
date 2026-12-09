import AppKit
import MacPocketCore
import MacPocketShared
import SwiftUI

private final class DockPreviewWindow: OverlayPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class DockPreviewHost<Content: View>: NSHostingView<Content> {
    override var acceptsFirstResponder: Bool { true }
}

/// Owns the borderless panel and the event plumbing that exists only while it is on screen: the key monitor,
/// the middle-click monitor, menu tracking and key-focus observers. `close()` removes every one of them.
@MainActor
final class DockPreviewPanelController {
    private unowned let service: DockPreviewService
    private(set) var window: NSWindow?
    private var keyMonitor: Any?
    private var middleClickMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var middleClick = DockPreviewMiddleClick()
    /// Card frames in the hosting view's top-left coordinates, reported by the cards, and the visible grid area.
    var cardFrames: [String: CGRect] = [:]
    var gridViewport: CGRect = .zero
    var frame: CGRect? { window?.frame }
    var isVisible: Bool { window?.isVisible == true }
    init(service: DockPreviewService) { self.service = service }

    func show(focus: Bool) {
        let panel = window ?? makeWindow()
        if panel.contentView == nil {
            let host = DockPreviewHost(rootView: DockPreviewPanelView(service: service, controller: self).pocketAppearanceRoot())
            panel.contentView = host
            panel.initialFirstResponder = host
        }
        installMonitors(for: panel)
        if focus { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
        panel.makeFirstResponder(panel.contentView)
    }

    func place(_ frame: CGRect) {
        guard let window, window.frame != frame else { return }
        window.setFrame(frame, display: true)
    }

    private func makeWindow() -> NSWindow {
        let panel = DockPreviewWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.title = String(localized: "Dock Önizlemeleri")
        panel.setFrame(service.layout.frame, display: false)
        window = panel
        return panel
    }

    private func installMonitors(for panel: NSWindow) {
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let consumed = MainActor.assumeIsolated { self?.handleKey(event) ?? false }
                return consumed ? nil : event
            }
        }
        if middleClickMonitor == nil {
            middleClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .otherMouseUp]) { [weak self] event in
                let consumed = MainActor.assumeIsolated { self?.handleOtherMouse(event) ?? false }
                return consumed ? nil : event
            }
        }
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        for (name, open) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak service] _ in
                MainActor.assumeIsolated { service?.menuChanged(open) }
            })
        }
        for (name, isKey) in [(NSWindow.didBecomeKeyNotification, true), (NSWindow.didResignKeyNotification, false)] {
            observers.append(center.addObserver(forName: name, object: panel, queue: .main) { [weak service] _ in
                MainActor.assumeIsolated { service?.panelKeyChanged(isKey) }
            })
        }
        service.panelKeyChanged(panel.isKeyWindow)
    }

    func handleKey(_ event: NSEvent) -> Bool {
        guard event.window === window, window?.isVisible == true, !service.menuIsOpen else { return false }
        if event.keyCode != 53, window?.firstResponder is NSText { return false }
        let flags = event.modifierFlags
        let key = DockPreviewKey(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers ?? "",
                                 command: flags.contains(.command), control: flags.contains(.control), option: flags.contains(.option),
                                 shift: flags.contains(.shift), isRepeat: event.isARepeat)
        guard let command = DockPreviewKeyMap.command(for: key, windowCount: service.windows.count, columns: service.layout.columns) else {
            return false
        }
        service.handle(command)
        return true
    }

    private func handleOtherMouse(_ event: NSEvent) -> Bool {
        guard event.window === window, let host = window?.contentView, service.settings.middleClickCloses else { return false }
        let location = event.locationInWindow
        let point = CGPoint(x: location.x, y: host.bounds.height - location.y)
        let card = gridViewport.contains(point) ? cardFrames.first(where: { $0.value.contains(point) })?.key : nil
        if event.type == .otherMouseDown {
            middleClick.press(button: event.buttonNumber, card: card)
            return card != nil && event.buttonNumber == DockPreviewMiddleClick.middleButton
        }
        guard let closing = middleClick.release(button: event.buttonNumber, card: card) else { return false }
        service.middleClicked(closing)
        return true
    }

    func close() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let middleClickMonitor { NSEvent.removeMonitor(middleClickMonitor) }
        keyMonitor = nil
        middleClickMonitor = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        middleClick.cancel()
        cardFrames = [:]
        gridViewport = .zero
        window?.endEditing(for: nil)
        window?.makeFirstResponder(nil)
        window?.orderOut(nil)
        window?.contentView = nil
    }

    #if DEBUG
    var diagnosticResources: [String: Int] {
        ["keyMonitor": keyMonitor == nil ? 0 : 1, "middleClickMonitor": middleClickMonitor == nil ? 0 : 1, "panelObservers": observers.count]
    }
    var diagnosticKeyboardState: [String: Bool] {
        ["gridFirstResponder": window?.firstResponder === window?.contentView, "keyWindow": window?.isKeyWindow == true,
         "menuOpen": service.menuIsOpen, "appActive": NSApp.isActive]
    }
    #endif
}

struct DockPreviewPanelView: View {
    @ObservedObject var service: DockPreviewService
    /// Receives card frames for middle-click hit testing; nil when the view is drawn off screen.
    let controller: DockPreviewPanelController?
    @PocketReduceMotion private var reduceMotion

    private var layout: DockPreviewLayout { service.layout }
    private var showsKeyHints: Bool { service.panelIsKey && service.settings.keyboardHints }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            header
            content
            footer
        }
        .padding(DockPreviewLayout.padding)
        .frame(width: layout.frame.width, height: layout.frame.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous).strokeBorder(.primary.opacity(0.15), lineWidth: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Dock Önizlemeleri")
    }

    private var header: some View {
        HStack(spacing: PocketSpacing.s) {
            PocketAppIcon(url: service.target?.applicationURL, size: 22)
            Text(service.target?.application ?? String(localized: "Pencereler"))
                .font(.headline).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if service.actionBusyID != nil { ProgressView().controlSize(.small).accessibilityLabel("Pencere işlemi sürüyor") }
            Text("\(service.windows.count) pencere").font(.caption).foregroundStyle(.secondary)
            Menu {
                Button("Yeni Pencere") { service.perform(.newWindow) }
                Button("Tümünü Gizle") { service.perform(.hide) }
                Divider()
                Button("Bu Uygulamayı Hariç Tut") { service.excludeTarget() }
                Divider()
                Button("Uygulamadan Çık") { service.perform(.quit) }
            } label: {
                Label("Uygulama eylemleri", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
            .disabled(service.target == nil || service.actionBusyID != nil)
            .help("Uygulama eylemleri")
            .accessibilityLabel("Uygulama eylemleri")
            Button { service.dismiss() } label: {
                Label("Önizlemeyi kapat", systemImage: "xmark").labelStyle(.iconOnly)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Önizlemeyi kapat")
            .accessibilityLabel("Önizlemeyi kapat")
        }
    }

    @ViewBuilder private var content: some View {
        if service.loading {
            ProgressView("Pencereler okunuyor…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if service.windows.isEmpty, service.hiddenMinimized > 0 {
            ContentUnavailableView {
                Label("Bütün pencereler küçültülmüş", systemImage: "minus.rectangle")
            } actions: {
                Button("Küçültülmüşleri Göster") { service.showMinimizedInThisPanel() }.buttonStyle(.borderless)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if service.windows.isEmpty {
            ContentUnavailableView("Açık pencere yok", systemImage: "macwindow", description: Text("Bu uygulamanın gösterilebilen penceresi yok."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            grid
        }
    }

    private var grid: some View {
        ScrollViewReader { reader in
            ScrollView(.vertical) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(layout.cardSize.width), spacing: DockPreviewLayout.spacing), count: layout.columns),
                          spacing: DockPreviewLayout.spacing) {
                    ForEach(Array(service.windows.enumerated()), id: \.element.id) { index, window in
                        DockWindowCard(window: window, position: index + 1, service: service, size: layout.cardSize,
                                       imageHeight: layout.size.metrics.imageHeight, showsNumber: showsKeyHints && index < 9)
                            .id(window.id)
                            .onAppear { service.setVisible(window.id, true) }
                            .onDisappear { service.setVisible(window.id, false); controller?.cardFrames[window.id] = nil }
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                                controller?.cardFrames[window.id] = frame
                            }
                    }
                }
                .padding(2)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in controller?.gridViewport = frame }
            .onChange(of: service.selectedID) { _, id in
                if let id { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { reader.scrollTo(id) } }
            }
        }
    }

    @ViewBuilder private var footer: some View {
        if let message = service.message {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        } else if showsKeyHints, !service.windows.isEmpty {
            Text("1–9 seç · ⌘W kapat · M küçült · Esc kapat").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        } else if !service.captureAllowed, service.settings.thumbnails {
            Label("Görseller için Ekran Kaydı izni gerekli", systemImage: "lock")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
        } else if service.partial {
            Label("Bazı pencereler okunamadı", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
        } else if !service.settings.currentSpaceOnly, !service.otherSpacesVisible {
            Text("Diğer masaüstlerindeki bazı pencereler görünmeyebilir.").font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
    }
}

private struct DockWindowCard: View {
    let window: SwitchableWindow
    let position: Int
    @ObservedObject var service: DockPreviewService
    let size: CGSize
    let imageHeight: CGFloat
    let showsNumber: Bool
    private var selected: Bool { service.selectedID == window.id }

    var body: some View {
        VStack(spacing: 4) {
            Button { service.perform(.focus, on: window) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    titleRow
                    preview.frame(height: imageHeight)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(service.settings.middleClickCloses && window.canClose ? "Tıkla: geç · Orta tıkla: kapat" : "Tıkla: geç")
            .accessibilityLabel("\(window.title), \(position). pencere")
            .accessibilityHint("1–9 ile seç, ⌘W ile kapat")
            actions
        }
        .padding(6)
        .frame(width: size.width, height: size.height)
        .background(selected ? Color.accentColor.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: PocketRadius.medium))
        .overlay { RoundedRectangle(cornerRadius: PocketRadius.medium).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2) }
        .disabled(service.actionBusyID != nil)
        .onContinuousHover { phase in if case .active = phase { service.selectFromHover(window.id) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(window.title)
    }

    private var titleRow: some View {
        HStack(spacing: 4) {
            if showsNumber {
                Text(position, format: .number)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.primary)
                    .frame(width: 16, height: 16)
                    .background(.thinMaterial, in: Capsule())
                    .accessibilityHidden(true)
            }
            Text(window.title).font(.callout).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if window.minimized { Image(systemName: "minus.square").accessibilityLabel("Küçültülmüş") }
            if window.otherSpace { Image(systemName: "rectangle.3.group").accessibilityLabel("Başka masaüstünde") }
        }
    }

    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: PocketRadius.small).fill(.primary.opacity(0.06))
            if let image = service.thumbnails[window.id] {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: PocketRadius.small))
            } else {
                VStack(spacing: 4) {
                    PocketAppIcon(url: window.applicationURL, size: min(34, imageHeight * 0.4))
                    if window.minimized { Text("Küçültülmüş").font(.caption).foregroundStyle(.secondary) }
                    else if service.unavailableImages.contains(window.id) { Text("Görsel alınamadı").font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if window.canMinimize {
                Button { service.perform(.window(window.minimized ? .restore : .minimize), on: window) } label: {
                    Image(systemName: window.minimized ? "arrow.up.left.and.arrow.down.right" : "minus")
                }
                .accessibilityLabel(window.minimized ? "Pencereyi geri aç" : "Pencereyi küçült")
                .help(window.minimized ? "Pencereyi geri aç" : "Pencereyi küçült")
            }
            if window.canResize, !window.fullScreen {
                Menu {
                    ForEach([WindowLayoutAction.leftHalf, .rightHalf, .topLeft, .topRight, .bottomLeft, .bottomRight, .maximize, .center, .nextDisplay, .previousDisplay]) { action in
                        Button(action.title) { service.perform(.layout(action), on: window) }
                            .disabled((action == .nextDisplay || action == .previousDisplay) && NSScreen.screens.count < 2)
                    }
                } label: { Image(systemName: "rectangle.split.2x1") }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Pencereyi yerleştir").help("Pencereyi yerleştir")
            }
            Spacer(minLength: 0)
            if window.canClose {
                Button { service.perform(.window(.close), on: window) } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Pencereyi kapat").help("Pencereyi kapat")
            }
        }
        .buttonStyle(.borderless)
        .frame(height: 20)
    }
}
