import AppKit
import MacPocketCore
import Observation

/// The simulator screen recordings running now. It lives as long as the app, not the Simülatörler tab: leaving the
/// page must not orphan a `simctl` that keeps writing. Quitting is held back while one runs (the screen recording
/// quit guard), and whatever still runs when the app ends is stopped so its file is finished.
@MainActor
@Observable
final class SimulatorRecordings {
    static let shared = SimulatorRecordings()

    struct Recording: Identifiable {
        let udid: String
        let deviceName: String
        let path: String
        let started: Date
        let handle: any SimulatorRecordingHandle
        var id: String { udid }
    }

    enum StartProblem: Error, Equatable {
        case alreadyRecording
        case toolMissing
        case failed(String)

        var message: String {
            switch self {
            case .alreadyRecording: String(localized: "Bu simülatör zaten kaydediliyor.")
            case .toolMissing: String(localized: "simctl bulunamadı. Xcode’u kur ve bir kez aç.")
            case .failed(let detail): String(localized: "Kayıt başlatılamadı: \(detail)")
            }
        }
    }

    /// A recording that ended without being stopped here: maximum length reached, simulator shut down, or a start
    /// simctl gave up on at once.
    struct Ended: Equatable {
        let deviceName: String
        /// simctl exited cleanly and the movie is on disk.
        let saved: Bool
        let id = UUID()
    }

    private(set) var active: [String: Recording] = [:]
    /// The last recording that ended on its own; the page turns it into a message.
    private(set) var lastEnded: Ended?

    @ObservationIgnored private let makeStarter: @Sendable () async -> (any SimulatorRecordingStarting)?
    @ObservationIgnored private var starter: (any SimulatorRecordingStarting)?
    @ObservationIgnored private let busy: (Bool) -> Void
    @ObservationIgnored private let fileExists: (String) -> Bool

    init(makeStarter: @escaping @Sendable () async -> (any SimulatorRecordingStarting)? = {
             await SimctlRecordingStarter.locate().map(SimctlRecordingStarter.init(simctl:))
         },
         busy: @escaping (Bool) -> Void = { running in
             if running { PocketOperationState.shared.begin(.screenRecording) } else { PocketOperationState.shared.end(.screenRecording) }
         },
         fileExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        self.makeStarter = makeStarter
        self.busy = busy
        self.fileExists = fileExists
    }

    func recording(_ udid: String) -> Recording? { active[udid] }

    /// Starts recording `device` into a movie on the Desktop.
    func start(_ device: SimulatorDevice, folder: String, now: Date = Date()) async throws(StartProblem) -> Recording {
        guard active[device.udid] == nil else { throw .alreadyRecording }
        if starter == nil { starter = await makeStarter() }
        guard let starter else { throw .toolMissing }
        // Checked again: another start may have run while simctl was being located.
        guard active[device.udid] == nil else { throw .alreadyRecording }
        let path = SimulatorRecordingFile.path(in: folder, deviceName: device.name, kind: "mov", date: now)
        let udid = device.udid
        let handle: any SimulatorRecordingHandle
        do {
            handle = try starter.start(udid: udid, outputPath: path, maximumDuration: SimulatorRecordingFile.maximumDuration) { [weak self] status in
                Task { @MainActor in self?.exited(udid: udid, path: path, status: status) }
            }
        } catch {
            throw .failed(error.localizedDescription)
        }
        let recording = Recording(udid: udid, deviceName: device.name, path: path, started: now, handle: handle)
        active[udid] = recording
        busy(true)
        return recording
    }

    /// Stops the recording and waits for simctl to finish the file; `saved` is true when it did and the movie is on
    /// disk. Nil when nothing was recording.
    func stop(_ udid: String) async -> (recording: Recording, saved: Bool)? {
        guard let recording = active.removeValue(forKey: udid) else { return nil }
        busy(false)
        let finished = await recording.handle.stop(grace: SimulatorRecordingFile.stopGrace)
        return (recording, finished && fileExists(recording.path))
    }

    /// At quit: every recording is stopped and given a moment to finish its file.
    func stopAllNow() {
        let recordings = Array(active.values)
        active = [:]
        // Every simctl gets its SIGINT first, so all finish their files in the same few seconds.
        recordings.forEach { $0.handle.interrupt() }
        let deadline = Date().addingTimeInterval(3)
        for recording in recordings {
            busy(false)
            _ = recording.handle.stopNow(grace: max(0, deadline.timeIntervalSinceNow))
        }
    }

    private func exited(udid: String, path: String, status: Int32) {
        // A recording stopped here was removed before simctl exited.
        guard let recording = active[udid], recording.path == path else { return }
        active[udid] = nil
        busy(false)
        lastEnded = Ended(deviceName: recording.deviceName, saved: status == 0 && fileExists(path))
    }
}
