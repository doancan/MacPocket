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
    /// Set while recording, paused or not.
    @Published private(set) var clock: RecordingClock? { didSet { reportBusy() } }
    /// Whether this recording is registered with the quit guard and the update cue (`PocketOperationState`).
    private var reportedBusy = false
    @Published private(set) var lastFile: URL?
    /// 0…1 while a finished recording is being turned into a GIF.
    @Published private(set) var gifProgress: Double?
    /// The GIF is made from a video that is already saved, which stays where it is whatever happens.
    private(set) var gifIsFromSavedVideo = false
    @Published private(set) var message: String?
    var recordingShortcut = false { didSet { registerShortcut() } }

    private var stream: SCStream?
    private var writer: ScreenRecordingWriter?
    /// Held here: the stream keeps its outputs only weakly.
    private var streamOutput: ScreenRecordingStreamOutput?
    private var file: URL?
    /// Where the GIF goes when the recording is saved as one; `file` is then a video in the temporary folder.
    private var gifFile: URL?
    private var gifExport: Task<Result<Void, any Error>, Never>?
    private var gifCancelled = false
    /// System sound and the microphone are both recorded: their two tracks are mixed into one when the file is done.
    private var mixesSound = false
    /// The Mac is logging out or shutting down: there is no time to make a GIF, so the video is kept instead.
    private var quitting = false
    /// Why macOS stopped the recording (Stop Sharing, a display unplugged, the screen locked); nil when the person did.
    private var systemStopReason: String?
    /// The recorded window closed, so the recording ended early.
    private var recordedWindowClosed = false
    private lazy var hotKey = PocketGlobalHotKey(owner: .recorder) { [weak self] in Task { await self?.toggle() } }
    private let hud = RecordingHUD()
    private let areaFrame = RecordingAreaFrame()
    private let windowWatch = RecordedWindowWatch()
    private let defaults: UserDefaults
    /// Takes a video the recordings folder can't: that folder is on a disk that was ejected, say.
    private let fallbackFolder: URL
    private let edges: ScreenRecorderEdges
    private var settingsObserver: AnyCancellable?
    /// Set by the recorder page while its window can be seen.
    var pageVisible = false
    /// Whether the person was looking at the page when the start began; the picker covers it meanwhile.
    private var startedOnPage = false

    /// `shared` in the app; tests pass their own preferences, fallback folder and system edges.
    init(defaults: UserDefaults = .standard, fallbackFolder: URL = ScreenRecorderService.moviesFolder, edges: ScreenRecorderEdges = .system) {
        self.defaults = defaults
        self.fallbackFolder = fallbackFolder
        self.edges = edges
        settings = ScreenRecordingSettings.load(from: defaults)
        super.init()
        // Settings › Import and Reset write the preferences directly; this follows them, so the next edit does not
        // save the older copy over them. The service's own save reads back equal and changes nothing.
        settingsObserver = DefaultsKeyObserver.shared.follow([ScreenRecordingSettings.storageKey], in: defaults, into: self, \.settings,
                                                             load: ScreenRecordingSettings.load(from:))
    }

    var isRecording: Bool { clock != nil }
    var isPaused: Bool { clock?.isPaused ?? false }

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
        settings.folder.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Self.moviesFolder
    }

    nonisolated static var moviesFolder: URL { FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0] }

    func toggle() async {
        isRecording ? await stop() : await begin()
    }

    func begin() async {
        guard moduleRunning, !isRecording, !transitioning, writer == nil else { return }
        transitioning = true
        defer { transitioning = false }
        // A logout that was cancelled while a GIF was being made must not turn this recording into a video.
        quitting = false
        // An earlier notice would sit on the recording controls.
        edges.notifier.dismiss()
        startedOnPage = isPageInFront
        guard edges.captureAccess() else {
            reportStartFailure(String(localized: "Kayıt için MacPocket’e Ekran Kaydı izni ver; sonra tekrar dene."))
            return
        }
        guard await microphoneAllowed() else {
            reportStartFailure(String(localized: "Mikrofon izni kapalı. Mikrofon iznini aç ya da mikrofon kaydını kapat."))
            return
        }
        let microphone = RecordingMicrophone.resolve(chosen: settings.microphoneID, available: Self.microphones())
        do {
            // Esc in the picker starts nothing and says nothing.
            guard let target = try await edges.pickTarget(settings.scope), moduleRunning else { return }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let plan: RecordingCapturePlan
            switch RecordingCapturePlan.plan(for: target, displayMetrics: Self.displayMetrics) {
            case .success(let planned): plan = planned
            case .failure(.noDisplay):
                reportStartFailure(String(localized: "Kaydedilecek ekran bulunamadı."))
                return
            case .failure(.areaTooSmall):
                reportStartFailure(String(localized: "Seçilen alan kayıt için çok küçük; en az 64 × 64 piksellik bir alan seç."))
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
            let writer = try ScreenRecordingWriter(url: file, codec: settings.codec, width: configuration.width, height: configuration.height,
                                                   framesPerSecond: settings.framesPerSecond, systemAudio: settings.recordsSystemAudio,
                                                   microphone: settings.recordsMicrophone) { [weak self] _ in
                Task { @MainActor in self?.writerFailed() }
            }
            let streamOutput = ScreenRecordingStreamOutput(writer: writer)
            let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
            try stream.addStreamOutput(streamOutput, type: .screen, sampleHandlerQueue: writer.queue)
            if settings.recordsSystemAudio { try stream.addStreamOutput(streamOutput, type: .audio, sampleHandlerQueue: writer.queue) }
            if settings.recordsMicrophone { try stream.addStreamOutput(streamOutput, type: .microphone, sampleHandlerQueue: writer.queue) }
            self.stream = stream
            self.writer = writer
            self.streamOutput = streamOutput
            self.file = file
            self.gifFile = gifFile
            mixesSound = settings.recordsSystemAudio && settings.recordsMicrophone
            try await stream.startCapture()
            guard self.writer === writer else { return }
            clock = RecordingClock(startedAt: Date())
            // A failure while the capture was starting found no recording to stop then.
            if await writer.hasFailed() { Task { await stop() } }
            message = settings.recordsMicrophone && microphone == .missing
                ? String(localized: "Seçilen mikrofon bağlı değil; sistemin mikrofonu kaydediliyor.") : nil
            hud.show(for: self)
            showIndicator(for: plan)
        } catch {
            self.stream = nil
            writer = nil
            streamOutput = nil
            self.file = nil
            self.gifFile = nil
            hideIndicator()
            // A cancelled pick starts nothing and needs no message.
            if !(error is CancellationError) { reportStartFailure(String(localized: "Kayıt başlatılamadı: \(error.localizedDescription)")) }
        }
    }

    /// Whether the person is looking at the recorder page, which shows `message` itself.
    private var isPageInFront: Bool { pageVisible && edges.appIsActive() }

    /// Says why nothing is recorded once: on the page when the start came from there, else over the app in use.
    private func reportStartFailure(_ text: String) {
        message = text
        if !startedOnPage { edges.notifier.show(.failure(text)) }
    }

    private func report(_ end: RecordingEndReport) {
        message = end.message
        if let notice = end.notice { edges.notifier.show(notice) }
    }

    /// The display under the pointer, or what the person picks on the frozen screens for an area or a window.
    static func chooseTarget(for scope: ScreenRecordingSettings.Scope) async throws -> RecordingTarget? {
        switch scope {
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
                reportStartFailure(String(localized: "Kaydedilecek ekran bulunamadı."))
                return nil
            }
            let scale = Self.displayMetrics(display.displayID)?.scale ?? 2
            configuration.width = Int(Double(display.width) * scale)
            configuration.height = Int(Double(display.height) * scale)
            return SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        case .area(let id, let geometry):
            guard let display = content.displays.first(where: { $0.displayID == id }) else {
                reportStartFailure(String(localized: "Kaydedilecek ekran bulunamadı."))
                return nil
            }
            configuration.sourceRect = geometry.sourceRect
            configuration.width = geometry.width
            configuration.height = geometry.height
            return SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        case .window(let id):
            guard let window = content.windows.first(where: { $0.windowID == id }) else {
                reportStartFailure(String(localized: "Seçilen pencere artık açık değil."))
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
        guard let stream, let writer, !transitioning else { return }
        let stoppedAt = Self.captureClockNow()
        transitioning = true
        isSaving = true
        // The time stops with the recording, not when the file is done.
        clock = nil
        hud.hide()
        hideIndicator()
        do {
            nonisolated(unsafe) let stopping = stream
            try await withStallLimit(Self.streamStopLimit, progress: { 0 }) { try await stopping.stopCapture() }
        } catch {
            // The stream may already have ended (with its window, say), so stopping it fails, or never answer. What was captured up
            // to the stop is in the writer either way, and its result decides what the person is told.
        }
        await recordingFinished(writer, stoppedAt: stoppedAt)
    }

    /// Pauses a running recording or resumes a paused one. The time paused is left out of the file.
    func togglePause() {
        guard var clock, let writer, !transitioning else { return }
        if clock.isPaused {
            writer.resume(at: Self.captureClockNow())
            clock.resume(at: Date())
        } else {
            writer.pause(at: Self.captureClockNow())
            clock.pause(at: Date())
        }
        self.clock = clock
    }

    /// How long the stream gets to stop before the file is closed without its answer.
    private static let streamStopLimit = Duration.seconds(10)

    /// The clock ScreenCaptureKit stamps its samples with.
    private static func captureClockNow() -> CMTime {
        CMClockGetTime(CMClockGetHostTimeClock())
    }

    /// Writing failed during the recording (the disk is full, say): stop, and the writer's error is reported.
    private func writerFailed() {
        guard isRecording, !transitioning else { return }
        Task { await stop() }
    }

    /// macOS stopped the stream at `stoppedAt` on the capture clock; a still screen until then is still recorded.
    private func streamStopped(_ stopped: ObjectIdentifier, at stoppedAt: CMTime, reason: String) async {
        guard let stream, ObjectIdentifier(stream) == stopped, let writer, !transitioning else { return }
        systemStopReason = reason
        // The watch may have noticed first; it no longer names the window then.
        recordedWindowClosed = recordedWindowClosed || windowWatch.watchedWindowIsGone
        hud.hide()
        hideIndicator()
        transitioning = true
        isSaving = true
        clock = nil
        await recordingFinished(writer, stoppedAt: stoppedAt)
    }

    /// Every way a recording ends comes here: the writer closes the file, and the outcome decides what is kept.
    private func recordingFinished(_ finishing: ScreenRecordingWriter, stoppedAt: CMTime?) async {
        guard writer === finishing else { return }
        var failure: String?
        if case .failure(let error) = await finishing.finish(stoppedAt: stoppedAt) { failure = error.localizedDescription }
        // Two sound tracks become one, as players and upload sites expect; if that fails, both tracks stay.
        var mixNote: String?
        if failure == nil, mixesSound {
            do {
                try await ScreenRecordingAudioMixdown.mixSoundTracks(of: finishing.url)
            } catch {
                mixNote = String(localized: "Sistem sesi ve mikrofon tek ses kanalında birleştirilemedi; dosyada ayrı kanallarda: \(error.localizedDescription)")
            }
        }
        let stopReason = systemStopReason
        systemStopReason = nil
        let windowClosed = recordedWindowClosed
        recordedWindowClosed = false
        let finishedFile = file
        let gifFile = gifFile
        stream = nil
        writer = nil
        streamOutput = nil
        file = nil
        self.gifFile = nil
        clock = nil
        hud.hide()
        hideIndicator()
        let fileExists = finishedFile.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let outcome = RecordingOutcome(failure: failure, fileExists: fileExists, stopReason: stopReason)
        let quitting = self.quitting
        self.quitting = false
        // The file the person gets: the recording itself, or for a GIF the video it is made from, moved next to where
        // the GIF would have gone whenever no GIF is made.
        var kept = finishedFile
        var placeNote: String?
        if let gifFile, let finishedFile {
            switch GIFRecordingStep(outcome: outcome, quitting: quitting) {
            case .makeGIF:
                transitioning = true
                isSaving = true
                await makeGIF(from: finishedFile, to: gifFile, note: Self.endNote(windowClosed: windowClosed, stopReason: stopReason))
                return
            case .keepVideo:
                // A failed recording may have left no file to keep.
                guard fileExists else { break }
                let video = Self.keepVideo(finishedFile, insteadOf: gifFile, fallback: fallbackFolder)
                kept = video
                placeNote = Self.placeNote(for: video, insteadOf: gifFile)
            case .nothingToKeep:
                kept = nil
            }
        }
        transitioning = false
        isSaving = false
        if fileExists, let kept { lastFile = kept }
        // After a failure nothing promises that the recorded part is in the file.
        let endNote = failure == nil ? Self.endNote(windowClosed: windowClosed, stopReason: stopReason) : nil
        let notes = [endNote, mixNote, placeNote].compactMap { $0 }
        report(RecordingEndReport(outcome: outcome, file: fileExists ? kept : nil, notes: notes, pageInFront: isPageInFront))
    }

    /// Why the recording ended when the person didn't stop it; nil when they did.
    private static func endNote(windowClosed: Bool, stopReason: String?) -> String? {
        windowClosed
            ? String(localized: "Kaydedilen pencere kapandığı için kayıt durdu. O ana kadar kaydedilen kısım dosyada.")
            : stopReason.map { String(localized: "macOS kaydı durdurdu: \($0). Kaydedilen kısım dosyada.") }
    }

    /// Turns the recorded video into the GIF off the main actor. Stopped or failed, the recording is kept as a video
    /// next to where the GIF would have gone, never thrown away.
    func makeGIF(from video: URL, to gif: URL, note: String?) async {
        let (result, cancelled) = await exportGIF(from: video, to: gif)
        switch result {
        case .success:
            try? FileManager.default.removeItem(at: video)
            lastFile = gif
            report(RecordingEndReport(outcome: .saved(stopReason: nil), file: gif, notes: [note].compactMap { $0 }, pageInFront: isPageInFront))
        case .failure(let error):
            let kept = Self.keepVideo(video, insteadOf: gif, fallback: fallbackFolder)
            // The name is enough in the recordings folder; anywhere else the person needs the place too.
            let place = Self.isBeside(gif, kept) ? kept.lastPathComponent : Self.shownPath(kept)
            lastFile = kept
            if cancelled {
                // The person stopped it on the page, or the Mac is quitting: nothing to announce over other apps.
                message = String(localized: "GIF oluşturma durduruldu; kayıt video olarak saklandı: \(place)")
            } else {
                let text = String(localized: "GIF oluşturulamadı (\(error.localizedDescription)); kayıt video olarak saklandı: \(place)")
                message = text
                if !isPageInFront { edges.notifier.show(.failure(text, file: kept)) }
            }
        }
    }

    /// Whether the last recording is a video a GIF can be made from.
    var lastFileIsVideo: Bool { lastFile?.pathExtension == ScreenRecordingSettings.Output.video.fileExtension }

    /// Makes a GIF next to the last recorded video and leaves the video alone. Stopped, nothing changes.
    func makeGIFFromLastVideo() async {
        guard lastFileIsVideo, let video = lastFile, !isRecording, !transitioning else { return }
        let gif = ScreenRecordingFiles.unused(video.deletingPathExtension().lastPathComponent, in: video.deletingLastPathComponent(),
                                              fileExtension: ScreenRecordingSettings.Output.gif.fileExtension) {
            FileManager.default.fileExists(atPath: $0.path)
        }
        message = nil
        gifIsFromSavedVideo = true
        defer { gifIsFromSavedVideo = false }
        let (result, cancelled) = await exportGIF(from: video, to: gif)
        switch result {
        case .success:
            lastFile = gif
            report(RecordingEndReport(outcome: .saved(stopReason: nil), file: gif, notes: [], pageInFront: isPageInFront))
        case .failure(let error):
            guard !cancelled else { return }
            let text = String(localized: "GIF oluşturulamadı: \(error.localizedDescription)")
            message = text
            if !isPageInFront { edges.notifier.show(.failure(text)) }
        }
    }

    /// Writes the GIF, showing its progress; on failure nothing is left at `gif`. `cancelled` says the person stopped it.
    private func exportGIF(from video: URL, to gif: URL) async -> (result: Result<Void, any Error>, cancelled: Bool) {
        transitioning = true
        isSaving = true
        gifProgress = 0
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor in self?.showGIFProgress(fraction) }
        }
        let export = Task.detached(priority: .userInitiated) { () -> Result<Void, any Error> in
            do {
                let frames = ProgressCount()
                try await withStallLimit(ScreenRecordingGIFExport.stallLimit, progress: { frames.count }) {
                    try await ScreenRecordingGIFExport.export(video: video, to: gif) { fraction in
                        frames.add()
                        report(fraction)
                    }
                }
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
        return (result, cancelled)
    }

    /// Updates can arrive out of order; the bar only moves forward, and not after the GIF is done.
    private func showGIFProgress(_ fraction: Double) {
        guard let shown = gifProgress, fraction > shown else { return }
        gifProgress = fraction
    }

    /// Stops making the GIF; the recording stays a video.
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

    /// Moves a recorded video from the temporary folder to the recordings folder, named like the GIF it was for, or
    /// to `fallback` when that folder can't take it. Returns where the video is now: its old place if neither can.
    static func keepVideo(_ video: URL, insteadOf gif: URL, fallback: URL) -> URL {
        for folder in [gif.deletingLastPathComponent(), fallback] {
            let destination = ScreenRecordingFiles.unused(gif.deletingPathExtension().lastPathComponent, in: folder,
                                                          fileExtension: ScreenRecordingSettings.Output.video.fileExtension) {
                FileManager.default.fileExists(atPath: $0.path)
            }
            do {
                // Only the fallback is made: the folder of an ejected disk would be made on this one.
                if folder == fallback { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
                try FileManager.default.moveItem(at: video, to: destination)
                return destination
            } catch {
                continue
            }
        }
        return video
    }

    /// Where a video is that could not go next to `gif`; nil when it is there.
    private static func placeNote(for video: URL, insteadOf gif: URL) -> String? {
        isBeside(gif, video) ? nil : String(localized: "Kayıt klasörüne ulaşılamadı; video burada: \(shownPath(video))")
    }

    private static func isBeside(_ one: URL, _ other: URL) -> Bool {
        one.deletingLastPathComponent().standardizedFileURL.path == other.deletingLastPathComponent().standardizedFileURL.path
    }

    private static func shownPath(_ file: URL) -> String { (file.path as NSString).abbreviatingWithTildeInPath }

    /// The recordings folder, made first when it is missing; nil with a message when it can't be.
    func folderToOpen() -> URL? {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            message = String(localized: "Kayıt klasörü açılamadı: \(error.localizedDescription)")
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
    /// Keep the recorded video in the recordings folder: the Mac is quitting, or the recording failed, so a GIF made
    /// from it could lose what was recorded.
    case keepVideo
    case nothingToKeep

    init(outcome: RecordingOutcome, quitting: Bool) {
        switch outcome {
        case .saved: self = quitting ? .keepVideo : .makeGIF
        case .failed: self = .keepVideo
        case .missing: self = .nothingToKeep
        }
    }
}

/// How a recording ended, from what the writer reported and what is on disk.
enum RecordingOutcome: Equatable {
    case failed(String)
    /// Written and closed; the reason is set when macOS stopped the stream.
    case saved(stopReason: String?)
    case missing

    init(failure: String?, fileExists: Bool, stopReason: String?) {
        if let failure { self = .failed(failure) }
        else if !fileExists { self = .missing }
        else { self = .saved(stopReason: stopReason) }
    }
}

extension ScreenRecorderService: SCStreamDelegate {
    /// Stop Sharing in the menu bar, the recorded display unplugged, the screen locked or the permission revoked.
    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        // The sentence it goes into adds its own full stop.
        let reason = error.localizedDescription.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let identity = ObjectIdentifier(stream)
        let stoppedAt = CMClockGetTime(CMClockGetHostTimeClock())
        Task { @MainActor in await self.streamStopped(identity, at: stoppedAt, reason: reason) }
    }
}

/// Hands ScreenCaptureKit's samples to the writer, on the writer's queue. Screen samples without a complete frame
/// (the screen didn't change, or the stream is starting or ending) carry no picture and are skipped.
final class ScreenRecordingStreamOutput: NSObject, SCStreamOutput {
    private let writer: ScreenRecordingWriter

    init(writer: ScreenRecordingWriter) {
        self.writer = writer
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen:
            guard Self.isCompleteFrame(sampleBuffer) else { return }
            writer.append(sampleBuffer, to: .video)
        case .audio:
            writer.append(sampleBuffer, to: .systemAudio)
        case .microphone:
            writer.append(sampleBuffer, to: .microphone)
        @unknown default:
            return
        }
    }

    private static func isCompleteFrame(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int else { return false }
        return SCFrameStatus(rawValue: raw) == .complete
    }
}

/// Recorded time, pause and stop, top centre; left out of the recording with the rest of MacPocket.
@MainActor
final class RecordingHUD {
    private var panel: NSPanel?

    func show(for service: ScreenRecorderService) {
        let panel = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = NSHostingView(rootView: RecordingHUDView(service: service))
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
    @ObservedObject var service: ScreenRecorderService

    var body: some View {
        RecordingHUDContent(clock: service.clock, togglePause: service.togglePause) { Task { await service.stop() } }
    }
}

struct RecordingHUDContent: View {
    let clock: RecordingClock?
    let togglePause: () -> Void
    let stop: () -> Void

    private var paused: Bool { clock?.isPaused ?? false }

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            if let clock {
                HStack(spacing: PocketSpacing.m) {
                    RecordingStateMark(paused: clock.isPaused)
                    RecordingTimer(clock: clock).font(.callout.weight(.semibold))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(clock.isPaused ? "Kayıt duraklatıldı" : "Kaydediliyor")
                .accessibilityValue(RecordingTimer(clock: clock).text)
            }
            Spacer(minLength: 0)
            // Plain on the glass HUD: a glass button here would be glass on glass.
            Button(action: togglePause) {
                Image(systemName: paused ? "play.fill" : "pause.fill").frame(width: 28, height: 28).contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .font(.callout.weight(.semibold))
            .help(paused ? "Kaydı sürdür" : "Kaydı duraklat")
            .accessibilityLabel(paused ? "Sürdür" : "Duraklat")
            // The words in the label color: red text is too faint on glass.
            Button(action: stop) {
                Label {
                    Text("Durdur").foregroundStyle(Color.primary)
                } icon: {
                    Image(systemName: "stop.fill").foregroundStyle(.red)
                }
                    .frame(height: 28).contentShape(.rect)
            }
            .buttonStyle(.borderless).font(.callout.weight(.semibold))
        }
        .padding(.horizontal, PocketSpacing.l)
        .frame(height: 46)
        .modifier(RecordingHUDSurface())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A red dot while recording, a pause sign while paused, so the state reads without the words.
private struct RecordingStateMark: View {
    let paused: Bool

    var body: some View {
        Group {
            if paused {
                Image(systemName: "pause.circle.fill").foregroundStyle(.orange).font(.callout)
            } else {
                Circle().fill(.red).frame(width: 10, height: 10)
            }
        }
        .frame(width: 16)
        .accessibilityHidden(true)
    }
}

/// The recorded time, without the pauses; it stands still while paused.
private struct RecordingTimer: View {
    let clock: RecordingClock

    var body: some View {
        text.monospacedDigit()
    }

    var text: Text {
        Text(timerInterval: clock.timerStart...Date.distantFuture, pauseTime: clock.pausedAt, countsDown: false)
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
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [scope, output, systemAudio, microphone, microphoneDevice, cursor, clicks, frameRate, codec, folder, shortcut]
    private static let scope = SettingsSearchItem("recorder.scope", section: "", title: "Ne kaydedilsin",
                                                  keywords: "area window display alan pencere tam ekran")
    private static let output = SettingsSearchItem("recorder.output", section: "Ayarlar", title: "Dosya türü",
                                                   keywords: "gif video mov mp4")
    private static let systemAudio = SettingsSearchItem("recorder.systemAudio", section: "Ayarlar", title: "Sistem sesini kaydet",
                                                        keywords: "audio sound")
    private static let microphone = SettingsSearchItem("recorder.microphone", section: "Ayarlar", title: "Mikrofonu kaydet",
                                                       keywords: "mic audio ses")
    private static let microphoneDevice = SettingsSearchItem("recorder.microphoneDevice", section: "Ayarlar", title: "Mikrofon",
                                                             keywords: "mic input giriş aygıtı")
    private static let cursor = SettingsSearchItem("recorder.cursor", section: "Ayarlar", title: "İmleci göster",
                                                   keywords: "pointer mouse fare")
    private static let clicks = SettingsSearchItem("recorder.clicks", section: "Ayarlar", title: "Tıklamaları göster",
                                                   keywords: "mouse clicks fare tıklama")
    private static let frameRate = SettingsSearchItem("recorder.frameRate", section: "Ayarlar", title: "Kare hızı", keywords: "fps")
    private static let codec = SettingsSearchItem("recorder.codec", section: "Ayarlar", title: "Biçim", keywords: "hevc h264 codec format")
    private static let folder = SettingsSearchItem("recorder.folder", section: "Ayarlar", title: "Kayıt klasörü",
                                                   keywords: "save location kaydetme yeri")
    private static let shortcut = SettingsSearchItem("recorder.shortcut", section: "Ayarlar", title: "Başlat / durdur",
                                                     keywords: "shortcut hotkey kısayol")

    @ObservedObject private var service: ScreenRecorderService
    // The preflight is a cheap in-process check; starting from it avoids flashing the permission banner.
    @State private var captureAllowed = CGPreflightScreenCaptureAccess()
    @State private var microphones: [RecordingMicrophone] = []
    @State private var microphoneAccess = RecordingMicrophoneAccess.granted
    /// The last recording can be moved or deleted in Finder meanwhile.
    @State private var lastFileExists = false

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
                        Picker(Self.scope.title, selection: $service.settings.scope) {
                            Text("Tam ekran").tag(ScreenRecordingSettings.Scope.display)
                            Text("Alan").tag(ScreenRecordingSettings.Scope.area)
                            Text("Pencere").tag(ScreenRecordingSettings.Scope.window)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        .controlSize(.large)
                        .disabled(service.isRecording || service.transitioning)
                        .settingsSearchAnchor(Self.scope)
                        if service.isRecording {
                            Button { service.togglePause() } label: {
                                Label(service.isPaused ? "Sürdür" : "Duraklat", systemImage: service.isPaused ? "play.fill" : "pause.fill")
                            }
                            .buttonStyle(.pocketSecondary)
                            .controlSize(.large)
                            .disabled(service.transitioning)
                        }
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
                if let clock = service.clock {
                    HStack(spacing: PocketSpacing.m) {
                        RecordingStateMark(paused: clock.isPaused)
                        Text(clock.isPaused ? "Duraklatıldı" : "Kaydediliyor").font(.headline)
                        RecordingTimer(clock: clock)
                    }
                    .accessibilityElement(children: .combine)
                    .pocketCard()
                }
                VStack(alignment: .leading, spacing: PocketSpacing.m) {
                    PocketSectionHeader("Ayarlar", icon: "slider.horizontal.3")
                    VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                        Picker(Self.output.title, selection: $service.settings.output) {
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
                    .settingsSearchAnchor(Self.output)
                    Toggle(Self.systemAudio.title, isOn: $service.settings.systemAudio)
                        .disabled(isGIF)
                        .settingsSearchAnchor(Self.systemAudio)
                    Toggle(Self.microphone.title, isOn: $service.settings.microphone)
                        .disabled(isGIF)
                        .settingsSearchAnchor(Self.microphone)
                    Picker(Self.microphoneDevice.title, selection: $service.settings.microphoneID) {
                        Text("Sistem mikrofonu").tag(String?.none)
                        ForEach(microphones) { Text($0.name).tag(Optional($0.id)) }
                        if let chosen = service.settings.microphoneID, !microphones.contains(where: { $0.id == chosen }) {
                            Text("Bağlı olmayan mikrofon").tag(Optional(chosen))
                        }
                    }
                    .fixedSize()
                    .pocketMenuPicker()
                    .disabled(!service.settings.recordsMicrophone)
                    .settingsSearchAnchor(Self.microphoneDevice)
                    Toggle(Self.cursor.title, isOn: $service.settings.showCursor)
                        .settingsSearchAnchor(Self.cursor)
                    Toggle(Self.clicks.title, isOn: $service.settings.showClicks)
                        .settingsSearchAnchor(Self.clicks)
                    HStack(spacing: PocketSpacing.xl) {
                        Picker(Self.frameRate.title, selection: $service.settings.framesPerSecond) {
                            ForEach(ScreenRecordingSettings.frameRateChoices, id: \.self) { Text("\($0) kare/sn").tag($0) }
                        }
                        .fixedSize()
                            .pocketMenuPicker()
                            .disabled(isGIF)
                            .settingsSearchAnchor(Self.frameRate)
                        Picker(Self.codec.title, selection: $service.settings.codec) {
                            Text("HEVC (küçük dosya)").tag(ScreenRecordingSettings.Codec.hevc)
                            Text("H.264 (her yerde açılır)").tag(ScreenRecordingSettings.Codec.h264)
                        }
                        .fixedSize()
                            .pocketMenuPicker()
                            .disabled(isGIF)
                            .settingsSearchAnchor(Self.codec)
                    }
                    LabeledContent(Self.folder.title) {
                        HStack {
                            Text(service.folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).foregroundStyle(.secondary).lineLimit(1)
                            Button("Değiştir…") { service.chooseFolder() }
                            Button { if let folder = service.folderToOpen() { NSWorkspace.shared.open(folder) } } label: {
                                Image(systemName: "arrow.up.forward.app")
                            }
                            .buttonStyle(.borderless)
                            .help("Klasörü aç")
                            .accessibilityLabel("Klasörü aç")
                        }
                    }
                    .settingsSearchAnchor(Self.folder)
                    LabeledContent(Self.shortcut.title) {
                        KeyComboRecorder(combo: $service.settings.shortcut, allowsClearing: true, recording: { service.recordingShortcut = $0 })
                    }
                    .settingsSearchAnchor(Self.shortcut)
                }
                .disabled(service.isRecording || service.transitioning)
                .frame(maxWidth: .infinity, alignment: .leading)
                .pocketCard()
                if let file = service.lastFile {
                    HStack {
                        Image(systemName: "film")
                        Text(file.lastPathComponent).lineLimit(1)
                        Spacer()
                        if service.lastFileIsVideo, lastFileExists {
                            Button("GIF Olarak Kaydet") { Task { await service.makeGIFFromLastVideo() } }
                                .disabled(service.isRecording || service.transitioning)
                        }
                        Button("Finder’da göster") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                        ShareLink("Paylaş…", item: file)
                            .labelStyle(.titleOnly)
                            .disabled(!lastFileExists || service.isSaving)
                        Button("Aç") { NSWorkspace.shared.open(file) }
                    }
                    .pocketCard()
                }
                Spacer(minLength: 0)
            }
        }
        .pocketPage()
        .background { MainWindowVisibility(changed: { service.pageVisible = $0 }) }
        .onAppear(perform: refreshDevicesAndAccess)
        .onChange(of: service.lastFile, initial: true) { checkLastFile() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshDevicesAndAccess()
            checkLastFile()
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
                .help(service.gifIsFromSavedVideo ? "GIF yapmayı durdurur; video olduğu gibi kalır." : "GIF yapmayı durdurur; kayıt video olarak saklanır.")
        }
    }

    private func checkLastFile() {
        lastFileExists = service.lastFile.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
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
