import Foundation

/// Where an app update stands for the in-app cue. Sparkle's delegate callbacks are turned into `UpdateEvent`s
/// at the boundary (`UpdateService`), so this type and its transitions carry no Sparkle types.
public enum UpdatePhase: Equatable, Sendable {
    case idle
    /// A scheduled check found the version, but it is not downloaded (background download is off); the cue
    /// opens Sparkle's own window with the notes and the Install button.
    case available(version: String)
    /// Downloaded and verified. It installs when MacPocket quits, or at once with one click.
    case ready(version: String)
    /// The person asked to restart (or confirmed Sparkle's own Install and Relaunch); MacPocket is quitting.
    case installing(version: String)

    public var version: String? {
        switch self {
        case .idle: nil
        case .available(let version), .ready(let version), .installing(let version): version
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
    /// A scheduled check found an update and left showing it to MacPocket (gentle reminder).
    case found(version: String)
    /// The update was downloaded in the background and MacPocket holds the block that installs it now.
    case downloaded(version: String)
    /// The person brought Sparkle's update window into focus, or chose in it.
    case attended
    /// Sparkle's update session ended (dismissed, skipped, or an error).
    case sessionFinished
    case restartRequested
    /// Quitting was refused (an alert, an SSH save failure), so MacPocket keeps running.
    case terminationCancelled
    /// Sparkle is about to relaunch the updated app.
    case relaunching
    /// A check found no update.
    case checked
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
    /// The specific failure reported earlier in this cycle. Sparkle repeats the error in the abort and
    /// end-of-cycle callbacks without the update, which must not turn "1.4 couldn't download" into "couldn't
    /// check".
    private var failureInCycle: UpdateProblem?

    public init(phase: UpdatePhase = .idle, problem: UpdateProblem? = nil) {
        self.phase = phase
        self.problem = problem
    }

    public func applying(_ event: UpdateEvent) -> UpdateStatus {
        var next = self
        switch event {
        case .found(let version):
            next.problem = nil
            // A ready update stays the one to install; Sparkle picks up the newer one after the relaunch.
            switch phase {
            case .idle, .available: next.phase = .available(version: version)
            case .ready, .installing: break
            }
        case .downloaded(let version):
            next.problem = nil
            if case .installing = phase { break }
            next.phase = .ready(version: version)
        case .attended, .sessionFinished:
            if case .available = phase { next.phase = .idle }
        case .restartRequested:
            if case .ready(let version) = phase { next.phase = .installing(version: version) }
        case .terminationCancelled:
            if case .installing(let version) = phase { next.phase = .ready(version: version) }
        case .relaunching:
            if let version = phase.version { next.phase = .installing(version: version) }
        case .checked:
            next.problem = nil
        case .failed(let problem):
            next.failureInCycle = problem
            next.record(problem)
        case .aborted(let problem):
            next.record(failureInCycle ?? problem)
        case .cycleFinished(let problem):
            next.record(failureInCycle ?? problem)
            next.failureInCycle = nil
        }
        return next
    }

    private mutating func record(_ problem: UpdateProblem?) {
        self.problem = problem
        switch problem {
        // A connection problem says nothing about an update already downloaded.
        case nil, .offline, .checkFailed: break
        case .downloadFailed, .notVerified, .installFailed: phase = .idle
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
    case benchmark, uninstall, homebrew, diskCleanup, developerStorageMove, screenRecording
}

public enum TerminationBlockers {
    /// The activity the quit guard and the update cue name when several run at once.
    public static func first(of running: Set<BusyActivity>) -> BusyActivity? {
        BusyActivity.allCases.first(where: running.contains)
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
