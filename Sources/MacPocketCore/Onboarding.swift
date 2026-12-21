import CoreGraphics
import Foundation

/// The privacy permissions the first-run wizard walks through. Each one is optional: only the tools that use
/// it are affected when it is missing.
public enum OnboardingPermission: String, CaseIterable, Identifiable, Sendable {
    case accessibility, screenRecording, fullDiskAccess, inputMonitoring, location, notifications

    public var id: String { rawValue }

    /// Opens System Settings itself when a pane address cannot be built.
    private static let systemSettingsApp = URL(fileURLWithPath: "/System/Applications/System Settings.app")

    /// The System Settings pane that holds the switch.
    public func settingsURL(bundleIdentifier: String? = Bundle.main.bundleIdentifier) -> URL {
        let anchor = switch self {
        case .accessibility: "com.apple.preference.security?Privacy_Accessibility"
        case .screenRecording: "com.apple.preference.security?Privacy_ScreenCapture"
        case .fullDiskAccess: "com.apple.preference.security?Privacy_AllFiles"
        case .inputMonitoring: "com.apple.preference.security?Privacy_ListenEvent"
        case .location: "com.apple.preference.security?Privacy_LocationServices"
        case .notifications: "com.apple.Notifications-Settings.extension" + (bundleIdentifier.map { "?id=\($0)" } ?? "")
        }
        return URL(string: "x-apple.systempreferences:" + anchor) ?? Self.systemSettingsApp
    }

    /// Panes with an app list that accepts a dragged app bundle; the wizard floats a drag card beside them.
    public var acceptsDraggedApp: Bool {
        switch self {
        case .accessibility, .screenRecording, .fullDiskAccess, .inputMonitoring: true
        case .location, .notifications: false
        }
    }

    /// Asked by macOS itself with a dialog the first time; the others are switched on in System Settings.
    public var hasSystemPrompt: Bool { self == .location || self == .notifications }

    /// macOS applies these to a running process only after a relaunch (Full Disk Access shows "Quit &
    /// Reopen").
    public var mayNeedRelaunch: Bool { self == .screenRecording || self == .inputMonitoring || self == .fullDiskAccess }

    /// Shown first and marked "Recommended": they unlock the most tools.
    public var isRecommended: Bool { self == .accessibility || self == .fullDiskAccess }
}

public enum OnboardingPermissionState: Equatable, Sendable {
    case granted, notGranted, denied, unavailable

    public var isGranted: Bool { self == .granted }
}

/// The wizard's pages, declared in the order they are shown. The raw values are what an interrupted run stores to
/// resume (`OnboardingRecord`), so they never change: a page added later takes the next free number.
public enum OnboardingStep: Int, CaseIterable, Identifiable, Sendable {
    case welcome = 0, choices = 4, permissions = 1, preferences = 2, finish = 3

    public var id: Int { rawValue }
    /// Position in the wizard, from 0.
    public var position: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    public var next: OnboardingStep? { position + 1 < Self.allCases.count ? Self.allCases[position + 1] : nil }
    public var previous: OnboardingStep? { position > 0 ? Self.allCases[position - 1] : nil }
    public var isFirst: Bool { previous == nil }
    public var isLast: Bool { next == nil }
}

/// Everyday features the wizard offers to switch on. Each belongs to a module; most also have a switch of their own
/// that starts off, and turning the feature on in the wizard turns both on.
public enum OnboardingFeature: String, CaseIterable, Identifiable, Sendable {
    case clipboardHistory, windowSnapping, screenshot, mouseScrolling, textSnippets

    public var id: String { rawValue }

    public var module: PocketModule {
        switch self {
        case .clipboardHistory: .clipboard
        case .windowSnapping: .windowLayout
        case .screenshot: .screenshot
        case .mouseScrolling: .mouseScroll
        case .textSnippets: .textSnippets
        }
    }

    /// False when the module itself is the feature (Screenshot works as soon as its module is on).
    public var hasOwnSwitch: Bool { self != .screenshot }
}

/// What the person picks on the wizard's "what will you use it for" page: a module preset (nil keeps the current
/// set) and the everyday features to turn on. Nothing is applied until they continue.
public struct OnboardingChoices: Equatable, Sendable {
    public private(set) var preset: PocketModulePreset?
    public var features: Set<OnboardingFeature>

    /// Starts from the Mac's current state, so continuing without a change changes nothing. `switchedOn` lists the
    /// features whose own switch is on.
    public init(modules: Set<PocketModule>, switchedOn: Set<OnboardingFeature>) {
        preset = PocketModulePreset.matching(modules)
        features = Set(OnboardingFeature.allCases.filter { feature in
            modules.contains(feature.module) && (!feature.hasOwnSwitch || switchedOn.contains(feature))
        })
    }

    /// Picking a preset keeps only the features its modules include, and turns on those that are the module itself.
    public mutating func select(_ preset: PocketModulePreset) {
        self.preset = preset
        features = Set(OnboardingFeature.allCases.filter { feature in
            preset.modules.contains(feature.module) && (!feature.hasOwnSwitch || features.contains(feature))
        })
    }

    /// The modules to run: the preset's (or the current set), plus the module of every chosen feature, minus the
    /// modules of features that are the module itself and were turned off.
    public func modules(current: Set<PocketModule>) -> Set<PocketModule> {
        let base = preset?.modules ?? current
        let dropped = OnboardingFeature.allCases.filter { !$0.hasOwnSwitch && !features.contains($0) }.map(\.module)
        return base.subtracting(dropped).union(features.map(\.module))
    }

    /// What Continue does, measured from the page's starting choices `start`: the modules to run and the features'
    /// own switches to flip. A switch is written only when it was changed on the page and its module stays on, so a
    /// lighter preset keeps the settings of the modules it turns off, as Settings › Modules does.
    public func change(from start: OnboardingChoices, current: Set<PocketModule>) -> OnboardingChange {
        let modules = modules(current: current)
        var on = Set<OnboardingFeature>(), off = Set<OnboardingFeature>()
        for feature in OnboardingFeature.allCases where feature.hasOwnSwitch && modules.contains(feature.module) {
            let wanted = features.contains(feature)
            guard wanted != start.features.contains(feature) else { continue }
            if wanted { on.insert(feature) } else { off.insert(feature) }
        }
        return OnboardingChange(modules: modules, switchOn: on, switchOff: off)
    }

    /// The permissions the chosen modules use, in the wizard's order.
    public func permissions(current: Set<PocketModule>) -> [OnboardingPermission] {
        let modules = modules(current: current)
        return OnboardingPermission.allCases.filter { PermissionUsageMap.usage($0, availableModules: modules).isRelevant }
    }
}

/// Whether the wizard still has to be shown, and where an interrupted run (a relaunch for a permission)
/// resumes.
public enum OnboardingRecord {
    /// Bumped when the wizard gains a step every user should see once.
    public static let currentVersion = 1
    package static let completedKey = "MacPocket.onboarding.completedVersion"
    package static let resumeKey = "MacPocket.onboarding.resumeStep"

    public static func needsPresentation(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.integer(forKey: completedKey) < currentVersion
    }

    /// The wizard was finished at some point, with any version of it: MacPocket ran here before.
    public static func wasEverCompleted(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.integer(forKey: completedKey) > 0
    }

    public static func markCompleted(_ defaults: UserDefaults = .standard) {
        defaults.set(currentVersion, forKey: completedKey)
        defaults.removeObject(forKey: resumeKey)
    }

    public static func resumeStep(_ defaults: UserDefaults = .standard) -> OnboardingStep {
        guard defaults.object(forKey: resumeKey) != nil else { return .welcome }
        return OnboardingStep(rawValue: defaults.integer(forKey: resumeKey)) ?? .welcome
    }

    public static func saveResumeStep(_ step: OnboardingStep, _ defaults: UserDefaults = .standard) {
        defaults.set(step.rawValue, forKey: resumeKey)
    }
}

/// macOS has no API that reports Full Disk Access; reading a file it protects is the accepted check.
public enum FullDiskAccessProbe {
    public static var protectedFiles: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [home + "/Library/Application Support/com.apple.TCC/TCC.db",
                home + "/Library/Safari/Bookmarks.plist",
                "/Library/Application Support/com.apple.TCC/TCC.db"]
    }

    /// True when any of the files exists and opens for reading. Files that don't exist prove nothing.
    public static func granted(checking paths: [String] = protectedFiles) -> Bool {
        paths.contains { path in
            let descriptor = open(path, O_RDONLY)
            guard descriptor >= 0 else { return false }
            close(descriptor)
            return true
        }
    }
}

/// Where the floating "drag MacPocket here" card goes next to the System Settings window. All rectangles use
/// AppKit's bottom-left screen coordinates.
public enum PermissionHelperPlacement {
    public static func frame(panel size: CGSize, beside window: CGRect, within screen: CGRect, gap: CGFloat = 12) -> CGRect {
        // Right of the window, aligned to its top: the list the app is dropped on sits on the right half.
        let right = CGRect(x: window.maxX + gap, y: window.maxY - size.height, width: size.width, height: size.height)
        if screen.contains(right) { return right }
        // Below the window, centred.
        let below = CGRect(x: window.midX - size.width / 2, y: window.minY - gap - size.height, width: size.width, height: size.height)
        if screen.contains(below) { return below }
        // Left of the window.
        let left = CGRect(x: window.minX - gap - size.width, y: window.maxY - size.height, width: size.width, height: size.height)
        if screen.contains(left) { return left }
        // No room outside: overlap the window's bottom-right corner, kept on screen.
        var inside = CGRect(x: window.maxX - size.width - gap, y: window.minY + gap, width: size.width, height: size.height)
        inside.origin.x = min(max(inside.minX, screen.minX), screen.maxX - size.width)
        inside.origin.y = min(max(inside.minY, screen.minY), screen.maxY - size.height)
        return inside
    }

    /// CGWindowList bounds are top-left based on the primary display; AppKit is bottom-left.
    public static func appKitRect(fromWindowList bounds: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: bounds.minX, y: primaryScreenHeight - bounds.maxY, width: bounds.width, height: bounds.height)
    }
}

/// The result of the wizard's choices page: the module set to run and the feature switches to turn on and off.
public struct OnboardingChange: Equatable, Sendable {
    public let modules: Set<PocketModule>
    public let switchOn: Set<OnboardingFeature>
    public let switchOff: Set<OnboardingFeature>
}
