import AppKit
import MacPocketCore

/// Extracts the RAR archives opened in Finder, one after the other, without a MacPocket window.
@MainActor
final class ArchiveExtractionService {
    static let shared = ArchiveExtractionService()

    typealias Extract = @Sendable (_ archive: URL, _ destination: URL,
                                   _ progress: @escaping @Sendable (ArchiveExtractor.Progress) -> Void) async throws -> URL

    struct Failure: Equatable {
        let name: String
        let error: ArchiveExtractionError
    }

    private let extractArchive: Extract
    private let interface: any ArchiveExtractionInterface
    private let waitBeforePanel: @Sendable () async throws -> Void
    private let reportRunning: @MainActor (Bool) -> Void

    private var queue: [URL] = []
    private var status: ArchiveExtractionStatus?
    private var work: Task<Void, Never>?
    private var panelIsDue = false

    init(extract: @escaping Extract = { try await ArchiveExtractor().extract($0, into: $1, progress: $2) },
         interface: any ArchiveExtractionInterface = LiveArchiveExtractionInterface(),
         waitBeforePanel: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(1)) },
         reportRunning: @escaping @MainActor (Bool) -> Void = { running in
             if running { PocketOperationState.shared.begin(.archiveExtraction) } else { PocketOperationState.shared.end(.archiveExtraction) }
         }) {
        extractArchive = extract
        self.interface = interface
        self.waitBeforePanel = waitBeforePanel
        self.reportRunning = reportRunning
    }

    /// Opening several parts of one archive, or an archive that is already waiting, extracts it once.
    func extract(_ urls: [URL]) {
        let known = queue + [status?.archive].compactMap { $0 }
        let added = RARVolumeSet.onePerArchive(known + urls).dropFirst(known.count)
        guard !added.isEmpty else { return }
        queue += added
        status?.count += added.count
        if work == nil { start() } else { showStatus() }
    }

    private func start() {
        reportRunning(true)
        work = Task {
            await run()
            work = nil
            reportRunning(false)
            // Opened after the last archive was done, or after a cancel.
            if !queue.isEmpty { start() }
        }
    }

    /// Stops the running extraction, which removes what it has written so far, and forgets the waiting ones.
    func stop() {
        queue = []
        work?.cancel()
    }

    func waitUntilIdle() async {
        while let work { await work.value }
    }

    private func run() async {
        let panelDelay = Task {
            do { try await waitBeforePanel() } catch { return }
            panelIsDue = true
            showStatus()
        }
        var results: [URL] = [], failures: [Failure] = [], chosenFolders: [URL: URL] = [:]
        var position = 0
        while !queue.isEmpty, !Task.isCancelled {
            let archive = queue.removeFirst()
            position += 1
            status = ArchiveExtractionStatus(archive: archive, position: position, count: position + queue.count)
            showStatus()
            do {
                results.append(try await extract(archive, chosenFolders: &chosenFolders))
            } catch .cancelled {
                // The person's own decision needs no message.
            } catch {
                failures.append(Failure(name: archive.lastPathComponent, error: error))
            }
        }
        panelDelay.cancel()
        panelIsDue = false
        status = nil
        interface.hideProgress()
        if !results.isEmpty { interface.reveal(results) }
        if !failures.isEmpty { interface.report(failures) }
        // An error's window steps back to Finder when it is closed.
        if results.isEmpty, failures.isEmpty { interface.returnToFinder() }
    }

    /// Next to the archive, or in the folder the person chooses when nothing can be written there.
    private func extract(_ archive: URL, chosenFolders: inout [URL: URL]) async throws(ArchiveExtractionError) -> URL {
        let folder = archive.deletingLastPathComponent()
        var destination = chosenFolders[folder] ?? folder
        while true {
            do {
                return try await extractArchive(archive, destination) { progress in
                    Task { @MainActor in self.advance(archive, to: progress) }
                }
            } catch ArchiveExtractionError.destinationNotWritable {
                interface.hideProgress()
                guard !Task.isCancelled, let chosen = await interface.chooseFolder(for: archive.lastPathComponent) else { throw .cancelled }
                chosenFolders[folder] = chosen
                destination = chosen
                showStatus()
            } catch {
                throw error as? ArchiveExtractionError ?? .unexpected(error.localizedDescription)
            }
        }
    }

    private func advance(_ archive: URL, to progress: ArchiveExtractor.Progress) {
        guard status?.archive == archive, progress.writtenBytes >= status?.progress?.writtenBytes ?? 0 else { return }
        status?.progress = progress
        showStatus()
    }

    private func showStatus() {
        guard panelIsDue, let status else { return }
        interface.showProgress(status) { [weak self] in self?.stop() }
    }
}

/// What the progress panel shows.
struct ArchiveExtractionStatus: Equatable {
    let archive: URL
    /// Which of the opened archives this is, from 1.
    let position: Int
    var count: Int
    /// Nil until the archive's contents are listed.
    var progress: ArchiveExtractor.Progress?
}

/// Everything the person sees of an extraction. Nothing here may block the main thread or start a modal session:
/// MacPocket's menus, quitting and logging out go on working.
@MainActor
protocol ArchiveExtractionInterface {
    func showProgress(_ status: ArchiveExtractionStatus, cancel: @escaping @MainActor () -> Void)
    func hideProgress()
    /// Another folder for an archive whose own folder cannot be written to; nil when the person cancels.
    func chooseFolder(for archiveName: String) async -> URL?
    func reveal(_ items: [URL])
    func report(_ failures: [ArchiveExtractionService.Failure])
    func returnToFinder()
}
