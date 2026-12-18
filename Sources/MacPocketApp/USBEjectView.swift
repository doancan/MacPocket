import AppKit
import MacPocketCore
import SwiftUI

@MainActor
final class USBEjectModel: ObservableObject {
    @Published private(set) var drives: [EjectDrive] = []
    @Published private(set) var loaded = false
    @Published private(set) var refreshing = false
    @Published private(set) var ejecting = false
    @Published private(set) var checking: Set<String> = []
    @Published private(set) var usage: [String: DiskUsageReport] = [:]
    @Published private(set) var failures: [String: String] = [:]
    /// Volume ids being mounted.
    @Published private(set) var mounting: Set<String> = []
    /// Why a volume could not be mounted, by drive id.
    @Published private(set) var mountFailures: [String: String] = [:]
    @Published private(set) var error: String?
    @Published private(set) var success: String?
    @Published var selection: Set<String> = []
    @Published var expanded: Set<String> = []
    /// Drives (by identity) that were ejected but are still attached: some enclosures stay visible until the
    /// cable is pulled. They are shown as safe to unplug instead of offering Eject again.
    @Published private(set) var ejectedIdentities: Set<String> = []

    func isEjected(_ drive: EjectDrive) -> Bool { ejectedIdentities.contains(drive.identity) }

    typealias ObserveChanges = @MainActor (@escaping @MainActor () -> Void) -> (@MainActor () -> Void)?
    private let loadDrives: @Sendable () async throws -> [EjectDrive]
    private let observeChanges: ObserveChanges
    private var refreshAgain = false
    private var changes: AsyncStream<Void>.Continuation?
    private var runGeneration = UUID()

    private let ejectDrive: @Sendable (EjectDrive) async throws -> Void
    private let readUsage: @Sendable (EjectDrive) async throws -> DiskUsageReport
    /// How long "… güvenle çıkarıldı." stays: it reports the eject that just happened, not the card's state.
    private let noticeLifetime: Duration
    private var noticeExpiry: Task<Void, Never>?

    init(loadDrives: @escaping @Sendable () async throws -> [EjectDrive] = { try await USBEject.load() },
         observeChanges: @escaping ObserveChanges = DiskChangeObservation.observe,
         ejectDrive: @escaping @Sendable (EjectDrive) async throws -> Void = { try await USBEject.eject($0) },
         readUsage: @escaping @Sendable (EjectDrive) async throws -> DiskUsageReport = { try await USBEject.usage(of: $0) },
         noticeLifetime: Duration = .seconds(5)) {
        self.loadDrives = loadDrives
        self.observeChanges = observeChanges
        self.ejectDrive = ejectDrive
        self.readUsage = readUsage
        self.noticeLifetime = noticeLifetime
    }

    /// Ejects the drives a confirmation listed. A drive plugged in since, even one that reuses a listed BSD id,
    /// was never shown, so it is left alone.
    func eject(_ shown: [EjectDrive]) async {
        let identities = Set(shown.map(\.identity))
        await eject(Set(drives.filter { identities.contains($0.identity) }.map(\.id)))
    }

    func run() async {
        let (events, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let generation = UUID()
        runGeneration = generation
        changes = continuation
        defer { if runGeneration == generation { changes = nil } }
        if let stop = observeChanges({ continuation.yield(()) }) {
            defer { stop(); continuation.finish() }
            for await _ in events {
                guard !Task.isCancelled else { return }
                await refresh()
            }
            return
        }
        continuation.finish()
        // Keep discovery working if Disk Arbitration cannot create a session.
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
        }
    }

    func refresh(force: Bool = false) async {
        if refreshing { refreshAgain = true; return }
        guard !ejecting || force else { return }
        refreshing = true
        defer {
            refreshing = false
            loaded = true
            if refreshAgain { changes?.yield(()) }
        }
        repeat {
            refreshAgain = false
            do {
                let latest = try await loadDrives()
                guard !Task.isCancelled else { return }
                let previous = Set(drives.map(\.identity))
                let unchanged = Set(latest.filter { previous.contains($0.identity) }.map(\.id))
                usage = usage.filter { unchanged.contains($0.key) }
                failures = failures.filter { unchanged.contains($0.key) }
                if drives != latest { drives = latest }
                // A replugged drive can reuse the same BSD id; it must not inherit the user's previous
                // selection.
                selection.formIntersection(unchanged)
                expanded.formIntersection(unchanged)
                // Forget an ejected drive once it is unplugged or one of its volumes is mounted again.
                ejectedIdentities = ejectedIdentities.filter { identity in
                    latest.contains { $0.identity == identity && $0.mountPaths.isEmpty }
                }
                error = nil
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        } while refreshAgain && !Task.isCancelled
    }

    func inspect(_ drive: EjectDrive) async {
        guard !checking.contains(drive.id) else { return }
        checking.insert(drive.id)
        expanded.insert(drive.id)
        defer { checking.remove(drive.id) }
        do {
            let report = try await readUsage(drive)
            guard drives.contains(where: { $0.identity == drive.identity }) else { return }
            // The apps that blocked the eject have all let go: the old "couldn't eject" no longer applies.
            if failures[drive.id] != nil, usage[drive.id]?.users.isEmpty == false, report.users.isEmpty {
                failures[drive.id] = nil
            }
            usage[drive.id] = report
        } catch {
            if failures[drive.id] == nil { failures[drive.id] = error.localizedDescription }
        }
    }

    /// An app quit: a drive it kept from ejecting may be free now, so the failed drives are checked again.
    func applicationQuit() async {
        for drive in drives where failures[drive.id] != nil && usage[drive.id]?.users.isEmpty == false {
            await inspect(drive)
        }
    }

    func mount(_ volume: EjectVolume, of drive: EjectDrive) async {
        guard !mounting.contains(volume.id), !ejecting else { return }
        mounting.insert(volume.id)
        mountFailures[drive.id] = nil
        defer { mounting.remove(volume.id) }
        do {
            try await USBEject.mount(volume, of: drive)
        } catch {
            mountFailures[drive.id] = error.localizedDescription
        }
        await refresh()
    }

    func eject(_ ids: Set<String>) async {
        guard !ejecting, !ids.isEmpty else { return }
        let targets = drives.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }
        ejecting = true
        noticeExpiry?.cancel()
        success = nil
        defer { ejecting = false }
        var removed: [String] = []
        for drive in targets {
            failures[drive.id] = nil
            do {
                try await ejectDrive(drive)
                removed.append(drive.name)
                ejectedIdentities.insert(drive.identity)
                selection.remove(drive.id)
                usage[drive.id] = nil
            } catch {
                failures[drive.id] = error.localizedDescription
                usage[drive.id] = nil
                await inspect(drive)
                // macOS says the disk is busy, yet no process of this session holds a file on it: the usual
                // holders are system services this session cannot see.
                if error as? USBEjectError == .busy, let report = usage[drive.id], report.users.isEmpty {
                    failures[drive.id] = String(localized: "Disk kullanımda, ama açık dosyası olan bir uygulama görünmüyor. Büyük olasılıkla Spotlight diski dizinliyor ya da Time Machine kullanıyor; birkaç saniye sonra yeniden dene.")
                }
            }
        }
        if !removed.isEmpty {
            success = String(localized: "\(removed.joined(separator: ", ")) güvenle çıkarıldı.")
            noticeExpiry = Task { [weak self, noticeLifetime] in
                try? await Task.sleep(for: noticeLifetime)
                guard !Task.isCancelled else { return }
                self?.success = nil
            }
        }
        await refresh(force: true)
    }
}
