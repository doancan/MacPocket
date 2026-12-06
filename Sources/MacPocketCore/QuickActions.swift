import Foundation

/// One-click system actions.
public enum QuickAction: String, CaseIterable, Identifiable, Sendable {
    case lockScreen, sleepDisplay, sleepMac, toggleDarkMode, toggleDesktopIcons, ejectDisks, emptyTrash

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .lockScreen: String(localized: "Ekranı kilitle")
        case .sleepDisplay: String(localized: "Ekranı uyut")
        case .sleepMac: String(localized: "Mac’i uyut")
        case .toggleDarkMode: String(localized: "Karanlık / açık görünüm")
        case .toggleDesktopIcons: String(localized: "Masaüstü simgelerini gizle / göster")
        case .ejectDisks: String(localized: "Diskleri çıkar")
        case .emptyTrash: String(localized: "Çöp’ü boşalt")
        }
    }

    public var detail: String {
        switch self {
        case .lockScreen: String(localized: "Oturum açık kalır; dönmek için parola gerekir.")
        case .sleepDisplay: String(localized: "Ekranlar kapanır; işler çalışmaya devam eder.")
        case .sleepMac: String(localized: "Mac uyku moduna geçer.")
        case .toggleDarkMode: String(localized: "Sistem görünümünü karanlık ile açık arasında değiştirir.")
        case .toggleDesktopIcons: String(localized: "Ekran paylaşırken veya kayıt alırken masaüstünü temiz gösterir; Finder yeniden başlar.")
        case .ejectDisks: String(localized: "Takılı harici diskleri ve disk görüntülerini güvenle çıkarır.")
        case .emptyTrash: String(localized: "Finder ile tüm Çöp kutularını kalıcı olarak boşaltır.")
        }
    }

    public var symbol: String {
        switch self {
        case .lockScreen: "lock.fill"
        case .sleepDisplay: "display"
        case .sleepMac: "moon.fill"
        case .toggleDarkMode: "circle.lefthalf.filled"
        case .toggleDesktopIcons: "menubar.dock.rectangle"
        case .ejectDisks: "eject.fill"
        case .emptyTrash: "trash.fill"
        }
    }

    /// Irreversible or disruptive actions ask first. Ejecting can interrupt copies and open documents, so it names
    /// the disks before it runs.
    public var needsConfirmation: Bool { self == .emptyTrash || self == .sleepMac || self == .ejectDisks }
}

/// A mounted volume, reduced to what decides whether it may be ejected.
public struct MountedVolume: Equatable, Sendable {
    public let url: URL
    /// Tells this disk from another one mounted at the same path later ("NO NAME", "Untitled"); nil when macOS
    /// gives none, and such a disk can never be confirmed to be the same one.
    public let identity: String?
    public let name: String
    public let isEjectable: Bool
    public let isRemovable: Bool
    public let isInternal: Bool
    public let isRoot: Bool

    public init(url: URL, identity: String?, name: String, isEjectable: Bool, isRemovable: Bool, isInternal: Bool, isRoot: Bool) {
        self.url = url
        self.identity = identity
        self.name = name
        self.isEjectable = isEjectable
        self.isRemovable = isRemovable
        self.isInternal = isInternal
        self.isRoot = isRoot
    }

    /// External disks, card readers and mounted disk images; never the startup disk, its system volumes or
    /// internal partitions.
    public var canEject: Bool {
        guard !isRoot, !url.path.hasPrefix("/System/Volumes") else { return false }
        return isEjectable || isRemovable || !isInternal
    }
}

/// What happened to each disk of one "eject all".
public struct VolumeEjectionReport: Equatable, Sendable {
    public struct Failure: Equatable, Sendable {
        public let name: String
        public let reason: String

        public init(name: String, reason: String) {
            self.name = name
            self.reason = reason
        }
    }

    public let ejected: [String]
    public let failures: [Failure]

    public init(ejected: [String], failures: [Failure]) {
        self.ejected = ejected
        self.failures = failures
    }

    public var succeeded: Bool { failures.isEmpty }

    /// One line for the user: how many disks went, then each disk that stayed with the reason macOS gave.
    public var summary: String {
        var parts: [String] = []
        if !ejected.isEmpty { parts.append(String(localized: "\(ejected.count) disk çıkarıldı.")) }
        if !failures.isEmpty {
            let list = failures.map { "\($0.name) (\($0.reason))" }.joined(separator: "; ")
            parts.append(String(localized: "Çıkarılamayan: \(list)."))
        }
        return parts.isEmpty ? String(localized: "Çıkarılacak disk yok.") : parts.joined(separator: " ")
    }
}

/// Ejects disks one after another and reports each one. The system calls are injected so the bookkeeping is
/// testable without hardware.
public enum VolumeEjection {
    public typealias Eject = @Sendable (URL) async throws -> Void
    public typealias IsMounted = @Sendable (URL) -> Bool

    /// How long one disk may take before it is reported as not ejected; macOS waits for apps that hold a disk, and
    /// a stuck disk daemon would otherwise block every quick action.
    public static let defaultTimeout: Duration = .seconds(30)

    struct TimedOut: LocalizedError {
        var errorDescription: String? { String(localized: "yanıt vermedi") }
    }

    /// Splits the disks a question listed into those still attached unchanged (taken from `current`, so their
    /// location is today's) and those to report instead: gone since, a different disk now at the same path, or a
    /// disk without an identity, which cannot be told from another.
    public static func stillAttached(_ asked: [MountedVolume], current: [MountedVolume])
        -> (volumes: [MountedVolume], skipped: [VolumeEjectionReport.Failure]) {
        var volumes: [MountedVolume] = []
        var skipped: [VolumeEjectionReport.Failure] = []
        for volume in asked {
            guard let identity = volume.identity else {
                skipped.append(.init(name: volume.name, reason: String(localized: "aynı disk olduğu doğrulanamadı")))
                continue
            }
            if let same = current.first(where: { $0.identity == identity }) {
                volumes.append(same)
            } else if current.contains(where: { $0.url.standardizedFileURL.path == volume.url.standardizedFileURL.path }) {
                skipped.append(.init(name: volume.name, reason: String(localized: "yerine başka bir disk takıldı")))
            } else {
                skipped.append(.init(name: volume.name, reason: String(localized: "zaten çıkarılmıştı")))
            }
        }
        return (volumes, skipped)
    }

    /// Ejecting one volume can take its sibling partitions with it, so a volume that is already gone counts as
    /// ejected rather than failed, whether it went before its turn or while its own call reported an error.
    public static func eject(_ volumes: [MountedVolume], timeout: Duration = defaultTimeout, eject: @escaping Eject,
                             isMounted: IsMounted) async -> VolumeEjectionReport {
        var ejected: [String] = []
        var failures: [VolumeEjectionReport.Failure] = []
        for volume in volumes {
            if Task.isCancelled { break }
            guard isMounted(volume.url) else {
                ejected.append(volume.name)
                continue
            }
            do {
                try await withTimeLimit(timeout) { try await eject(volume.url) }
                ejected.append(volume.name)
            } catch {
                if Task.isCancelled { break }
                if isMounted(volume.url) {
                    failures.append(.init(name: volume.name, reason: error.localizedDescription))
                } else {
                    ejected.append(volume.name)
                }
            }
        }
        return VolumeEjectionReport(ejected: ejected, failures: failures)
    }

    /// Runs `operation` and gives up after `limit`. The operation is cancelled but not waited for: a hung system
    /// call may ignore cancellation, and the caller must not hang with it.
    static func withTimeLimit(_ limit: Duration, _ operation: @escaping @Sendable () async throws -> Void) async throws {
        let gate = SingleResult()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                gate.install(continuation)
                let work = Task {
                    do { try await operation(); gate.finish(.success(())) } catch { gate.finish(.failure(error)) }
                }
                let timer = Task {
                    do { try await Task.sleep(for: limit) } catch { return }
                    gate.finish(.failure(TimedOut()))
                }
                gate.onFinish { work.cancel(); timer.cancel() }
            }
        } onCancel: {
            gate.finish(.failure(CancellationError()))
        }
    }

    /// Delivers the first result to the waiting caller and ignores the rest.
    private final class SingleResult: @unchecked Sendable {
        // Guarded by `lock`.
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Error>?
        private var result: Result<Void, Error>?
        private var cleanup: (@Sendable () -> Void)?

        func install(_ continuation: CheckedContinuation<Void, Error>) {
            let ready = lock.withLock { () -> Result<Void, Error>? in
                if result == nil { self.continuation = continuation }
                return result
            }
            if let ready { continuation.resume(with: ready) }
        }

        func onFinish(_ cleanup: @escaping @Sendable () -> Void) {
            let finished = lock.withLock { () -> Bool in
                if result == nil { self.cleanup = cleanup }
                return result != nil
            }
            if finished { cleanup() }
        }

        func finish(_ outcome: Result<Void, Error>) {
            let (waiting, cleanup) = lock.withLock { () -> (CheckedContinuation<Void, Error>?, (@Sendable () -> Void)?) in
                guard result == nil else { return (nil, nil) }
                result = outcome
                let pair = (continuation, self.cleanup)
                continuation = nil
                self.cleanup = nil
                return pair
            }
            waiting?.resume(with: outcome)
            cleanup?()
        }
    }
}
