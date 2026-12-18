import Foundation

public struct ScreenRecordingSettings: DefaultedSettings, Equatable, Sendable {
    public enum Codec: String, Codable, CaseIterable, Sendable { case hevc, h264 }

    public var systemAudio = true
    public var microphone = false
    /// The chosen microphone's capture device ID; nil records the system's input device.
    public var microphoneID: String?
    public var showCursor = true
    public var framesPerSecond = 60
    public var codec = Codec.hevc
    /// Folder path; nil uses ~/Movies.
    public var folder: String?
    public var shortcut: KeyCombo? = KeyCombo(keyCode: 15, modifiers: [.control, .option, .shift]) // ⌃⌥⇧R

    public static let frameRateChoices = [30, 60]
    public static let storageKey = "MacPocket.recording.settings"

    public init() {}

    public static func load(from defaults: UserDefaults) -> ScreenRecordingSettings {
        guard let data = defaults.data(forKey: storageKey),
              var settings = decodeKeepingStoredValues(from: data) else { return ScreenRecordingSettings() }
        if !frameRateChoices.contains(settings.framesPerSecond) { settings.framesPerSecond = 60 }
        return settings
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

/// A microphone the recording can take its sound from.
public struct RecordingMicrophone: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    /// Which microphone a recording uses.
    public enum Resolution: Equatable, Sendable {
        case systemDefault
        case device(String)
        /// The chosen microphone isn't connected; the recording falls back to the system's input device.
        case missing

        /// The ID for `SCStreamConfiguration.microphoneCaptureDeviceID`; nil means the system's input device.
        public var deviceID: String? {
            if case .device(let id) = self { id } else { nil }
        }
    }

    public static func resolve(chosen: String?, available: [RecordingMicrophone]) -> Resolution {
        guard let chosen else { return .systemDefault }
        return available.contains { $0.id == chosen } ? .device(chosen) : .missing
    }
}

/// Microphone permission as it bears on starting a recording.
public enum RecordingMicrophoneAccess: Equatable, Sendable {
    case granted, notDetermined, denied

    public enum Step: Equatable, Sendable {
        case record
        /// Ask once; the system shows its prompt.
        case ask
        /// Permission was refused: starting would record silence where the person expects their voice.
        case blocked
    }

    public static func step(wantsMicrophone: Bool, access: RecordingMicrophoneAccess) -> Step {
        guard wantsMicrophone else { return .record }
        return switch access {
        case .granted: .record
        case .notDetermined: .ask
        case .denied: .blocked
        }
    }

    /// System Settings › Privacy & Security › Microphone.
    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
}

public enum ScreenRecordingFiles {
    /// "Ekran Kaydı 2026-10-31 at 01.12.05.mov"-style name in the app language, never overwriting an existing
    /// file.
    public static func url(in folder: URL, at date: Date, prefix: String, exists: (URL) -> Bool) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = "\(prefix) \(formatter.string(from: date))"
        var candidate = folder.appendingPathComponent(base + ".mov")
        var counter = 2
        while exists(candidate) {
            candidate = folder.appendingPathComponent("\(base) (\(counter)).mov")
            counter += 1
        }
        return candidate
    }

    /// "1:05", "12:00", "1:02:03".
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let hours = total / 3600, minutes = (total % 3600) / 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}
