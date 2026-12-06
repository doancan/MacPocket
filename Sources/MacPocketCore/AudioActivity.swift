import CoreAudio
import Darwin

/// Which processes have sound input or output running, from CoreAudio's process objects.
///
/// "Running" means the process keeps an audio device's I/O going; macOS cannot tell whether what it plays is
/// audible, so an app that holds its output open while silent (a simulator, some games) counts as well. That is
/// the same signal the power assertions coreaudiod takes would give, read in-process instead of parsing `pmset`.
public enum AudioActivity {
    /// One CoreAudio process object as read; nil fields could not be read.
    struct ProcessState: Equatable {
        let pid: pid_t?
        let runningInput: Bool?
        let runningOutput: Bool?
    }

    /// Processes with sound running now; nil when that could not be read, which callers must treat as
    /// "maybe playing" so that an unreadable state never freezes an app mid-call.
    public static func activeClientPIDs() -> Set<pid_t>? {
        clients(readStates())
    }

    static func clients(_ states: [ProcessState]?) -> Set<pid_t>? {
        guard let states else { return nil }
        var active = Set<pid_t>()
        for state in states {
            // An object without a PID belongs to a process that exited between the list and the read.
            guard let pid = state.pid, pid > 0 else { continue }
            guard let input = state.runningInput, let output = state.runningOutput else { return nil }
            if input || output { active.insert(pid) }
        }
        return active
    }

    private static func readStates() -> [ProcessState]? {
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard let objects = CableResourceReader.audioArray(system, kAudioHardwarePropertyProcessObjectList) else { return nil }
        return objects.map { object in
            ProcessState(pid: CableResourceReader.audioValue(object, kAudioProcessPropertyPID).map { pid_t(bitPattern: $0) },
                         runningInput: CableResourceReader.audioValue(object, kAudioProcessPropertyIsRunningInput).map { $0 != 0 },
                         runningOutput: CableResourceReader.audioValue(object, kAudioProcessPropertyIsRunningOutput).map { $0 != 0 })
        }
    }
}
