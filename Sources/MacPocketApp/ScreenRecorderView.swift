import AppKit
import AVFoundation
import Combine
import MacPocketCore
import MacPocketUI
import ScreenCaptureKit
import SwiftUI
import MacPocketShared

/// Records the display under the pointer with ScreenCaptureKit including system audio and the
/// microphone if wanted, which the system's ⇧⌘5 recorder can't capture. MacPocket's own windows are left out.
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
    @Published private(set) var message: String?
    var recordingShortcut = false { didSet { registerShortcut() } }

    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var file: URL?
    /// Ends the saving state when the recording output never reports that the file is written.
    private var finishWait: Task<Void, Never>?
    /// Why macOS stopped the recording (Stop Sharing, a display unplugged, the screen locked); nil when the person did.
    private var systemStopReason: String?
    private static let finishLimit: Duration = .seconds(10)
    private lazy var hotKey = PocketGlobalHotKey(owner: .recorder) { [weak self] in Task { await self?.toggle() } }
    private let hud = RecordingHUD()
    private let defaults: UserDefaults
    private var settingsObserver: AnyCancellable?

    /// `shared` in the app; tests pass their own preferences.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = ScreenRecordingSettings.load(from: defaults)
        super.init()
        // Settings › Import and Reset write the preferences directly; this follows them, so the next edit does not
        // save the older copy over them. The service's own save reads back equal and changes nothing.
        settingsObserver = DefaultsKeyObserver.shared.observe([ScreenRecordingSettings.storageKey], in: defaults) { [weak self] in
            guard let self else { return }
            let stored = ScreenRecordingSettings.load(from: self.defaults)
            if self.settings != stored { self.settings = stored }
        }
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
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let pointer = NSEvent.mouseLocation
            let screenID = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) }?
                .deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            guard let display = content.displays.first(where: { $0.displayID == screenID?.uint32Value }) ?? content.displays.first else {
                message = String(localized: "Kaydedilecek ekran bulunamadı.")
                return
            }
            let ownApps = content.applications.filter { $0.processID == getpid() }
            let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            let configuration = SCStreamConfiguration()
            let scale = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.displayID }?
                .backingScaleFactor ?? 2
            configuration.width = Int(Double(display.width) * scale)
            configuration.height = Int(Double(display.height) * scale)
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(settings.framesPerSecond))
            configuration.showsCursor = settings.showCursor
            configuration.capturesAudio = settings.systemAudio
            configuration.excludesCurrentProcessAudio = true
            configuration.captureMicrophone = settings.microphone
            if settings.microphone { configuration.microphoneCaptureDeviceID = microphone.deviceID }

            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = ScreenRecordingFiles.url(in: folder, at: Date(), prefix: String(localized: "Ekran Kaydı")) {
                FileManager.default.fileExists(atPath: $0.path)
            }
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
            try await stream.startCapture()
            guard output === recording else { return }
            let started = Date()
            startedAt = started
            message = settings.microphone && microphone == .missing
                ? String(localized: "Seçilen mikrofon bağlı değil; sistemin mikrofonu kaydediliyor.") : nil
            hud.show(startedAt: started, stop: { [weak self] in Task { await self?.stop() } })
        } catch {
            self.stream = nil
            output = nil
            self.file = nil
            message = String(localized: "Kayıt başlatılamadı: \(error.localizedDescription)")
        }
    }

    /// Asks for the microphone only when a recording with it starts, never when the page opens.
    private func microphoneAllowed() async -> Bool {
        switch RecordingMicrophoneAccess.step(wantsMicrophone: settings.microphone, access: Self.microphoneAccess()) {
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
        do {
            try await stream.stopCapture()
            // The delegate may already have reported the file during stopCapture; then there is nothing to wait for.
            guard let finishing, output === finishing else { return }
            startedAt = nil
            // Keep the output and file alive until its delegate confirms that writing finished.
            waitForFile(finishing)
        } catch {
            guard let finishing, output === finishing else { return }
            message = String(localized: "Kayıt tamamlanamadı: \(error.localizedDescription)")
            self.stream = nil
            output = nil
            file = nil
            startedAt = nil
            transitioning = false
            isSaving = false
        }
    }

    /// macOS stopped the stream: the recording output may or may not report the file, so the wait is bounded.
    private func streamStopped(_ stopped: ObjectIdentifier, reason: String) {
        guard let stream, ObjectIdentifier(stream) == stopped, let output, !transitioning else { return }
        systemStopReason = reason
        hud.hide()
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
        let activeStream = stream
        let finishedFile = file
        stream = nil
        output = nil
        file = nil
        startedAt = nil
        transitioning = false
        isSaving = false
        hud.hide()
        let fileExists = finishedFile.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        switch RecordingOutcome(failure: failure, fileExists: fileExists, writerConfirmed: writerConfirmed, stopReason: stopReason) {
        case .failed(let reason):
            message = String(localized: "Kayıt tamamlanamadı: \(reason)")
        case .saved(let stopReason):
            message = stopReason.map { String(localized: "macOS kaydı durdurdu: \($0). Kaydedilen kısım dosyada.") }
            lastFile = finishedFile
            if let finishedFile { PocketToast.show(String(localized: "Kayıt kaydedildi: \(finishedFile.lastPathComponent)"), symbol: "record.circle") }
        case .mayBeIncomplete:
            // The file is there, but the writer never said it closed it: offer it without calling it saved.
            lastFile = finishedFile
            message = String(localized: "Kayıt dosyası kapanmadan kayıt bitti; dosya eksik olabilir.")
            PocketToast.show(message ?? "", symbol: "exclamationmark.triangle")
        case .missing:
            message = String(localized: "Kayıt dosyası bulunamadı. Kayıt klasörünü kontrol et.")
        }
        try? await activeStream?.stopCapture()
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
    @ObservedObject private var service = ScreenRecorderService.shared
    // The preflight is a cheap in-process check; starting from it avoids flashing the permission banner.
    @State private var captureAllowed = CGPreflightScreenCaptureAccess()
    @State private var microphones: [RecordingMicrophone] = []
    @State private var microphoneAccess = RecordingMicrophoneAccess.granted

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                PocketPageHeading(title: "Ekran Kaydı",
                                  subtitle: "İmlecin bulunduğu ekranı sistem sesi ve istersen mikrofonla birlikte kaydet; ⇧⌘5’in kaydedemediği sesi de alır.",
                                  icon: "record.circle") {
                    Button { Task { await service.toggle() } } label: {
                        Label(service.isRecording ? "Durdur" : "Kaydı başlat", systemImage: service.isRecording ? "stop.fill" : "record.circle")
                    }
                    .buttonStyle(.pocketPrimary)
                    .controlSize(.large)
                    .disabled(service.transitioning)
                }
                if !captureAllowed {
                    VStack(alignment: .leading, spacing: PocketSpacing.s) {
                        PocketMessage("Kayıt için Ekran Kaydı izni gerekli. İzin verdikten sonra MacPocket’e dön.", tone: .warning)
                        Button("Ekran Kaydı İznini Aç…") {
                            NSWorkspace.shared.open(OnboardingPermission.screenRecording.settingsURL())
                        }
                    }
                }
                if service.settings.microphone, microphoneAccess == .denied {
                    VStack(alignment: .leading, spacing: PocketSpacing.s) {
                        PocketMessage("Mikrofon izni kapalı; açana kadar mikrofonla kayıt başlamaz.", tone: .warning)
                        if let url = RecordingMicrophoneAccess.settingsURL {
                            Button("Mikrofon İznini Aç…") { NSWorkspace.shared.open(url) }
                        }
                    }
                }
                if let message = service.message { PocketMessage(message, tone: .warning) }
                if service.transitioning {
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
                    Toggle("Sistem sesini kaydet", isOn: $service.settings.systemAudio)
                    Toggle("Mikrofonu kaydet", isOn: $service.settings.microphone)
                    Picker("Mikrofon", selection: $service.settings.microphoneID) {
                        Text("Sistem mikrofonu").tag(String?.none)
                        ForEach(microphones) { Text($0.name).tag(Optional($0.id)) }
                        if let chosen = service.settings.microphoneID, !microphones.contains(where: { $0.id == chosen }) {
                            Text("Bağlı olmayan mikrofon").tag(Optional(chosen))
                        }
                    }
                    .fixedSize()
                    .pocketMenuPicker()
                    .disabled(!service.settings.microphone)
                    Toggle("İmleci göster", isOn: $service.settings.showCursor)
                    HStack(spacing: PocketSpacing.xl) {
                        Picker("Kare hızı", selection: $service.settings.framesPerSecond) {
                            ForEach(ScreenRecordingSettings.frameRateChoices, id: \.self) { Text("\($0) kare/sn").tag($0) }
                        }
                        .fixedSize()
                            .pocketMenuPicker()
                        Picker("Biçim", selection: $service.settings.codec) {
                            Text("HEVC (küçük dosya)").tag(ScreenRecordingSettings.Codec.hevc)
                            Text("H.264 (her yerde açılır)").tag(ScreenRecordingSettings.Codec.h264)
                        }
                        .fixedSize()
                            .pocketMenuPicker()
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
