import AppKit
import AVFoundation
import Combine
import MacPocketCore
import MacPocketScreenshot
import MacPocketUI
import ScreenCaptureKit
import SwiftUI
import MacPocketShared

/// Records the display under the pointer, a dragged area or one window with ScreenCaptureKit, including system
/// audio and the microphone if wanted, which the system's ⇧⌘5 recorder can't capture. MacPocket's own windows are
/// left out.
@MainActor
final class ScreenRecorderService: NSObject, ObservableObject {
    static let shared = ScreenRecorderService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("ScreenRecorderService")
    #endif
    private(set) var moduleRunning = false

    @Published var settings: ScreenRecordingSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            registerShortcut()
        }
    }
    @Published private(set) var transitioning = false
    @Published private(set) var isSaving = false { didSet { reportBusy() } }
    @Published private(set) var startedAt: Date? { didSet { reportBusy() } }
    /// Whether this recording is registered with the quit guard and the update cue (`PocketOperationState`).
    private var reportedBusy = false
    @Published private(set) var lastFile: URL?
    /// 0…1 while a finished recording is being turned into a GIF.
    @Published private(set) var gifProgress: Double?
    @Published private(set) var message: String?
    var recordingShortcut = false { didSet { registerShortcut() } }

    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var file: URL?
    /// Where the GIF goes when the recording is saved as one; `file` is then a video in the temporary folder.
    private var gifFile: URL?
    private var gifExport: Task<Result<Void, any Error>, Never>?
    private var gifCancelled = false
    /// The Mac is logging out or shutting down: there is no time to make a GIF, so the video is kept instead.
    private var quitting = false
    /// Ends the saving state when the recording output never reports that the file is written.
    private var finishWait: Task<Void, Never>?
    /// Why macOS stopped the recording (Stop Sharing, a display unplugged, the screen locked); nil when the person did.
    private var systemStopReason: String?
    /// The recorded window closed, so the recording ended early.
    private var recordedWindowClosed = false
    private static let finishLimit: Duration = .seconds(10)
    private lazy var hotKey = PocketGlobalHotKey(owner: .recorder) { [weak self] in Task { await self?.toggle() } }
    private let hud = RecordingHUD()
    private let areaFrame = RecordingAreaFrame()
    private let windowWatch = RecordedWindowWatch()
    private let defaults: UserDefaults
    private var settingsObserver: AnyCancellable?

    /// `shared` in the app; tests pass their own preferences.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = ScreenRecordingSettings.load(from: defaults)
        super.init()
        // Settings › Import and Reset write the preferences directly; this follows them, so the next edit does not
        // save the older copy over them. The service's own save reads back equal and changes nothing.
        settingsObserver = DefaultsKeyObserver.shared.follow([ScreenRecordingSettings.storageKey], in: defaults, into: self, \.settings,
                                                             load: ScreenRecordingSettings.load(from:))
    }

    var isRecording: Bool { startedAt != nil }

    private func reportBusy() {
        let busy = isRecording || isSaving
        guard busy != reportedBusy else { return }
        reportedBusy = busy
        if busy { PocketOperationState.shared.begin(.screenRecording) } else { PocketOperationState.shared.end(.screenRecording) }
    }

    func stopForModule() {
        moduleRunning = false
        hotKey.unregister()
    }

    func start() {
        guard !moduleRunning, PocketModule.recorder.isAvailable() else { return }
        moduleRunning = true
        registerShortcut()
    }

    private func registerShortcut() {
        if let shortcut = settings.shortcut, moduleRunning, !recordingShortcut { hotKey.register(shortcut) } else { hotKey.unregister() }
    }

    var folder: URL {
        settings.folder.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
    }

    func toggle() async {
        isRecording ? await stop() : await begin()
    }

    func begin() async {
        guard moduleRunning, !isRecording, !transitioning, output == nil else { return }
        transitioning = true
        defer { transitioning = false }
        // A wait left from the last recording must never finish this one.
        finishWait?.cancel()
        finishWait = nil
        // A logout that was cancelled while a GIF was being made must not turn this recording into a video.
        quitting = false
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            message = String(localized: "Kayıt için MacPocket’e Ekran Kaydı izni ver; sonra tekrar dene.")
            return
        }
        guard await microphoneAllowed() else {
            message = String(localized: "Mikrofon izni kapalı. Mikrofon iznini aç ya da mikrofon kaydını kapat.")
            return
        }
        let microphone = RecordingMicrophone.resolve(chosen: settings.microphoneID, available: Self.microphones())
        do {
            // Esc in the picker starts nothing and says nothing.
            guard let target = try await chooseTarget(), moduleRunning else { return }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let plan: RecordingCapturePlan
            switch RecordingCapturePlan.plan(for: target, displayMetrics: Self.displayMetrics) {
            case .success(let planned): plan = planned
            case .failure(.noDisplay):
                message = String(localized: "Kaydedilecek ekran bulunamadı.")
                return
            case .failure(.areaTooSmall):
                message = String(localized: "Seçilen alan kayıt için çok küçük; en az 64 × 64 piksellik bir alan seç.")
                return
            }
            let configuration = SCStreamConfiguration()
            guard let filter = makeFilter(for: plan, content: content, configuration: configuration) else { return }
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(settings.framesPerSecond))
            configuration.showsCursor = settings.showCursor
            if settings.showClicks {
                // ScreenCaptureKit draws the click rings only into BGRA frames; without them the stream keeps its
                // default 4:2:0 frames, which are smaller to move to the encoder.
                configuration.pixelFormat = kCVPixelFormatType_32BGRA
                configuration.showMouseClicks = true
            }
            configuration.capturesAudio = settings.recordsSystemAudio
            configuration.excludesCurrentProcessAudio = true
            configuration.captureMicrophone = settings.recordsMicrophone
            if settings.recordsMicrophone { configuration.microphoneCaptureDeviceID = microphone.deviceID }

            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let named = ScreenRecordingFiles.url(in: folder, at: Date(), prefix: String(localized: "Ekran Kaydı"),
                                                 fileExtension: settings.output.fileExtension) {
                FileManager.default.fileExists(atPath: $0.path)
            }
            // A GIF is made from a video recorded to the temporary folder first.
            let gifFile = settings.output == .gif ? named : nil
            let file = gifFile == nil ? named : FileManager.default.temporaryDirectory
                .appendingPathComponent("MacPocket Recording \(UUID().uuidString).mov")
            let recordingConfiguration = SCRecordingOutputConfiguration()
            recordingConfiguration.outputURL = file
            recordingConfiguration.outputFileType = .mov
            recordingConfiguration.videoCodecType = settings.codec == .hevc ? .hevc : .h264
            let recording = SCRecordingOutput(configuration: recordingConfiguration, delegate: self)
            let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
            try stream.addRecordingOutput(recording)
            self.stream = stream
            output = recording
            self.file = file
            self.gifFile = gifFile
            try await stream.startCapture()
            guard output === recording else { return }
            let started = Date()
            startedAt = started
            message = settings.recordsMicrophone && microphone == .missing
                ? String(localized: "Seçilen mikrofon bağlı değil; sistemin mikrofonu kaydediliyor.") : nil
            hud.show(startedAt: started, stop: { [weak self] in Task { await self?.stop() } })
            showIndicator(for: plan)
        } catch {
            self.stream = nil
            output = nil
            self.file = nil
            self.gifFile = nil
            hideIndicator()
            // A cancelled pick starts nothing and needs no message.
            if !(error is CancellationError) { message = String(localized: "Kayıt başlatılamadı: \(error.localizedDescription)") }
        }
    }

    /// The display under the pointer, or what the person picks on the frozen screens for an area or a window.
    private func chooseTarget() async throws -> RecordingTarget? {
        switch settings.scope {
        case .display:
            let pointer = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
            // An unknown display falls back to the first one when the filter is made.
            return .display(screen?.displayID ?? kCGNullDirectDisplay)
        case .area: return try await RecordingTargetPicker.pick(windowMode: false)
        case .window: return try await RecordingTargetPicker.pick(windowMode: true)
        }
    }

    /// Sets the frame size for the plan and returns its filter; nil with a message when its display or window is gone.
    private func makeFilter(for plan: RecordingCapturePlan, content: SCShareableContent, configuration: SCStreamConfiguration) -> SCContentFilter? {
        let ownApps = content.applications.filter { $0.processID == getpid() }
        switch plan {
        case .display(let id):
            guard let display = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else {
                message = String(localized: "Kaydedilecek ekran bulunamadı.")
                return nil
            }
            let scale = Self.displayMetrics(display.displayID)?.scale ?? 2
            configuration.width = Int(Double(display.width) * scale)
            configuration.height = Int(Double(display.height) * scale)
            return SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        case .area(let id, let geometry):
            guard let display = content.displays.first(where: { $0.displayID == id }) else {
                message = String(localized: "Kaydedilecek ekran bulunamadı.")
                return nil
            }
            configuration.sourceRect = geometry.sourceRect
            configuration.width = geometry.width
            configuration.height = geometry.height
            return SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        case .window(let id):
            guard let window = content.windows.first(where: { $0.windowID == id }) else {
                message = String(localized: "Seçilen pencere artık açık değil.")
                return nil
            }
            // The stream follows the window across the screen; a window that grows or shrinks is fitted into the
            // frame size it had at the start, keeping its proportions.
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let pixels = RecordingStreamGeometry.windowPixels(size: filter.contentRect.size, scale: CGFloat(filter.pointPixelScale))
            configuration.width = pixels.width
            configuration.height = pixels.height
            configuration.scalesToFit = true
            configuration.preservesAspectRatio = true
            return filter
        }
    }

    /// A display's size in points and pixels per point, from AppKit; nil when it is not connected.
    private static func displayMetrics(_ id: CGDirectDisplayID) -> (size: CGSize, scale: CGFloat)? {
        NSScreen.screens.first { $0.displayID == id }.map { ($0.frame.size, $0.backingScaleFactor) }
    }

    /// A frame around a recorded area; for a window, a watch that ends the recording when the window closes.
    private func showIndicator(for plan: RecordingCapturePlan) {
        switch plan {
        case .display:
            break
        case .area(let id, let geometry):
            guard let screen = NSScreen.screens.first(where: { $0.displayID == id }) else { return }
            areaFrame.show(around: ScreenshotGeometry.globalRect(geometry.sourceRect, onScreenFrame: screen.frame))
        case .window(let id):
            windowWatch.start(id) { [weak self] in self?.recordedWindowDidClose() }
        }
    }

    private func hideIndicator() {
        areaFrame.hide()
        windowWatch.stop()
    }

    /// The recorded window is gone: keep what was recorded and say why the recording ended.
    private func recordedWindowDidClose() {
        guard isRecording, !transitioning else { return }
        recordedWindowClosed = true
        Task { await stop() }
    }

    /// Asks for the microphone only when a recording with it starts, never when the page opens.
    private func microphoneAllowed() async -> Bool {
        switch RecordingMicrophoneAccess.step(wantsMicrophone: settings.recordsMicrophone, access: Self.microphoneAccess()) {
        case .record: return true
        case .ask: return await AVCaptureDevice.requestAccess(for: .audio)
        case .blocked: return false
        }
    }

    static func microphoneAccess() -> RecordingMicrophoneAccess {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    /// Connected microphones by the capture device ID the recording takes. Listing them asks for no permission.
    static func microphones() -> [RecordingMicrophone] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)
            .devices.map { RecordingMicrophone(id: $0.uniqueID, name: $0.localizedName) }
    }

    func stop() async {
        guard let stream, !transitioning else { return }
        let finishing = output
        transitioning = true
        isSaving = true
        hud.hide()
        hideIndicator()
        do {
            try await stream.stopCapture()
            // The delegate may already have reported the file during stopCapture; then there is nothing to wait for.
            guard let finishing, output === finishing else { return }
            startedAt = nil
            // Keep the output and file alive until its delegate confirms that writing finished.
            waitForFile(finishing)
        } catch {
            guard let finishing, output === finishing else { return }
            if recordedWindowClosed {
                // ScreenCaptureKit may have ended the stream with the window, so stopping it fails; the recording
                // output still closes the file, and the window-closed message goes with it.
                startedAt = nil
                waitForFile(finishing)
                return
            }
            message = String(localized: "Kayıt tamamlanamadı: \(error.localizedDescription)")
            recordedWindowClosed = false
            self.stream = nil
            output = nil
            file = nil
            gifFile = nil
            startedAt = nil
            transitioning = false
            isSaving = false
        }
    }

    /// macOS stopped the stream: the recording output may or may not report the file, so the wait is bounded.
    private func streamStopped(_ stopped: ObjectIdentifier, reason: String) {
        guard let stream, ObjectIdentifier(stream) == stopped, let output, !transitioning else { return }
        systemStopReason = reason
        // The watch may have noticed first; it no longer names the window then.
        recordedWindowClosed = recordedWindowClosed || windowWatch.watchedWindowIsGone
        hud.hide()
        hideIndicator()
        startedAt = nil
        transitioning = true
        isSaving = true
        waitForFile(output)
    }

    /// The task holds the output itself, so its identifier can't be reused by a later recording while it waits.
    private func waitForFile(_ recording: SCRecordingOutput) {
        finishWait?.cancel()
        finishWait = Task { [weak self] in
            try? await Task.sleep(for: Self.finishLimit)
            guard !Task.isCancelled else { return }
            await self?.recordingFinished(ObjectIdentifier(recording), failure: nil, writerConfirmed: false)
        }
    }

    private func recordingFinished(_ recording: ObjectIdentifier, failure: String?, writerConfirmed: Bool = true) async {
        guard output.map(ObjectIdentifier.init) == recording else { return }
        finishWait?.cancel()
        finishWait = nil
        let stopReason = systemStopReason
        systemStopReason = nil
        let windowClosed = recordedWindowClosed
        recordedWindowClosed = false
        let activeStream = stream
        let finishedFile = file
        let gifFile = gifFile
        stream = nil
        output = nil
        file = nil
        self.gifFile = nil
        startedAt = nil
        hud.hide()
        hideIndicator()
        let fileExists = finishedFile.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let outcome = RecordingOutcome(failure: failure, fileExists: fileExists, writerConfirmed: writerConfirmed, stopReason: stopReason)
        let quitting = self.quitting
        self.quitting = false
        // The file the person gets: the recording itself, or for a GIF the video it is made from, moved next to where
        // the GIF would have gone whenever no GIF is made.
        var kept = finishedFile
        if let gifFile, let finishedFile {
            switch GIFRecordingStep(outcome: outcome, quitting: quitting) {
            case .makeGIF:
                transitioning = true
                isSaving = true
                try? await activeStream?.stopCapture()
                await makeGIF(from: finishedFile, to: gifFile, note: Self.endNote(windowClosed: windowClosed, stopReason: stopReason))
                return
            case .keepVideo:
                kept = keepVideo(finishedFile, insteadOf: gifFile)
            case .nothingToKeep:
                kept = nil
            }
        }
        transitioning = false
        isSaving = false
        switch outcome {
        case .failed(let reason):
            message = String(localized: "Kayıt tamamlanamadı: \(reason)")
            if gifFile != nil, let kept { lastFile = kept }
        case .saved(let stopReason):
            message = Self.endNote(windowClosed: windowClosed, stopReason: stopReason)
            lastFile = kept
            if let kept { PocketToast.show(String(localized: "Kayıt kaydedildi: \(kept.lastPathComponent)"), symbol: "record.circle") }
        case .mayBeIncomplete:
            // The file is there, but the writer never said it closed it: offer it without calling it saved.
            lastFile = kept
            message = String(localized: "Kayıt dosyası kapanmadan kayıt bitti; dosya eksik olabilir.")
            PocketToast.show(message ?? "", symbol: "exclamationmark.triangle")
        case .missing:
            message = String(localized: "Kayıt dosyası bulunamadı. Kayıt klasörünü kontrol et.")
        }
        try? await activeStream?.stopCapture()
    }

    /// Why the recording ended when the person didn't stop it; nil when they did.
    private static func endNote(windowClosed: Bool, stopReason: String?) -> String? {
        windowClosed
            ? String(localized: "Kaydedilen pencere kapandığı için kayıt durdu. O ana kadar kaydedilen kısım dosyada.")
            : stopReason.map { String(localized: "macOS kaydı durdurdu: \($0). Kaydedilen kısım dosyada.") }
    }

    /// Turns the recorded video into the GIF off the main actor. Stopped or failed, the recording is kept as a video
    /// next to where the GIF would have gone, never thrown away.
    private func makeGIF(from video: URL, to gif: URL, note: String?) async {
        transitioning = true
        isSaving = true
        gifProgress = 0
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor in self?.showGIFProgress(fraction) }
        }
        let export = Task.detached(priority: .userInitiated) { () -> Result<Void, any Error> in
            do {
                try await ScreenRecordingGIFExport.export(video: video, to: gif, progress: report)
                return .success(())
            } catch {
                return .failure(error)
            }
        }
        gifExport = export
        let result = await export.value
        gifExport = nil
        let cancelled = gifCancelled
        gifCancelled = false
        gifProgress = nil
        transitioning = false
        isSaving = false
        switch result {
        case .success:
            try? FileManager.default.removeItem(at: video)
            message = note
            lastFile = gif
            PocketToast.show(String(localized: "GIF kaydedildi: \(gif.lastPathComponent)"), symbol: "record.circle")
        case .failure(let error):
            guard let kept = keepVideo(video, insteadOf: gif) else {
                message = String(localized: "GIF oluşturulamadı ve kayıt videosu klasöre taşınamadı: \(error.localizedDescription)")
                return
            }
            lastFile = kept
            message = cancelled
                ? String(localized: "GIF oluşturma durduruldu; kayıt video olarak saklandı: \(kept.lastPathComponent)")
                : String(localized: "GIF oluşturulamadı (\(error.localizedDescription)); kayıt video olarak saklandı: \(kept.lastPathComponent)")
        }
    }

    /// Updates can arrive out of order; the bar only moves forward, and not after the GIF is done.
    private func showGIFProgress(_ fraction: Double) {
        guard let shown = gifProgress, fraction > shown else { return }
        gifProgress = fraction
    }

    /// Stops making the GIF; the recording is kept as a video.
    func cancelGIF() {
        guard let gifExport else { return }
        gifCancelled = true
        gifExport.cancel()
    }

    /// The Mac is logging out or shutting down: a recording is finished and a GIF being made is stopped, so the
    /// recording is kept as a video either way.
    func finishForQuit() async {
        quitting = true
        cancelGIF()
        await stop()
    }

    /// Moves a recorded video from the temporary folder to the recordings folder, named like the GIF it was for.
    private func keepVideo(_ video: URL?, insteadOf gif: URL) -> URL? {
        guard let video else { return nil }
        let destination = ScreenRecordingFiles.unused(gif.deletingPathExtension().lastPathComponent, in: gif.deletingLastPathComponent(),
                                                      fileExtension: ScreenRecordingSettings.Output.video.fileExtension) {
            FileManager.default.fileExists(atPath: $0.path)
        }
        do {
            try FileManager.default.moveItem(at: video, to: destination)
            return destination
        } catch {
            return nil
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.folder = url.path
    }
}

/// What happens to a finished recording that was meant to become a GIF.
enum GIFRecordingStep: Equatable {
    case makeGIF
    /// Keep the recorded video in the recordings folder: the Mac is quitting, or the recording failed or may be cut
    /// short, so a GIF made from it could lose what was recorded.
    case keepVideo
    case nothingToKeep

    init(outcome: RecordingOutcome, quitting: Bool) {
        switch outcome {
        case .saved: self = quitting ? .keepVideo : .makeGIF
        case .failed, .mayBeIncomplete: self = .keepVideo
        case .missing: self = .nothingToKeep
        }
    }
}

/// How a recording ended, from what the recording output reported and what is on disk.
enum RecordingOutcome: Equatable {
    case failed(String)
    /// Written and closed by the recording output; the reason is set when macOS stopped the stream.
    case saved(stopReason: String?)
    /// A file exists, but the wait for the recording output ran out before it confirmed the file was closed.
    case mayBeIncomplete
    case missing

    init(failure: String?, fileExists: Bool, writerConfirmed: Bool, stopReason: String?) {
        if let failure { self = .failed(failure) }
        else if !fileExists { self = .missing }
        else if !writerConfirmed { self = .mayBeIncomplete }
        else { self = .saved(stopReason: stopReason) }
    }
}

extension ScreenRecorderService: SCStreamDelegate {
    /// Stop Sharing in the menu bar, the recorded display unplugged, the screen locked or the permission revoked.
    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        // The sentence it goes into adds its own full stop.
        let reason = error.localizedDescription.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let identity = ObjectIdentifier(stream)
        Task { @MainActor in self.streamStopped(identity, reason: reason) }
    }
}

extension ScreenRecorderService: SCRecordingOutputDelegate {
    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        let text = error.localizedDescription
        let identity = ObjectIdentifier(recordingOutput)
        Task { @MainActor in await self.recordingFinished(identity, failure: text) }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        let identity = ObjectIdentifier(recordingOutput)
        Task { @MainActor in await self.recordingFinished(identity, failure: nil) }
    }
}

/// Elapsed time and a stop button, top centre; left out of the recording with the rest of MacPocket.
@MainActor
final class RecordingHUD {
    private var panel: NSPanel?

    func show(startedAt: Date, stop: @escaping () -> Void) {
        let panel = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = NSHostingView(rootView: RecordingHUDView(startedAt: startedAt, stop: stop))
        if let screen = NSScreen.main {
            let size = NSSize(width: 260, height: 60)
            panel.setFrame(NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height - 16,
                                  width: size.width, height: size.height), display: true)
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

/// A thin red line just outside a recorded area, so the person sees what is being recorded. Clicks pass through,
/// and the recording leaves it out with the rest of MacPocket.
@MainActor
final class RecordingAreaFrame {
    private static let lineWidth: CGFloat = 2
    private var panel: NSPanel?

    /// `area` is in AppKit global coordinates.
    func show(around area: NSRect) {
        hide()
        let frame = area.insetBy(dx: -Self.lineWidth, dy: -Self.lineWidth)
        let panel = FramePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = AreaFrameView(lineWidth: Self.lineWidth)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }

    /// Screenshot chrome, so a screenshot taken during the recording leaves the frame out.
    private final class FramePanel: OverlayPanel, ScreenshotChrome {}

    private final class AreaFrameView: NSView {
        private let lineWidth: CGFloat

        init(lineWidth: CGFloat) {
            self.lineWidth = lineWidth
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.systemRed.setStroke()
            let border = NSBezierPath(rect: bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2))
            border.lineWidth = lineWidth
            border.stroke()
        }
    }
}

/// Notices when the window being recorded closes. ScreenCaptureKit doesn't promise to stop a single-window stream
/// then, so the window list is checked once a second.
@MainActor
final class RecordedWindowWatch {
    private let exists: (CGWindowID) -> Bool
    private let pause: @MainActor () async -> Void
    private var window: CGWindowID?
    private var task: Task<Void, Never>?

    init(exists: @escaping (CGWindowID) -> Bool = RecordedWindowWatch.windowExists,
         pause: @escaping @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(1)) }) {
        self.exists = exists
        self.pause = pause
    }

    /// Calls `closed` once, after the window is gone; `stop()` ends the watch without calling it.
    func start(_ window: CGWindowID, closed: @escaping @MainActor () -> Void) {
        stop()
        self.window = window
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.pause()
                guard !Task.isCancelled else { return }
                if !self.exists(window) {
                    self.window = nil
                    self.task = nil
                    closed()
                    return
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        window = nil
    }

    /// Whether a window was being watched and no longer exists.
    var watchedWindowIsGone: Bool { window.map { !exists($0) } ?? false }

    /// A minimized window or one on another Space still exists; only a closed one is gone.
    nonisolated static func windowExists(_ window: CGWindowID) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], window) as? [[String: Any]] else { return false }
        return !list.isEmpty
    }
}

private struct RecordingHUDView: View {
    let startedAt: Date
    let stop: () -> Void

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            Circle().fill(.red).frame(width: 10, height: 10)
            Text(timerInterval: startedAt...Date.distantFuture, countsDown: false).font(.callout.weight(.semibold)).monospacedDigit()
            Spacer(minLength: 0)
            // Plain on the glass HUD: a glass button here would be glass on glass.
            Button("Durdur", action: stop).buttonStyle(.borderless).foregroundStyle(.red).font(.callout.weight(.semibold))
        }
        .padding(.horizontal, PocketSpacing.l)
        .frame(height: 46)
        .modifier(RecordingHUDSurface())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct RecordingHUDSurface: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        content.adaptiveGlass(.regular, in: .capsule)
    }
}

/// Tools → Ekran Kaydı.
struct ScreenRecorderView: View {
    @ObservedObject private var service: ScreenRecorderService
    // The preflight is a cheap in-process check; starting from it avoids flashing the permission banner.
    @State private var captureAllowed = CGPreflightScreenCaptureAccess()
    @State private var microphones: [RecordingMicrophone] = []
    @State private var microphoneAccess = RecordingMicrophoneAccess.granted

    /// `shared` in the app; tests render the page with a service on their own preferences.
    init(service: ScreenRecorderService = .shared) {
        self.service = service
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                PocketPageHeading(title: "Ekran Kaydı",
                                  subtitle: "İmlecin bulunduğu ekranı, seçtiğin bir alanı ya da tek bir pencereyi sistem sesi ve istersen mikrofonla birlikte kaydet; ⇧⌘5’in kaydedemediği sesi de alır.",
                                  icon: "record.circle") {
                    HStack(spacing: PocketSpacing.m) {
                        Picker("Ne kaydedilsin", selection: $service.settings.scope) {
                            Text("Tam ekran").tag(ScreenRecordingSettings.Scope.display)
                            Text("Alan").tag(ScreenRecordingSettings.Scope.area)
                            Text("Pencere").tag(ScreenRecordingSettings.Scope.window)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        .controlSize(.large)
                        .disabled(service.isRecording || service.transitioning)
                        Button { Task { await service.toggle() } } label: {
                            Label(service.isRecording ? "Durdur" : "Kaydı başlat", systemImage: service.isRecording ? "stop.fill" : "record.circle")
                        }
                        .buttonStyle(.pocketPrimary)
                        .controlSize(.large)
                        .disabled(service.transitioning)
                    }
                }
                if !captureAllowed {
                    VStack(alignment: .leading, spacing: PocketSpacing.s) {
                        PocketMessage("Kayıt için Ekran Kaydı izni gerekli. İzin verdikten sonra MacPocket’e dön.", tone: .warning)
                        Button("Ekran Kaydı İznini Aç…") {
                            NSWorkspace.shared.open(OnboardingPermission.screenRecording.settingsURL())
                        }
                    }
                }
                if service.settings.recordsMicrophone, microphoneAccess == .denied {
                    VStack(alignment: .leading, spacing: PocketSpacing.s) {
                        PocketMessage("Mikrofon izni kapalı; açana kadar mikrofonla kayıt başlamaz.", tone: .warning)
                        if let url = RecordingMicrophoneAccess.settingsURL {
                            Button("Mikrofon İznini Aç…") { NSWorkspace.shared.open(url) }
                        }
                    }
                }
                if let message = service.message { PocketMessage(message, tone: .warning) }
                if let progress = service.gifProgress {
                    gifProgressRow(progress)
                } else if service.transitioning {
                    PocketProgressRow(message: service.isSaving ? "Kayıt dosyası tamamlanıyor…" : "Kayıt hazırlanıyor…")
                }
                if let start = service.startedAt {
                    HStack(spacing: PocketSpacing.m) {
                        Circle().fill(.red).frame(width: 10, height: 10)
                        Text("Kaydediliyor").font(.headline)
                        Text(timerInterval: start...Date.distantFuture, countsDown: false).monospacedDigit()
                    }
                    .pocketCard()
                }
                VStack(alignment: .leading, spacing: PocketSpacing.m) {
                    PocketSectionHeader("Ayarlar", icon: "slider.horizontal.3")
                    VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                        Picker("Dosya türü", selection: $service.settings.output) {
                            Text("Video").tag(ScreenRecordingSettings.Output.video)
                            Text(verbatim: "GIF").tag(ScreenRecordingSettings.Output.gif)
                        }
                        .pickerStyle(.segmented)
                        .fixedSize()
                        if isGIF {
                            Text("GIF sessizdir: ses ve mikrofon kaydedilmez. Kayıt bitince en fazla \(RecordingGIFPlan.maximumWidth) piksel genişlikte, saniyede \(RecordingGIFPlan.framesPerSecond) kareyle hazırlanır ve sürekli döner.")
                                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Toggle("Sistem sesini kaydet", isOn: $service.settings.systemAudio)
                        .disabled(isGIF)
                    Toggle("Mikrofonu kaydet", isOn: $service.settings.microphone)
                        .disabled(isGIF)
                    Picker("Mikrofon", selection: $service.settings.microphoneID) {
                        Text("Sistem mikrofonu").tag(String?.none)
                        ForEach(microphones) { Text($0.name).tag(Optional($0.id)) }
                        if let chosen = service.settings.microphoneID, !microphones.contains(where: { $0.id == chosen }) {
                            Text("Bağlı olmayan mikrofon").tag(Optional(chosen))
                        }
                    }
                    .fixedSize()
                    .pocketMenuPicker()
                    .disabled(!service.settings.recordsMicrophone)
                    Toggle("İmleci göster", isOn: $service.settings.showCursor)
                    Toggle("Tıklamaları göster", isOn: $service.settings.showClicks)
                    HStack(spacing: PocketSpacing.xl) {
                        Picker("Kare hızı", selection: $service.settings.framesPerSecond) {
                            ForEach(ScreenRecordingSettings.frameRateChoices, id: \.self) { Text("\($0) kare/sn").tag($0) }
                        }
                        .fixedSize()
                            .pocketMenuPicker()
                            .disabled(isGIF)
                        Picker("Biçim", selection: $service.settings.codec) {
                            Text("HEVC (küçük dosya)").tag(ScreenRecordingSettings.Codec.hevc)
                            Text("H.264 (her yerde açılır)").tag(ScreenRecordingSettings.Codec.h264)
                        }
                        .fixedSize()
                            .pocketMenuPicker()
                            .disabled(isGIF)
                    }
                    LabeledContent("Kayıt klasörü") {
                        HStack {
                            Text(service.folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).foregroundStyle(.secondary).lineLimit(1)
                            Button("Değiştir…") { service.chooseFolder() }
                        }
                    }
                    LabeledContent("Başlat / durdur") {
                        KeyComboRecorder(combo: $service.settings.shortcut, allowsClearing: true, recording: { service.recordingShortcut = $0 })
                    }
                }
                .disabled(service.isRecording || service.transitioning)
                .frame(maxWidth: .infinity, alignment: .leading)
                .pocketCard()
                if let file = service.lastFile {
                    HStack {
                        Image(systemName: "film")
                        Text(file.lastPathComponent).lineLimit(1)
                        Spacer()
                        Button("Finder’da göster") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                        Button("Aç") { NSWorkspace.shared.open(file) }
                    }
                    .pocketCard()
                }
                Spacer(minLength: 0)
            }
        }
        .pocketPage()
        .onAppear(perform: refreshDevicesAndAccess)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshDevicesAndAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in
            microphones = ScreenRecorderService.microphones()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in
            microphones = ScreenRecorderService.microphones()
        }
    }

    private var isGIF: Bool { service.settings.output == .gif }

    private func gifProgressRow(_ progress: Double) -> some View {
        HStack(spacing: PocketSpacing.m) {
            ProgressView(value: progress)
                .frame(maxWidth: 220)
                .accessibilityLabel("GIF hazırlanıyor")
            Text("GIF hazırlanıyor… \(progress, format: .percent.precision(.fractionLength(0)))")
                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            Spacer(minLength: 0)
            Button("Durdur") { service.cancelGIF() }
                .help("GIF yapmayı durdurur; kayıt video olarak saklanır.")
        }
    }

    /// Reads permission states without asking for any.
    private func refreshDevicesAndAccess() {
        captureAllowed = CGPreflightScreenCaptureAccess()
        microphoneAccess = ScreenRecorderService.microphoneAccess()
        microphones = ScreenRecorderService.microphones()
    }
}

#if DEBUG
extension ScreenRecorderService {
    var moduleDiagnosticResources: [String: Int] { ["recording": isRecording ? 1 : 0, "saving": isSaving ? 1 : 0] }
}
#endif
