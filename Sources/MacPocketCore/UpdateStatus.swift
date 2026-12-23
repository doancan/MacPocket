import Foundation

/// Where an app update stands for MacPocket's own update UI. Sparkle's user driver and delegate callbacks are
/// turned into `UpdateEvent`s at the boundary (`UpdateService`), so this type and its transitions carry no
/// Sparkle types.
///
/// Nothing is downloaded before the person asks: a scheduled check only makes an update `available`, and
/// Update fetches the feed again, so it always installs the newest release (ADR 0030).
public enum UpdatePhase: Equatable, Sendable {
    case idle
    /// A check found the version; one click downloads, installs and relaunches into the newest release.
    case available(version: String)
    /// The update is downloading; `progress` is 0…1 once the size is known.
    case downloading(version: String, progress: Double?)
    /// Downloaded; Sparkle unpacks and verifies it.
    case preparing(version: String)
    /// Verified and ready, waiting for the restart: something MacPocket must not cut short is running.
    case ready(version: String)
    /// MacPocket is quitting to install the update and relaunch.
    case installing(version: String)

    public var version: String? {
        switch self {
        case .idle: nil
        case .available(let version), .downloading(let version, _), .preparing(let version), .ready(let version),
             .installing(let version): version
        }
    }

    /// Downloading, preparing or installing: the update is on its way and no new check can start.
    public var isUnderway: Bool {
        switch self {
        case .downloading, .preparing, .installing: true
        case .idle, .available, .ready: false
        }
    }
}

/// Why the last check, download or install did not succeed. Background problems never interrupt; they are
/// shown in Settings › Güncellemeler only.
public enum UpdateProblem: Equatable, Sendable {
    case offline
    case checkFailed
    case downloadFailed(version: String)
    case notVerified
    case installFailed
}

public enum UpdateEvent: Equatable, Sendable {
    /// A check started (the person asked, or Update fetches the feed again).
    case checkStarted
    /// A check found this version.
    case found(version: String)
    /// A check found no update.
    case checked
    case downloadStarted
    /// Fraction of the download received, 0…1.
    case downloadProgress(Double)
    case preparing
    /// The update is verified; the restart waits for the person or for a running operation to end.
    case readyToInstall
    case restartRequested
    /// Quitting was refused (an alert, an SSH save failure), so MacPocket keeps running.
    case terminationCancelled
    /// Sparkle is about to relaunch the updated app.
    case relaunching
    /// Sparkle's update session ended: a check without a find, a cancelled download, or an error.
    case sessionFinished
    /// A failure that names what failed (Sparkle's failedToDownloadUpdate); it stands for the rest of the cycle.
    case failed(UpdateProblem)
    /// Sparkle's update driver aborted; nil when that is no problem (no update found).
    case aborted(UpdateProblem?)
    /// The update cycle ended; nil when it ended without a problem.
    case cycleFinished(UpdateProblem?)
}

/// The phase together with the latest problem; `applying(_:)` is the only way either changes.
public struct UpdateStatus: Equatable, Sendable {
    public var phase: UpdatePhase
    public var problem: UpdateProblem?
    /// A check is running; the phase keeps what was known before it (an update already found stays shown).
    public var checking: Bool
    /// The specific failure reported earlier in this cycle. Sparkle repeats the error in the abort and
    /// end-of-cycle callbacks without the update, which must not turn "1.4 couldn't download" into "couldn't
    /// check".
    private var failureInCycle: UpdateProblem?

    public init(phase: UpdatePhase = .idle, problem: UpdateProblem? = nil, checking: Bool = false) {
        self.phase = phase
        self.problem = problem
        self.checking = checking
    }

    public func applying(_ event: UpdateEvent) -> UpdateStatus {
        var next = self
        switch event {
        case .checkStarted:
            next.checking = true
        case .found(let version):
            next.checking = false
            next.problem = nil
            // A newer find replaces an older one; an update already on its way keeps going.
            if case .idle = phase { next.phase = .available(version: version) }
            if case .available = phase { next.phase = .available(version: version) }
        case .checked:
            next.checking = false
            next.problem = nil
            // The feed no longer offers the version found earlier (the release was pulled).
            if case .available = phase { next.phase = .idle }
        case .downloadStarted:
            next.checking = false
            next.problem = nil
            if case .available(let version) = phase { next.phase = .downloading(version: version, progress: nil) }
        case .downloadProgress(let fraction):
            if case .downloading(let version, _) = phase {
                next.phase = .downloading(version: version, progress: min(max(fraction, 0), 1))
            }
        case .preparing:
            if case .downloading(let version, _) = phase { next.phase = .preparing(version: version) }
        case .readyToInstall:
            switch phase {
            case .downloading(let version, _), .preparing(let version): next.phase = .ready(version: version)
            case .idle, .available, .ready, .installing: break
            }
        case .restartRequested:
            if case .ready(let version) = phase { next.phase = .installing(version: version) }
        case .terminationCancelled:
            if case .installing(let version) = phase { next.phase = .ready(version: version) }
        case .relaunching:
            if let version = phase.version { next.phase = .installing(version: version) }
        case .sessionFinished:
            next.checking = false
            // The session ended without a relaunch (Sparkle ends it only that way): a download that stopped, or an
            // install that failed or whose administrator prompt was cancelled. The update stays available to try
            // again; nothing is left to restart into.
            if let version = phase.version { next.phase = .available(version: version) }
        case .failed(let problem):
            next.failureInCycle = problem
            next.record(problem)
        case .aborted(let problem):
            next.record(failureInCycle ?? problem)
        case .cycleFinished(let problem):
            next.checking = false
            next.record(failureInCycle ?? problem)
            next.failureInCycle = nil
        }
        return next
    }

    private mutating func record(_ problem: UpdateProblem?) {
        self.problem = problem
        switch problem {
        // A connection problem says nothing about an update already found.
        case nil, .offline, .checkFailed: break
        // The download is gone; the update stays available so Update can try again.
        case .downloadFailed, .notVerified, .installFailed:
            if let version = phase.version { phase = .available(version: version) }
        }
    }
}

public extension UpdateProblem {
    /// Sparkle's `SUSparkleErrorDomain`.
    static let sparkleErrorDomain = "SUSparkleErrorDomain"

    /// Codes from Sparkle's `SUErrors.h`.
    private enum SparkleCode {
        static let noUpdate = 1001
        static let installationCanceled = 4007
        static let installationAuthorizeLater = 4008
        static let download = 2001
        /// Unarchiving (3000), signature (3001) and validation (3002): the download isn't a trustworthy update.
        static let verification: Set<Int> = [3000, 3001, 3002]
        static let installation = 4000..<5000
    }

    /// URL loading failures that mean the Mac is offline or the network is unusable right now.
    private static let offlineURLCodes: Set<Int> = [
        NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut,
        NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed,
        NSURLErrorInternationalRoamingOff, NSURLErrorDataNotAllowed,
    ]

    /// The problem an updater error stands for, or nil when it is not one (no update found, the person
    /// cancelled the administrator prompt). `version` is the update being downloaded or installed, if known.
    init?(error: any Error, version: String?) {
        let error = error as NSError
        if Self.chain(of: error).contains(where: { $0.domain == NSURLErrorDomain && Self.offlineURLCodes.contains($0.code) }) {
            self = .offline
            return
        }
        guard error.domain == Self.sparkleErrorDomain else {
            self = .checkFailed
            return
        }
        switch error.code {
        case SparkleCode.noUpdate, SparkleCode.installationCanceled, SparkleCode.installationAuthorizeLater:
            return nil
        case SparkleCode.download:
            self = version.map { .downloadFailed(version: $0) } ?? .checkFailed
        case let code where SparkleCode.verification.contains(code):
            self = .notVerified
        case let code where SparkleCode.installation.contains(code):
            self = .installFailed
        default:
            self = .checkFailed
        }
    }

    /// The error and its underlying errors, outermost first (bounded, in case of a cycle).
    private static func chain(of error: NSError) -> [NSError] {
        var errors = [error]
        while errors.count < 8, let next = errors.last?.userInfo[NSUnderlyingErrorKey] as? NSError {
            errors.append(next)
        }
        return errors
    }
}

/// Work MacPocket must not be quit (or restarted for an update) in the middle of.
public enum BusyActivity: CaseIterable, Sendable {
    // Declaration order is the order the guard names them in. An uninstall can run Homebrew inside it, and is
    // named as the larger operation.
    case benchmark, uninstall, homebrew, diskCleanup, developerStorageMove, screenRecording, archiveExtraction
}

/// Who asked MacPocket to quit, read from the quit Apple event's `kAEQuitReason`.
public enum QuitRequest: Equatable, Sendable {
    /// ⌘Q, the menu or an update restart: the person is at the screen and can answer.
    case person
    /// Log out, restart or shut down: nobody may be there to answer, and refusing cancels it.
    case system

    /// kAEQuitAll, kAELogOut, kAEReallyLogOut, kAERestart, kAEShutDown, kAEShowRestartDialog, kAEShowShutdownDialog.
    private static let systemReasons: Set<FourCharCode> = [
        0x7175_6961, 0x6C6F_676F, 0x726C_676F, 0x7265_7374, 0x7368_7574, 0x7272_7374, 0x7273_646E,
    ]

    public init(quitReason: FourCharCode?) {
        self = quitReason.map(Self.systemReasons.contains) == true ? .system : .person
    }
}

/// What the quit guard does with the operations still running.
public enum QuitPlan: Equatable, Sendable {
    case proceed
    /// The person's quit: the alert for this operation decides.
    case ask(BusyActivity)
    /// A logout, restart or shutdown: stop the work that can stop, wait at most `within` for every operation to
    /// end, then quit whatever is still running.
    case finishThenQuit(stopping: Set<BusyActivity>, within: Duration)
}

public enum TerminationBlockers {
    /// How long a logout, restart or shutdown waits for operations: as long as a stopped command gets to exit
    /// (`BoundedProcessStream.defaultInterruptGrace`), and well inside the time the system gives an app to quit.
    public static let systemQuitWait: Duration = .seconds(10)

    /// The activity the quit guard and the update cue name when several run at once.
    public static func first(of running: Set<BusyActivity>) -> BusyActivity? {
        BusyActivity.allCases.first(where: running.contains)
    }

    public static func plan(running: Set<BusyActivity>, request: QuitRequest) -> QuitPlan {
        guard let first = first(of: running) else { return .proceed }
        switch request {
        case .person: return .ask(first)
        case .system: return .finishThenQuit(stopping: running.filter(stopsForSystemQuit), within: systemQuitWait)
        }
    }

    /// Work that can stop at any point without leaving anything half-changed. The rest is given the wait to
    /// finish; whatever is still running then ends with MacPocket: a Homebrew command gets SIGINT (ADR 0028), a
    /// storage move keeps the original data until its switch and records the switch so it is settled later, and
    /// an uninstall or cleanup stops partway, with what it already removed gone and the rest left in place.
    private static func stopsForSystemQuit(_ activity: BusyActivity) -> Bool {
        switch activity {
        case .benchmark, .screenRecording, .archiveExtraction: true
        case .uninstall, .homebrew, .diskCleanup, .developerStorageMove: false
        }
    }

    /// Checks `isDone` until it is true or `limit` has passed; true when it became true.
    @MainActor
    public static func wait(atMost limit: Duration, checkingEvery interval: Duration = .milliseconds(200),
                            until isDone: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while !isDone() {
            guard ContinuousClock.now < deadline else { return false }
            do { try await Task.sleep(for: interval) } catch { return isDone() }
        }
        return true
    }
}

/// Counts running operations per kind, so one operation finishing does not lift the guard of another that is
/// still running.
public struct BusyActivityTracker: Equatable, Sendable {
    private var counts: [BusyActivity: Int] = [:]

    public init() {}

    public var running: Set<BusyActivity> { Set(counts.keys) }

    public mutating func begin(_ activity: BusyActivity) {
        counts[activity, default: 0] += 1
    }

    public mutating func end(_ activity: BusyActivity) {
        guard let count = counts[activity] else { return }
        counts[activity] = count > 1 ? count - 1 : nil
    }
}
