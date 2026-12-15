import AppKit
import MacPocketCore
import Observation

/// State of Geliştirici › Araç Zinciri: the installed Xcodes, the selected toolchain and the PATH a new shell gets.
@MainActor
@Observable
final class ToolchainModel {
    enum Phase: Equatable {
        case idle, loading
        case loaded(ToolchainReport)
    }

    private(set) var phase = Phase.idle
    /// A load is running, the first one or a refresh of a report already on screen.
    private(set) var refreshing = false
    /// Each Xcode's size on disk by app path; missing while it is measured.
    private(set) var xcodeSizes: [String: DeveloperStorageSize] = [:]
    /// The last copy to the clipboard, confirmed on screen.
    var notice: String?

    private let inspect: @Sendable () async -> ToolchainReport
    private let measure: @Sendable (String) async -> DeveloperStorageSize?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var sizeTask: Task<Void, Never>?

    init(inspect: @escaping @Sendable () async -> ToolchainReport = { await ToolchainInspector().inspect() },
         measure: @escaping @Sendable (String) async -> DeveloperStorageSize? = ToolchainModel.measureFolder) {
        self.inspect = inspect
        self.measure = measure
    }

    var report: ToolchainReport? {
        if case .loaded(let report) = phase { return report }
        return nil
    }

    /// Reads the toolchain again; the Xcode sizes already measured are kept unless the app changed.
    func load() async {
        generation += 1
        let current = generation
        if report == nil { phase = .loading }
        refreshing = true
        defer { if current == generation { refreshing = false } }
        let report = await inspect()
        guard current == generation, !Task.isCancelled else { return }
        phase = .loaded(report)
        measureSizes(of: report.xcodes)
    }

    /// Stops what the page started; called when it goes away.
    func stop() {
        generation += 1
        refreshing = false
        sizeTask?.cancel()
        sizeTask = nil
    }

    /// One Xcode after another: each is tens of gigabytes in hundreds of thousands of files.
    private func measureSizes(of xcodes: [XcodeInstallation]) {
        sizeTask?.cancel()
        let pending = xcodes.map(\.path).filter { xcodeSizes[$0] == nil }
        xcodeSizes = xcodeSizes.filter { size in xcodes.contains { $0.path == size.key } }
        guard !pending.isEmpty else { return }
        let measure = measure
        sizeTask = Task { [weak self] in
            for path in pending {
                let size = await measure(path)
                // A cancelled walk is partial; it is measured again next time instead of being shown as the size.
                guard !Task.isCancelled, let self else { return }
                self.xcodeSizes[path] = size ?? .unknown
            }
        }
    }

    nonisolated static let measureFolder: @Sendable (String) async -> DeveloperStorageSize? = { path in
        let control = StorageScanControl(maximumDuration: 120)
        return await withTaskCancellationHandler {
            await Task.detached(priority: .utility) { DeveloperStorageMeasurements.size(of: path, control: control) }.value
        } onCancel: {
            control.cancel()
        }
    }

    func copy(_ text: String, confirmation: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        notice = confirmation
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
