import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI
import UniformTypeIdentifiers
import MacPocketShared

/// The annotation editor: arrow, rectangle, highlighter, pixelate, text and crop over a capture, with undo, copy and save.
@MainActor
package enum ScreenshotEditor {
    private static var windows: [ScreenshotEditorWindow] = []
    /// Work a module stop would cut off: unsaved edits, an open text field or an output still running.
    static var hasUnsavedChanges: Bool { windows.contains { $0.model.hasUnsavedWork || $0.model.outputBusy || $0.model.editingText != nil } }
    package static func closeAll() { for window in windows { window.close() } }
    #if DEBUG
    package static var diagnosticWindows: Int { windows.count }
    package static var diagnosticModel: ScreenshotEditorModel? { windows.first?.model }
    #endif

    /// False when the editor cannot open now: the tool is stopped or a capture is running.
    @discardableResult
    package static func open(_ capture: ScreenshotCapture, service: ScreenshotService, onSave: @escaping (ScreenshotCapture) -> Void = { _ in }) -> Bool {
        guard service.moduleRunning, !service.busy else { return false }
        let window = makeWindow(for: ScreenshotEditorModel(capture: capture, service: service, onSave: onSave))
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return true
    }

    /// The editor's window, tracked until it closes and not shown yet.
    static func makeWindow(for model: ScreenshotEditorModel) -> ScreenshotEditorWindow {
        let capture = model.capture
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let pointSize = NSSize(width: CGFloat(capture.image.width) / capture.scale, height: CGFloat(capture.image.height) / capture.scale)
        let fit = min(1, (area.width * 0.85) / pointSize.width, (area.height * 0.85 - 60) / pointSize.height)
        let size = NSSize(width: max(820, pointSize.width * fit + 120), height: max(520, pointSize.height * fit + 120))
        let window = ScreenshotEditorWindow(model: model, contentRect: NSRect(origin: .zero, size: size))
        window.title = capture.fileURL?.lastPathComponent ?? String(localized: "Ekran Görüntüsünü Düzenle")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ScreenshotEditorView(model: model))
        window.center()
        windows.append(window)
        window.onClosed = { [unowned window] in
            window.model.cancelOutput()
            windows.removeAll { $0 === window }
        }
        model.window = window
        return window
    }

    // MARK: Quitting

    /// Whether the quit may go on. A person is asked once about unsaved edits, however many editors are open; a
    /// logout, restart or shutdown never is. Refusing brings the editors with unsaved edits to the front.
    package static func allowsQuit(_ request: QuitRequest) -> Bool { allowsQuit(request, ask: askToQuit, show: show) }

    static func allowsQuit(_ request: QuitRequest, ask: () -> Bool, show: ([ScreenshotEditorWindow]) -> Void) -> Bool {
        let unsaved = windows.filter(\.model.hasUnsavedWork)
        guard request == .person, !unsaved.isEmpty else { return true }
        if ask() { return true }
        show(unsaved)
        return false
    }

    private static func askToQuit() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Kaydedilmemiş ekran görüntüsü düzenlemeleri var")
        alert.informativeText = String(localized: "Çıkarsan bu düzenlemeler kaybolur.")
        alert.addButton(withTitle: String(localized: "Düzenleyiciyi Göster"))
        let quit = alert.addButton(withTitle: String(localized: "Yine de Çık"))
        quit.hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    private static func show(_ windows: [ScreenshotEditorWindow]) {
        for window in windows {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
    }
}

final class ScreenshotEditorWindow: NSWindow, NSWindowDelegate, ScreenshotChrome {
    enum CloseAnswer { case save, cancel, discard }

    let model: ScreenshotEditorModel
    var onClosed: (() -> Void)?
    /// Tests answer here instead of the sheet.
    var askAboutUnsavedWork: @MainActor (ScreenshotEditorWindow) async -> CloseAnswer = { await $0.askInSheet() }
    private(set) var closeTask: Task<Void, Never>?

    init(model: ScreenshotEditorModel, contentRect: NSRect) {
        self.model = model
        super.init(contentRect: contentRect, styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        delegate = self
    }

    /// The red button and ⌘W. `close()` itself never asks: stopping the tool and quitting go through it.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard attachedSheet == nil, closeTask == nil else { return false }
        guard model.hasUnsavedWork else { return true }
        closeTask = Task {
            defer { closeTask = nil }
            switch await askAboutUnsavedWork(self) {
            case .save: if await model.saveBeforeClosing() { close() }
            case .discard: close()
            case .cancel: break
            }
        }
        return false
    }

    private func askInSheet() async -> CloseAnswer {
        let alert = NSAlert()
        alert.messageText = String(localized: "Değişiklikler kaydedilsin mi?")
        alert.informativeText = String(localized: "Kaydetmezsen bu görüntüde yaptığın düzenlemeler kaybolur.")
        alert.addButton(withTitle: String(localized: "Kaydet"))
        alert.addButton(withTitle: String(localized: "Vazgeç")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: String(localized: "Kaydetmeden Kapat")).hasDestructiveAction = true
        switch await alert.beginSheetModal(for: self) {
        case .alertFirstButtonReturn: return .save
        case .alertThirdButtonReturn: return .discard
        default: return .cancel
        }
    }

    override func close() {
        // The question goes with the window when the tool stops while it is open.
        if closeTask != nil, let sheet = attachedSheet { endSheet(sheet) }
        let callback = onClosed
        onClosed = nil
        callback?()
        super.close()
        contentView = nil
    }
}

enum EditorTool: String, CaseIterable, Identifiable {
    case arrow, rectangle, highlight, pixelate, text, crop
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .highlight: "highlighter"
        case .pixelate: "checkerboard.rectangle"
        case .text: "textformat"
        case .crop: "crop"
        }
    }
    var usesColor: Bool { self != .pixelate && self != .crop }
    var usesWeight: Bool { self != .crop }
    var title: LocalizedStringKey {
        switch self {
        case .arrow: "Ok"
        case .rectangle: "Dikdörtgen"
        case .highlight: "Vurgulayıcı"
        case .pixelate: "Pikselleştir"
        case .text: "Metin"
        case .crop: "Kırp"
        }
    }
}

extension AnnotationColor {
    /// The name of a palette color, shown and spoken on its button.
    var title: LocalizedStringKey {
        switch self {
        case .red: "Kırmızı"
        case .yellow: "Sarı"
        case .green: "Yeşil"
        case .blue: "Mavi"
        case .purple: "Mor"
        case .white: "Beyaz"
        case .black: "Siyah"
        default: "Renk"
        }
    }
}

private extension View {
    /// VoiceOver on macOS does not read the trait on a button; the value says it too.
    func accessibilitySelected(_ selected: Bool) -> some View {
        accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityValue(selected ? Text("Seçili") : Text(verbatim: ""))
    }
}

/// What the editor changes and undo restores: the picture, cropped or not, and the layers over it in its pixels.
private struct ScreenshotDrawing {
    /// Tells a state of the picture from every other one, so undoing back to the saved one is recognized.
    let id = UUID()
    var image: CGImage
    var annotations: [Annotation] = []

    func adding(_ annotation: Annotation) -> ScreenshotDrawing {
        ScreenshotDrawing(image: image, annotations: annotations + [annotation])
    }

    func cropped(to area: CGRect) -> ScreenshotDrawing? {
        image.cropping(to: area).map { ScreenshotDrawing(image: $0, annotations: annotations.compactMap { $0.cropped(to: area) }) }
    }
}

@MainActor
package final class ScreenshotEditorModel: ObservableObject {
    @Published private(set) var capture: ScreenshotCapture
    @Published private var drawing: ScreenshotDrawing { didSet { render() } }
    @Published private(set) var rendered: CGImage
    @Published var tool = EditorTool.arrow
    @Published var color = AnnotationColor.red
    /// 0 thin, 1 medium, 2 thick.
    @Published var weight = 1
    @Published var editingText: (point: CGPoint, text: String)?
    /// The area to keep, in image pixels, drawn with the crop tool and not applied yet.
    @Published private(set) var cropSelection: CGRect?
    /// The drawing the capture or its file holds; the edits before it stay undoable after a save.
    @Published private var savedDrawing: UUID
    @Published private(set) var outputBusy = false
    @Published private(set) var renderFailed = false
    private(set) var outputTask: Task<Void, Never>?
    private var closed = false
    /// The file this editor wrote, which later saves update. The file it was opened with is never written.
    private var ownFile: WrittenFile?

    /// A file as this editor wrote it. Its path alone is not enough: the file can be moved and another take the name.
    private struct WrittenFile {
        let url: URL
        let identity: FileIdentity?
        init(_ url: URL) { self.url = url; identity = try? FileIdentity.read(url) }
        var isStillThere: Bool { identity != nil && (try? FileIdentity.read(url)) == identity }
    }
    private var undoStack: [ScreenshotDrawing] = []
    private var redoStack: [ScreenshotDrawing] = []
    private unowned let service: ScreenshotService
    private let onSave: (ScreenshotCapture) -> Void
    private let textCopier: ScreenshotTextCopier
    weak var window: NSWindow?

    init(capture: ScreenshotCapture, service: ScreenshotService, textCopier: ScreenshotTextCopier = .live, onSave: @escaping (ScreenshotCapture) -> Void) {
        self.capture = capture
        self.service = service
        self.textCopier = textCopier
        self.onSave = onSave
        let drawing = ScreenshotDrawing(image: capture.image)
        self.drawing = drawing
        savedDrawing = drawing.id
        rendered = capture.image
    }

    /// Whether the picture on the canvas is another one than the saved one.
    var dirty: Bool { drawing.id != savedDrawing }

    var imageSize: CGSize { CGSize(width: drawing.image.width, height: drawing.image.height) }

    /// Stroke width and text size in image pixels for the chosen weight.
    var strokeWidth: Double { [3.0, 5.0, 8.0][weight] * capture.scale }
    var textSize: Double { [16.0, 24.0, 36.0][weight] * capture.scale }
    var pixelBlock: Double { [8.0, 12.0, 18.0][weight] * capture.scale }

    /// What closing the window would lose: edits, text still being typed and a drawn crop, which saving applies.
    var hasUnsavedWork: Bool {
        dirty || cropSelection != nil || editingText?.text.contains { !$0.isWhitespace } == true
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    package func add(_ annotation: Annotation) {
        guard !outputBusy, !closed else { return }
        change(to: drawing.adding(annotation))
    }

    private func change(to next: ScreenshotDrawing) {
        undoStack.append(drawing)
        redoStack.removeAll()
        drawing = next
        cropSelection = nil
    }

    func selectCrop(from start: CGPoint, to end: CGPoint) {
        guard !outputBusy, !closed else { return }
        cropSelection = ScreenshotGeometry.cropRect(from: start, to: end, imageSize: imageSize)
    }

    func cancelCrop() { cropSelection = nil }

    func applyCrop() {
        guard !outputBusy, !closed, let area = cropSelection, let cropped = drawing.cropped(to: area) else { return }
        change(to: cropped)
    }

    func undo() {
        guard !outputBusy, !closed else { return }
        // Text being typed is the latest change; its position belongs to the picture as it is now.
        commitText()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(drawing)
        drawing = previous
        cropSelection = nil
    }

    func redo() {
        guard !outputBusy, !closed else { return }
        commitText()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(drawing)
        drawing = next
        cropSelection = nil
    }

    func commitText() {
        guard let editing = editingText else { return }
        editingText = nil
        let text = editing.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { add(.text(text, at: editing.point, color: color, size: textSize)) }
    }

    /// Finishes what is on the canvas but not applied yet, before the picture goes anywhere: typed text, and a drawn
    /// crop, whose surroundings already look cut away. False when the picture cannot be made as shown.
    private func commitPending() -> Bool {
        commitText()
        applyCrop()
        return cropSelection == nil && !renderFailed
    }

    private func render() {
        guard let image = AnnotationRenderer.render(drawing.image, annotations: drawing.annotations) else { renderFailed = true; return }
        rendered = image
        renderFailed = false
    }

    // MARK: Output

    func copy() {
        guard !outputBusy, !closed else { return }
        guard commitPending() else { return }
        let image = rendered, scale = Double(capture.scale)
        outputBusy = true
        outputTask = Task { [weak self] in
            guard let self else { return }
            defer { self.outputBusy = false; self.outputTask = nil }
            do {
                let data = try await ScreenshotAsyncOutput.encode(image, format: .png, quality: 1, scale: scale)
                try Task.checkCancellation()
                guard !self.closed else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setData(data, forType: .png)
                self.service.host.notify(String(localized: "Panoya kopyalandı"), "doc.on.doc")
            } catch is CancellationError {} catch { self.showOutputError(error) }
        }
    }

    /// Copies the text in the picture as it is shown, so text hidden by pixelation is not read.
    func copyText() {
        guard !outputBusy, !closed else { return }
        guard commitPending() else { return }
        let image = rendered
        outputBusy = true
        outputTask = Task { [weak self] in
            guard let self else { return }
            defer { self.outputBusy = false; self.outputTask = nil }
            do {
                let notice = try await self.textCopier.copy(from: image).notice
                self.service.host.notify(notice.message, notice.symbol)
            } catch is CancellationError {} catch {
                guard !self.closed else { return }
                self.service.host.notify(String(localized: "Metin okunamadı: \(error.localizedDescription)"), "exclamationmark.triangle")
            }
        }
    }

    func pin() {
        guard !outputBusy, !closed else { return }
        guard commitPending() else { return }
        let current = dirty ? ScreenshotCapture(image: rendered, scale: capture.scale, fileURL: nil, date: Date(), mode: capture.mode) : capture
        _ = service.pin(current)
    }

    /// What the share menu hands over: the file while it is what the canvas shows, else the picture as shown. Sharing
    /// saves nothing, so edits stay unsaved.
    func itemToShare() -> (any NSPasteboardWriting)? {
        guard !outputBusy, !closed, commitPending() else { return nil }
        guard !dirty, let url = capture.fileURL else {
            return NSImage(cgImage: rendered, size: NSSize(width: CGFloat(rendered.width) / capture.scale, height: CGFloat(rendered.height) / capture.scale))
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            showOutputError(CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path]))
            return nil
        }
        return url as NSURL
    }

    private enum SaveTarget {
        case file(URL)
        case copy(of: URL)
        case screenshotFolder
    }

    /// Keeps the file the editor was opened with and writes an edited copy beside it; a capture without a file goes to
    /// the screenshot folder. Saving again updates the file written first, unless it
    /// was moved or changed since: then another copy is written.
    func save() {
        guard !outputBusy, !closed else { return }
        guard commitPending() else { return }
        if let ownFile { return saveUpdated(to: ownFile.isStillThere ? .file(ownFile.url) : .copy(of: ownFile.url)) }
        guard let original = capture.fileURL else { return saveUpdated(to: .screenshotFolder) }
        guard dirty || !FileManager.default.fileExists(atPath: original.path) else {
            service.host.notify(String(localized: "Kaydedildi"), "checkmark.circle")   // the file already holds the picture
            return
        }
        saveUpdated(to: .copy(of: original))
    }

    /// What an edited copy adds to the name of its original.
    static var editedSuffix: String { " " + String(localized: "düzenlendi") }

    /// The name Save As starts with: this editor's own file, else that of the copy Save would write.
    var suggestedFileName: String {
        let format = service.settings.format
        if let ownFile { return ownFile.url.deletingPathExtension().appendingPathExtension(format.fileExtension).lastPathComponent }
        guard let original = capture.fileURL else {
            return ScreenshotFiles.url(in: URL(fileURLWithPath: "/"), at: capture.date, prefix: String(localized: "Ekran Resmi"), format: format) { _ in false }.lastPathComponent
        }
        return ScreenshotFiles.editedURL(of: original, suffix: Self.editedSuffix, format: format) { FileManager.default.fileExists(atPath: $0.path) }.lastPathComponent
    }

    /// Saves what is unsaved, after an output still running. False when it could not be saved.
    func saveBeforeClosing() async -> Bool {
        await outputTask?.value
        guard hasUnsavedWork else { return true }
        save()
        await outputTask?.value
        if renderFailed, !closed {
            service.host.notify(String(localized: "Görüntü işlenemedi; dışa aktarmadan önce son değişikliği geri al."), "exclamationmark.triangle")
        }
        return !hasUnsavedWork
    }

    func saveAs() {
        guard !outputBusy, !closed else { return }
        guard commitPending() else { return }
        let panel = NSSavePanel()
        let format = service.settings.format
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .png]
        panel.nameFieldStringValue = suggestedFileName
        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                guard let self, !self.closed else { return }
                self.saveUpdated(to: .file(url))
            }
        }
    }

    private func saveUpdated(to target: SaveTarget) {
        guard !outputBusy, !closed, !renderFailed else { return }
        var updated = capture
        updated.image = rendered
        let savedDrawing = drawing.id
        let settings = service.settings
        outputBusy = true
        outputTask = Task { [weak self] in
            guard let self else { return }
            defer { self.outputBusy = false; self.outputTask = nil }
            do {
                func format(of url: URL) -> ScreenshotFormat {
                    ScreenshotFormat.allCases.first { $0.fileExtension == url.pathExtension.lowercased() } ?? settings.format
                }
                let file: URL
                var notice = String(localized: "Kaydedildi")
                switch target {
                case .file(let url):
                    try await ScreenshotAsyncOutput.write(updated.image, to: url, format: format(of: url), quality: settings.quality, scale: Double(updated.scale))
                    file = url
                case .copy(let original):
                    file = try await ScreenshotAsyncOutput.writeEditedCopy(updated.image, of: original, suffix: Self.editedSuffix, format: format(of: original),
                                                                           quality: settings.quality, scale: Double(updated.scale))
                    notice = String(localized: "Düzenlenmiş kopya kaydedildi: \(file.lastPathComponent)")
                case .screenshotFolder:
                    file = try await self.service.saveAsync(updated)
                }
                // A file written before the window closed still belongs in the history while the tool runs.
                if !Task.isCancelled || self.service.moduleRunning { self.service.noteSaved(file, image: updated.image, mode: updated.mode) }
                try Task.checkCancellation()
                guard !self.closed else { return }
                updated.fileURL = file
                self.ownFile = WrittenFile(file)
                self.finishSave(updated, of: savedDrawing, notice: notice)
            } catch is CancellationError {} catch { self.showOutputError(error) }
        }
    }

    func cancelOutput() { closed = true; outputTask?.cancel() }
    private func showOutputError(_ error: Error) {
        guard !closed else { return }
        service.host.notify(String(localized: "Görüntü dışa aktarılamadı: \(error.localizedDescription)"), "exclamationmark.triangle")
    }

    private func finishSave(_ updated: ScreenshotCapture, of drawing: UUID, notice: String) {
        capture = updated
        savedDrawing = drawing
        window?.title = updated.fileURL?.lastPathComponent ?? window?.title ?? ""
        onSave(updated)
        service.host.notify(notice, "checkmark.circle")
    }
}

// MARK: - View

struct ScreenshotEditorView: View {
    @ObservedObject var model: ScreenshotEditorModel
    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @FocusState private var textFocused: Bool
    @State private var sharePicker = SharePicker()
    private static let imageCornerRadius: CGFloat = 6
    /// Names of the model's three weights, thinnest first.
    static let weightTitles: [LocalizedStringKey] = ["İnce", "Orta kalınlık", "Kalın"]

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            GeometryReader { proxy in
                let fit = fitRect(in: proxy.size)
                ZStack(alignment: .topLeading) {
                    EditorCanvasBackground()
                    Image(decorative: model.rendered, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: fit.width, height: fit.height)
                        .clipShape(RoundedRectangle(cornerRadius: Self.imageCornerRadius, style: .continuous))
                        .shadow(color: .black.opacity(0.45), radius: 22, y: 10)
                        .offset(x: fit.minX, y: fit.minY)
                    livePreview(fit: fit)
                    cropPreview(fit: fit)
                    if let editing = model.editingText {
                        let point = toView(editing.point, fit: fit)
                        TextField("Metin", text: Binding(get: { model.editingText?.text ?? "" }, set: { model.editingText?.text = $0 }))
                            .textFieldStyle(.plain)
                            .font(.system(size: model.textSize / scaleFactor(fit: fit), weight: .bold))
                            .foregroundStyle(Color(cgColor: model.color.cgColor))
                            .frame(minWidth: 120, alignment: .leading)
                            .fixedSize()
                            .padding(2)
                            .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [3])) }
                            .offset(x: point.x - 2, y: point.y - 2)
                            .focused($textFocused)
                            .onSubmit { model.commitText() }
                            .onAppear { textFocused = true }
                    }
                }
                .contentShape(Rectangle())
                .gesture(drawGesture(fit: fit))
                .onTapGesture { location in tapped(at: location, fit: fit) }
                .overlay(alignment: .top) { hint.padding(.top, PocketSpacing.m) }
                .overlay(alignment: .leading) { toolRail.padding(.leading, PocketSpacing.m) }
                .overlay(alignment: .bottom) { cropBar.padding(.bottom, PocketSpacing.m) }
            }
            .disabled(model.outputBusy)
        }
        .frame(minWidth: 820, minHeight: 520)
        .background { KeyCommands(model: model) }
        .onChange(of: model.hasUnsavedWork) { model.window?.isDocumentEdited = model.hasUnsavedWork }
    }

    // MARK: Title bar

    /// The window's own title row: file name after the traffic lights, file actions on the right.
    private var titleBar: some View {
        HStack(spacing: PocketSpacing.s) {
            Text(verbatim: model.capture.fileURL?.lastPathComponent ?? String(localized: "Ekran Görüntüsünü Düzenle"))
                .font(.callout.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            if model.hasUnsavedWork {
                Circle().fill(.secondary).frame(width: 6, height: 6).help("Kaydedilmemiş değişiklikler")
                    .accessibilityElement().accessibilityLabel("Kaydedilmemiş değişiklikler")
            }
            if model.outputBusy { ProgressView().controlSize(.small) }
            if model.renderFailed {
                Image(systemName: "exclamationmark.triangle").help("Görüntü işlenemedi; dışa aktarmadan önce son değişikliği geri al.")
                    .accessibilityLabel("Görüntü işlenemedi; dışa aktarmadan önce son değişikliği geri al.")
            }
            Spacer(minLength: PocketSpacing.m)
            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!model.canUndo).help("Geri al (⌘Z)").accessibilityLabel("Geri al")
            Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!model.canRedo).help("Yinele (⇧⌘Z)").accessibilityLabel("Yinele")
            Button("Kopyala") { model.copy() }
            Button("Metni Kopyala") { model.copyText() }
            Button("Sabitle") { model.pin() }
            Button { if let item = model.itemToShare() { sharePicker.show(item) } } label: { Image(systemName: "square.and.arrow.up") }
                .disabled(model.renderFailed).help("Paylaş").accessibilityLabel("Paylaş")
                .background { SharePickerAnchor(picker: sharePicker) }
            Button("Farklı Kaydet…") { model.saveAs() }
            Button("Kaydet") { model.save() }
                .buttonStyle(.pocketPrimary)
                .keyboardShortcut("s", modifiers: .command)
        }
        .controlSize(.regular)
        .disabled(model.outputBusy)
        .padding(.leading, 84)
        .padding(.trailing, PocketSpacing.m)
        .frame(height: 44)
    }

    // MARK: Tool rail

    private var toolRail: some View {
        VStack(spacing: 6) {
            ForEach(EditorTool.allCases) { tool in
                Button { model.tool = tool } label: {
                    Image(systemName: tool.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .foregroundStyle(model.tool == tool ? .white : .white.opacity(0.85))
                        .background(model.tool == tool ? Color.accentColor : .clear, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(tool.title)
                .accessibilityLabel(tool.title)
                .accessibilitySelected(model.tool == tool)
            }
            railSeparator
            LazyVGrid(columns: [GridItem(.fixed(22), spacing: 4), GridItem(.fixed(22), spacing: 4)], spacing: 4) {
                ForEach(AnnotationColor.palette, id: \.self) { color in
                    Button { model.color = color } label: {
                        Circle().fill(Color(cgColor: color.cgColor))
                            .frame(width: 16, height: 16)
                            .overlay { Circle().strokeBorder(.white.opacity(model.color == color ? 1 : 0.3), lineWidth: model.color == color ? 2 : 1) }
                            .padding(2)
                            .overlay { Circle().strokeBorder(Color.accentColor.opacity(model.color == color ? 0.95 : 0), lineWidth: 2) }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(color.title)
                    .accessibilityLabel(color.title)
                    .accessibilitySelected(model.color == color)
                }
            }
            .frame(width: 48)
            .disabled(!model.tool.usesColor)
            .opacity(model.tool.usesColor ? 1 : 0.35)
            railSeparator
            ForEach(Self.weightTitles.indices, id: \.self) { weight in
                Button { model.weight = weight } label: {
                    Circle().fill(.white).frame(width: CGFloat(5 + weight * 3), height: CGFloat(5 + weight * 3))
                        .frame(width: 30, height: 22)
                        .background(model.weight == weight ? Color.white.opacity(0.18) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(Self.weightTitles[weight])
                .accessibilityLabel(Self.weightTitles[weight])
                .accessibilitySelected(model.weight == weight)
            }
            .disabled(!model.tool.usesWeight)
            .opacity(model.tool.usesWeight ? 1 : 0.35)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        // Untinted: the dark colour scheme gives the white tools their contrast; a tint is for prominence.
        .adaptiveGlass(.regular, in: .rect(cornerRadius: LiquidGlass.panelRadius))
        .environment(\.colorScheme, .dark)
        .onChange(of: model.tool) {
            model.commitText()
            model.cancelCrop()
        }
    }

    private var railSeparator: some View {
        Rectangle().fill(.white.opacity(0.18)).frame(width: 22, height: 1).padding(.vertical, 3)
    }

    private var hint: some View {
        Group {
            switch model.tool {
            case .arrow: Text("Ok çizmek için sürükle")
            case .rectangle: Text("Çerçeve çizmek için alan sürükle")
            case .highlight: Text("Vurgulamak için alan sürükle")
            case .pixelate: Text("Gizlemek için alan sürükle")
            case .text: Text("Metin eklemek için tıkla; bitirince ↩")
            case .crop:
                if model.cropSelection == nil { Text("Kalacak alanı sürükleyerek seç") } else { Text("Kırpmak için ↩, vazgeçmek için Esc") }
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.white.opacity(0.75))
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(.black.opacity(0.35), in: Capsule())
        .allowsHitTesting(false)
    }

    /// Size of the area to keep and the two answers, while a crop waits to be applied.
    @ViewBuilder
    private var cropBar: some View {
        if let area = model.cropSelection {
            HStack(spacing: PocketSpacing.s) {
                Text(verbatim: ScreenshotGeometry.sizeLabel(area, scale: 1)).font(.callout.monospacedDigit())
                    .padding(.horizontal, PocketSpacing.xs)
                Button("Vazgeç") { model.cancelCrop() }
                    .keyboardShortcut(.cancelAction)
                Button("Kırp") { model.applyCrop() }
                    .buttonStyle(.pocketPrimary)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(PocketSpacing.s)
            .adaptiveGlass(.regular, in: .capsule)
            .environment(\.colorScheme, .dark)
        }
    }

    // MARK: Geometry

    private func fitRect(in size: CGSize) -> CGRect {
        let image = model.imageSize
        let available = CGSize(width: max(1, size.width - 170), height: max(1, size.height - 80))
        let scale = min(available.width / image.width, available.height / image.height, 1 / max(1, model.capture.scale))
        let width = image.width * scale, height = image.height * scale
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    /// Image pixels per view point.
    private func scaleFactor(fit: CGRect) -> CGFloat { model.imageSize.width / max(1, fit.width) }

    private func toImage(_ point: CGPoint, fit: CGRect) -> CGPoint {
        let factor = scaleFactor(fit: fit)
        return CGPoint(x: (point.x - fit.minX) * factor, y: (point.y - fit.minY) * factor)
    }

    private func toView(_ point: CGPoint, fit: CGRect) -> CGPoint {
        let factor = scaleFactor(fit: fit)
        return CGPoint(x: point.x / factor + fit.minX, y: point.y / factor + fit.minY)
    }

    // MARK: Drawing

    private func drawGesture(fit: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                guard model.tool != .text else { return }
                if dragStart == nil {
                    dragStart = value.startLocation
                    model.cancelCrop()
                }
                dragCurrent = value.location
            }
            .onEnded { value in
                defer { dragStart = nil; dragCurrent = nil }
                guard model.tool != .text else { return }
                let start = toImage(value.startLocation, fit: fit), end = toImage(value.location, fit: fit)
                let rect = ScreenshotGeometry.rect(from: start, to: end)
                switch model.tool {
                case .arrow: model.add(.arrow(from: start, to: end, color: model.color, width: model.strokeWidth))
                case .rectangle: if rect.width > 2, rect.height > 2 { model.add(.rectangle(rect, color: model.color, width: model.strokeWidth)) }
                case .highlight: if rect.width > 2, rect.height > 2 { model.add(.highlight(rect, color: model.color)) }
                case .pixelate: if rect.width > 2, rect.height > 2 { model.add(.pixelate(rect, block: model.pixelBlock)) }
                case .crop: model.selectCrop(from: start, to: end)
                case .text: break
                }
            }
    }

    private func tapped(at location: CGPoint, fit: CGRect) {
        guard model.tool == .text, fit.contains(location) else { model.commitText(); return }
        model.commitText()
        model.editingText = (toImage(location, fit: fit), "")
    }

    @ViewBuilder
    private func livePreview(fit: CGRect) -> some View {
        if let start = dragStart, let current = dragCurrent {
            let color = Color(cgColor: model.color.cgColor)
            switch model.tool {
            case .arrow:
                ArrowShape(from: start, to: current, width: model.strokeWidth / scaleFactor(fit: fit))
                    .fill(color)
            case .rectangle:
                Path(ScreenshotGeometry.rect(from: start, to: current))
                    .stroke(color, style: StrokeStyle(lineWidth: model.strokeWidth / scaleFactor(fit: fit), lineJoin: .round))
            case .highlight:
                Path(ScreenshotGeometry.rect(from: start, to: current)).fill(color.opacity(0.4)).blendMode(.multiply)
            case .pixelate:
                Path(ScreenshotGeometry.rect(from: start, to: current))
                    .stroke(Color.primary, style: StrokeStyle(lineWidth: 1, dash: [4]))
            case .text, .crop:
                EmptyView()
            }
        }
    }

    /// Dims what the crop would cut away, while dragging and until it is applied.
    @ViewBuilder
    private func cropPreview(fit: CGRect) -> some View {
        if let area = shownCrop(fit: fit) {
            let factor = scaleFactor(fit: fit)
            let kept = CGRect(origin: toView(area.origin, fit: fit), size: CGSize(width: area.width / factor, height: area.height / factor))
            Path { path in
                path.addRect(fit)
                path.addRect(kept)
            }
            .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
            .mask { Path(roundedRect: fit, cornerRadius: Self.imageCornerRadius, style: .continuous) }
            Path(kept).stroke(.black.opacity(0.6), lineWidth: 3)
            Path(kept).stroke(.white, lineWidth: 1)
        }
    }

    private func shownCrop(fit: CGRect) -> CGRect? {
        guard model.tool == .crop, let start = dragStart, let current = dragCurrent else { return model.cropSelection }
        return ScreenshotGeometry.cropRect(from: toImage(start, fit: fit), to: toImage(current, fit: fit), imageSize: model.imageSize)
    }
}

/// A filled arrow (shaft and head) for the live preview; same proportions as the renderer.
private struct ArrowShape: Shape {
    let from: CGPoint, to: CGPoint, width: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let dx = to.x - from.x, dy = to.y - from.y
        let length = hypot(dx, dy)
        guard length > 1 else { return path }
        let head = Annotation.arrowHead(width: width)
        let headLength = min(head.length, length * 0.6)
        let ux = dx / length, uy = dy / length
        let base = CGPoint(x: to.x - ux * headLength, y: to.y - uy * headLength)
        path.addPath(Path { shaft in shaft.move(to: from); shaft.addLine(to: base) }
            .strokedPath(StrokeStyle(lineWidth: width, lineCap: .round)))
        path.move(to: to)
        path.addLine(to: CGPoint(x: base.x - uy * head.halfWidth, y: base.y + ux * head.halfWidth))
        path.addLine(to: CGPoint(x: base.x + uy * head.halfWidth, y: base.y - ux * head.halfWidth))
        path.closeSubpath()
        return path
    }
}

/// macOS's share menu, opened below the view its anchor fills.
@MainActor
private final class SharePicker {
    weak var anchor: NSView?
    private var picker: NSSharingServicePicker?

    func show(_ item: any NSPasteboardWriting) {
        guard let anchor else { return }
        let picker = NSSharingServicePicker(items: [item])
        self.picker = picker
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }
}

private struct SharePickerAnchor: NSViewRepresentable {
    let picker: SharePicker

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        picker.anchor = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

/// ⌘Z / ⇧⌘Z and Esc for the editor window.
private struct KeyCommands: View {
    @ObservedObject var model: ScreenshotEditorModel
    var body: some View {
        ZStack {
            Button("") { model.undo() }.keyboardShortcut("z", modifiers: .command)
            Button("") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            Button("") { model.copy() }.keyboardShortcut("c", modifiers: .command).disabled(model.editingText != nil)
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Dark canvas with a faint dot grid, so any screenshot (light or dark) stands out.
private struct EditorCanvasBackground: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .radialGradient(Gradient(colors: [Color(white: 0.24), Color(white: 0.13)]),
                                               center: CGPoint(x: size.width / 2, y: size.height * 0.4), startRadius: 0,
                                               endRadius: max(size.width, size.height) * 0.75))
            let spacing: CGFloat = 16
            var y: CGFloat = spacing / 2
            while y < size.height {
                var x: CGFloat = spacing / 2
                while x < size.width {
                    context.fill(Path(ellipseIn: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5)), with: .color(.white.opacity(0.07)))
                    x += spacing
                }
                y += spacing
            }
        }
        .drawingGroup()
        .allowsHitTesting(false)
    }
}
