import CoreGraphics
import Foundation

public struct ScreenRecordingSettings: DefaultedSettings, Equatable, Sendable {
    public enum Codec: String, Codable, CaseIterable, Sendable {
        case hevc, h264

        /// Average bits a second that keep small text sharp in a screen recording. A screen is mostly still, so the
        /// encoder spends far less on most seconds; HEVC needs about 40 % less than H.264 for the same picture.
        public func averageBitRate(width: Int, height: Int, framesPerSecond: Int) -> Int {
            let bitsPerPixel = switch self {
            case .hevc: 0.05
            case .h264: 0.08
            }
            let rate = Double(max(1, width) * max(1, height) * max(1, framesPerSecond)) * bitsPerPixel
            return max(Self.minimumBitRate, Int(rate.rounded()))
        }

        /// A small window or area still gets enough bits for its text.
        static let minimumBitRate = 2_000_000
    }
    /// What a recording takes in: the display under the pointer, a dragged area or one window.
    public enum Scope: String, Codable, CaseIterable, Sendable { case display, area, window }
    /// What the recording is saved as. A GIF is made from the video after recording; it has no sound.
    public enum Output: String, Codable, CaseIterable, Sendable {
        case video, gif

        public var fileExtension: String {
            switch self {
            case .video: "mov"
            case .gif: "gif"
            }
        }
    }

    public var systemAudio = true
    public var microphone = false
    /// The chosen microphone's capture device ID; nil records the system's input device.
    public var microphoneID: String?
    public var showCursor = true
    /// Draws a ring where the person clicks, for tutorials and bug reports.
    public var showClicks = false
    public var framesPerSecond = 60
    public var codec = Codec.hevc
    /// Folder path; nil uses ~/Movies.
    public var folder: String?
    public var shortcut: KeyCombo? = KeyCombo(keyCode: 15, modifiers: [.control, .option, .shift]) // ⌃⌥⇧R
    /// The last chosen scope; the shortcut records with it too.
    public var scope = Scope.display
    public var output = Output.video

    /// A GIF has no sound, so a GIF recording neither captures it nor asks for the microphone.
    public var recordsSystemAudio: Bool { systemAudio && output == .video }
    public var recordsMicrophone: Bool { microphone && output == .video }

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

/// What the person picked to record.
public enum RecordingTarget: Equatable, Sendable {
    case display(CGDirectDisplayID)
    /// A rectangle in points, origin top-left of that display, as the selection overlay reports it.
    case area(display: CGDirectDisplayID, rect: CGRect)
    case window(CGWindowID)
}

/// The part of a display a stream records and the size of the frames it writes.
public struct RecordingStreamGeometry: Equatable, Sendable {
    /// In points, origin top-left of the display (`SCStreamConfiguration.sourceRect`).
    public let sourceRect: CGRect
    /// Output pixels, always even: H.264 and HEVC encode in 2 × 2 blocks.
    public let width: Int
    public let height: Int

    public init(sourceRect: CGRect, width: Int, height: Int) {
        self.sourceRect = sourceRect
        self.width = width
        self.height = height
    }

    /// Smaller areas make a recording nobody can read; the picker refuses them.
    public static let minimumSide = 64

    /// An area on a display of `displaySize` points at `scale` pixels per point. The area is clipped to that
    /// display: a drag that runs onto another display records only the part on the display where it started.
    /// The rectangle is snapped to whole pixels and shrunk to even sizes, so the frames are the screen's pixels
    /// one to one. Nil when less than `minimumSide` pixels remain on a side.
    public static func area(_ rect: CGRect, displaySize: CGSize, scale: CGFloat) -> RecordingStreamGeometry? {
        guard scale > 0, rect.width.isFinite, rect.height.isFinite else { return nil }
        let displayPixels = CGRect(x: 0, y: 0, width: (displaySize.width * scale).rounded(), height: (displaySize.height * scale).rounded())
        let pixels = CGRect(x: (rect.minX * scale).rounded(), y: (rect.minY * scale).rounded(),
                            width: (rect.width * scale).rounded(), height: (rect.height * scale).rounded())
            .intersection(displayPixels)
        guard !pixels.isNull else { return nil }
        let width = even(Int(pixels.width)), height = even(Int(pixels.height))
        guard width >= minimumSide, height >= minimumSide else { return nil }
        let source = CGRect(x: pixels.minX / scale, y: pixels.minY / scale, width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        return RecordingStreamGeometry(sourceRect: source, width: width, height: height)
    }

    /// Output pixels for a window of `size` points at `scale`, even and at least 2 × 2.
    public static func windowPixels(size: CGSize, scale: CGFloat) -> (width: Int, height: Int) {
        let pixels = { (points: CGFloat) in max(2, even(Int((points * max(scale, 1)).rounded()))) }
        return (pixels(size.width), pixels(size.height))
    }

    private static func even(_ value: Int) -> Int { value - value % 2 }
}

/// How a recording is set up for a target, before any ScreenCaptureKit object exists.
public enum RecordingCapturePlan: Equatable, Sendable {
    /// The whole display, MacPocket's own windows left out.
    case display(CGDirectDisplayID)
    /// Part of a display, MacPocket's own windows left out.
    case area(CGDirectDisplayID, RecordingStreamGeometry)
    /// One window on its own; the stream follows it when it moves.
    case window(CGWindowID)

    public enum Failure: Error, Equatable { case noDisplay, areaTooSmall }

    /// `displayMetrics` gives a display's size in points and its pixels per point, nil when it is gone.
    public static func plan(for target: RecordingTarget,
                            displayMetrics: (CGDirectDisplayID) -> (size: CGSize, scale: CGFloat)?) -> Result<Self, Failure> {
        switch target {
        case .display(let display):
            return .success(.display(display))
        case .area(let display, let rect):
            guard let metrics = displayMetrics(display) else { return .failure(.noDisplay) }
            guard let geometry = RecordingStreamGeometry.area(rect, displaySize: metrics.size, scale: metrics.scale) else {
                return .failure(.areaTooSmall)
            }
            return .success(.area(display, geometry))
        case .window(let window):
            return .success(.window(window))
        }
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
    public static func url(in folder: URL, at date: Date, prefix: String, fileExtension: String = "mov",
                           exists: (URL) -> Bool) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return unused("\(prefix) \(formatter.string(from: date))", in: folder, fileExtension: fileExtension, exists: exists)
    }

    /// `base.ext`, or `base (2).ext`, `base (3).ext` … when that name is taken.
    public static func unused(_ base: String, in folder: URL, fileExtension: String, exists: (URL) -> Bool) -> URL {
        var candidate = folder.appendingPathComponent("\(base).\(fileExtension)")
        var counter = 2
        while exists(candidate) {
            candidate = folder.appendingPathComponent("\(base) (\(counter)).\(fileExtension)")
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
