import AppKit
import MacPocketCore
import SwiftUI

/// Polls a scan control a few times per second, so progress never floods the main actor no matter
/// how fast the walkers run.
@MainActor
func pollProgress(_ control: StorageScanControl, into update: @escaping @MainActor (StorageScanControl.Snapshot) -> Void) -> Task<Void, Never> {
    Task { @MainActor in
        while !Task.isCancelled {
            update(control.snapshot)
            try? await Task.sleep(for: .milliseconds(250))
        }
    }
}

// MARK: - Volume overview

@MainActor
final class StorageOverviewModel: ObservableObject {
    @Published private(set) var report: StorageOverviewReport?
    /// Live capacity, shown before the first category scan and refreshed after each one.
    @Published private(set) var volume: VolumeCapacity?
    @Published private(set) var scanning = false
    @Published private(set) var progress: StorageScanControl.Snapshot?
    @Published var failure: String?
    private var control: StorageScanControl?
    private var task: Task<Void, Never>?
    private var loaded = false
    private let cache = StorageOverviewCache.standard
    private let home = StorageOverviewOptions().home
    /// Until the cache file was read, "no report" does not yet mean "never measured".
    @Published private(set) var cacheChecked = false

    func loadIfNeeded() {
        // Free space changes between visits and is read on each one; only the cached category scan is loaded once.
        let firstVisit = !loaded
        loaded = true
        let cache = cache
        Task { [weak self] in
            // Off the main thread: sizing purgeable data can take hundreds of milliseconds with many snapshots.
            let current = await Task.detached(priority: .userInitiated) { try? VolumeCapacity.read() }.value
            guard let self else { return }
            if let current, self.volume != current { self.volume = current }
            guard firstVisit else { self.scanIfStale(); return }
            let cached = await Task.detached(priority: .utility) { cache.load() }.value
            // A report of another home folder or volume describes a different disk: showing it would mislead.
            if self.report == nil, let cached, self.volume.map({ cached.describes(home: self.home, volume: $0) }) ?? true {
                self.report = cached
            }
            self.cacheChecked = true
            self.scanIfStale()
        }
    }

    /// Opening the page measures again only when nothing usable is cached or the cache is old; the stale
    /// result stays on screen meanwhile.
    private func scanIfStale() {
        guard cacheChecked, !scanning else { return }
        if let report, !report.isOlderThanRefreshAge() { return }
        scan()
    }

    func scan() {
        guard !scanning else { return }
        let control = StorageScanControl(maximumDuration: 120, maximumEntries: 5_000_000)
        self.control = control
        scanning = true
        failure = nil
        progress = nil
        let cache = cache
        task = Task { [weak self] in
            let poller = pollProgress(control) { self?.progress = $0 }
            defer { poller.cancel() }
            do {
                let report = try await StorageOverviewScanner().scan(StorageOverviewOptions(), control: control)
                guard let self else { return }
                self.report = report
                self.volume = report.volume
                try? await Task.detached(priority: .utility) { try cache.save(report) }.value
            } catch is CancellationError {
                self?.failure = nil
            } catch {
                self?.failure = error.localizedDescription
            }
            self?.scanning = false
            self?.control = nil
        }
    }

    func cancel() {
        control?.cancel()
        task?.cancel()
    }
}

