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

    private(set) var active: [String: Recording] = [:]
    /// Told when a recording ends without being stopped here (maximum length reached, simulator shut down).
    @ObservationIgnored var endedOnItsOwn: ((Recording) -> Void)?

    @ObservationIgnored private let makeStarter: @Sendable () async -> (any SimulatorRecordingStarting)?
    @ObservationIgnored private var starter: (any SimulatorRecordingStarting)?
    @ObservationIgnored private let busy: (Bool) -> Void

    init(makeStarter: @escaping @Sendable () async -> (any SimulatorRecordingStarting)? = {
             await SimctlRecordingStarter.locate().map(SimctlRecordingStarter.init(simctl:))
         },
         busy: @escaping (Bool) -> Void = { running in
             if running { PocketOperationState.shared.begin(.screenRecording) } else { PocketOperationState.shared.end(.screenRecording) }
         }) {
        self.makeStarter = makeStarter
        self.busy = busy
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
            handle = try starter.start(udid: udid, outputPath: path, maximumDuration: SimulatorRecordingFile.maximumDuration) { [weak self] in
                Task { @MainActor in self?.exited(udid: udid, path: path) }
            }
        } catch {
            throw .failed(error.localizedDescription)
        }
        let recording = Recording(udid: udid, deviceName: device.name, path: path, started: now, handle: handle)
        active[udid] = recording
        busy(true)
        return recording
    }

    /// Stops the recording and waits for simctl to finish the file. Nil when nothing was recording.
    func stop(_ udid: String) async -> (recording: Recording, finished: Bool)? {
        guard let recording = active.removeValue(forKey: udid) else { return nil }
        busy(false)
        let finished = await recording.handle.stop(grace: SimulatorRecordingFile.stopGrace)
        return (recording, finished)
    }

    /// At quit: every recording is stopped and given a moment to finish its file.
    func stopAllNow() {
        let recordings = Array(active.values)
        active = [:]
        for recording in recordings {
            busy(false)
            _ = recording.handle.stopNow(grace: 3)
        }
    }

    private func exited(udid: String, path: String) {
        // A recording stopped here was removed before simctl exited.
        guard let recording = active[udid], recording.path == path else { return }
        active[udid] = nil
        busy(false)
        endedOnItsOwn?(recording)
    }
}
