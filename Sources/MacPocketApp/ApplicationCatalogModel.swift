import Foundation
import MacPocketCore

enum InstallerScanState: Equatable {
    case idle, loading, loaded
    case failed(String)
}

/// Summary and manager behavior of the Applications page: footprints, installer files and removing the
/// checked apps together.
extension ApplicationWorkspaceModel {
    var catalogQuery: ApplicationCatalogQuery {
        ApplicationCatalogQuery(applications: listedApplications, footprints: footprints, selection: checked)
    }

    var visibleRows: [InstalledApplication] { catalogQuery.rows(filter, search: search, sort: sort) }

    /// Apps that can be ticked: everything listed except protected ones.
    func isCheckable(_ application: InstalledApplication) -> Bool { !application.protected }

    func toggleChecked(_ application: InstalledApplication) {
        guard isCheckable(application) else { return }
        if checked.contains(application.id) { checked.remove(application.id) } else { checked.insert(application.id) }
    }

    /// Ticks every removable app in the current list, or clears them when all are already ticked.
    func toggleAllVisible() {
        let ids = Set(visibleRows.filter(isCheckable).map(\.id))
        if ids.isSubset(of: checked) { checked.subtract(ids) } else { checked.formUnion(ids) }
    }

    func checkUnused() {
        checked = Set(listedApplications.filter { catalogQuery.isUnused($0) && isCheckable($0) }.map(\.id))
        filter = .unused
    }

    // MARK: Footprints

    /// Measures sizes, last use and signatures incrementally; cached apps appear at once. Starting again
    /// cancels the previous pass.
    func measureFootprints() {
        measureTask?.cancel()
        let applications = listedApplications
        measuring = true
        measureFailure = nil
        measureTask = Task { [weak self, footprintCache] in
            do {
                for try await measurement in footprintCache.measure(applications) {
                    self?.footprints[measurement.id] = measurement.footprint
                }
                self?.measuring = false
            } catch is CancellationError {
                // A newer pass replaced this one; it owns `measuring`.
            } catch {
                self?.measuring = false
                self?.measureFailure = error.localizedDescription
            }
        }
    }

    // MARK: Installer files

    var installerBytes: Int64 { installerFiles.reduce(0) { $0 + $1.bytes } }

    func scanInstallers() {
        guard installerState != .loading else { return }
        installerState = .loading
        installerTask = Task { [weak self] in
            do {
                let mounted = await InstallerFileScanner.mountedDiskImages()
                let result = try await InstallerFileScanner.scan(mountedImages: mounted)
                self?.installerFiles = result.files
                self?.installerNotice = Self.installerNotice(result)
                self?.installerState = .loaded
            } catch is CancellationError {
                self?.installerState = .idle
            } catch {
                self?.installerState = .failed(error.localizedDescription)
            }
        }
    }

    /// Folders that could not be read, and disk images left out, said plainly so an empty list is not read as
    /// "nothing here".
    static func installerNotice(_ result: InstallerFileScanner.Result) -> String? {
        var parts: [String] = []
        if !result.unreadable.isEmpty {
            let names = result.unreadable.map { FileManager.default.displayName(atPath: $0.path) }.formatted(.list(type: .and))
            parts.append(String(localized: "\(names) okunamadı; oradaki dosyalar listede yok."))
        }
        if result.diskImagesUnchecked {
            parts.append(String(localized: "Bağlı disk görüntüleri okunamadığı için .dmg dosyaları listelenmedi."))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// The names of the files a confirmation is about: the first five, then how many more.
    func installerNames(_ ids: Set<String>) -> String {
        let names = installerFiles.filter { ids.contains($0.id) }.map(\.name)
        let shown = 5
        let listed = names.prefix(shown).joined(separator: ", ")
        return names.count > shown ? listed + " " + String(localized: "ve \(names.count - shown) dosya daha") : listed
    }

    /// Deletes the chosen installer files for good after revalidating each one.
    @discardableResult
    func deleteInstallers(_ ids: Set<String>) async -> Bool {
        guard installerState != .loading, !busy else { return false }
        let chosen = installerFiles.filter { ids.contains($0.id) }
        guard !chosen.isEmpty else { return false }
        busy = true
        defer { busy = false }
        // A disk image mounted since the scan is in use: deleting it for good would lose what is on it.
        let mounted = await mountedDiskImages()
        var kept: [(name: String, reason: String)] = []
        let deletable = chosen.filter { file in
            guard let reason = InstallerFileScanner.reasonToKeep(file, mounted: mounted) else { return true }
            kept.append((file.name, reason))
            return false
        }
        let results = await removeInstallers(deletable.map(\.request))
        let moved = Set(results.filter(\.succeeded).map(\.id))
        installerFiles.removeAll { moved.contains($0.id) }
        resultMessage = RemovalMode.deletePermanently.completed(moved.count)
        let failures = kept + FileTrashResult.failures(in: results)
        failure = FileTrashResult.failureSummary(failures)
        return failures.isEmpty
    }

    // MARK: Removing checked apps

    /// Deletes every checked app completely and for good (bundle and every leftover found), one after
    /// another. A running app is asked to quit first; one that stays open, a protected app or a failure is
    /// Runs `uninstallChecked` in a task the page can stop between apps.
    func startUninstallChecked() {
        guard batchTask == nil else { return }
        batchStopRequested = false
        batchTask = Task { [weak self] in
            guard let self else { return false }
            defer { self.batchTask = nil }
            return await self.uninstallChecked()
        }
    }
    /// The app being removed is finished, never cut in half; the ones after it stay installed and ticked.
    func stopUninstallChecked() { batchStopRequested = true }

    /// Deletes every checked app completely and for good (bundle and every leftover found), one after
    /// another. A running app is asked to quit first; one that stays open, a protected app or a failure is
    /// reported and the rest continue. A second call while one runs is refused.
    @discardableResult
    func uninstallChecked() async -> Bool {
        guard batchProgress == nil, !busy, !checkingUpdates, updatingToken == nil else {
            failure = UninstallError.alreadyInProgress.localizedDescription
            return false
        }
        let targets = listedApplications.filter { checked.contains($0.id) }
        guard !targets.isEmpty else { return false }
        batchProgress = ""
        defer { batchProgress = nil }
        var failures: [String] = []
        var removed = 0, untouched = 0
        for (index, application) in targets.enumerated() {
            if batchStopRequested { untouched = targets.count - index; break }
            batchProgress = String(localized: "\(index + 1)/\(targets.count) · \(application.name) kaldırılıyor…")
            if let reason = application.protectionReason {
                failures.append(UninstallError.protectedApplication(name: application.name, reason: reason).localizedDescription)
                continue
            }
            let preparation = uninstallPreparation(for: application)
            guard await preparation.prepare() else {
                failures.append(preparation.failure ?? UninstallError.applicationRunning(name: application.name).localizedDescription)
                continue
            }
            do {
                let plan = try UninstallPlanner.plan(application, others: applications)
                if await uninstall(plan, selected: [], everything: true) {
                    removed += 1
                    checked.remove(application.id)
                } else {
                    failures.append(failure ?? String(localized: "\(application.name) kaldırılamadı."))
                }
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        if untouched > 0 { failures.append(String(localized: "Durduruldu; \(untouched) uygulamaya dokunulmadı.")) }
        resultMessage = String(localized: "\(removed) uygulama ve ilişkili dosyaları kalıcı olarak silindi.")
        failure = failures.isEmpty ? nil : failures.prefix(3).joined(separator: "\n")
            + (failures.count > 3 ? "\n" + String(localized: "ve \(failures.count - 3) öğe daha.") : "")
        if removed > 0 { measureFootprints() }
        return failures.isEmpty
    }
}
