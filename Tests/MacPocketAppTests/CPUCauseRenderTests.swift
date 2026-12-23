import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
@testable import MacPocketProcesses

/// Writes images of the Task Manager and the menu bar's CPU popover on a Mac kept busy by a build: compilers that
/// come and go under a shell, an app with helpers, and macOS's own processes. Opt-in (`MACPOCKET_RENDER_DIR`).
/// The readings are made up.
@MainActor
final class CPUCauseRenderTests: XCTestCase {
    private static let cores = Double(ProcessInfo.processInfo.activeProcessorCount)

    /// - Parameter wholeMac: CPU as a share of the whole Mac; nil without a sample.
    private static func process(_ pid: Int32, _ name: String, _ path: String, wholeMac: Double?, parent: Int32 = 1, owner: UInt32 = getuid(),
                                megabytes: UInt64 = 120, shortLived: Double? = nil, shortLivedNames: [String]? = nil) -> ProcessEntry {
        let isOwn = owner == getuid()
        let identity = ProcessIdentity(pid: pid, startSeconds: 1_799_000_000, startMicroseconds: 0, effectiveUserID: owner,
                                       realUserID: owner, executablePath: path)
        return ProcessEntry(pid: pid, name: name, user: isOwn ? "user" : owner == 0 ? "root" : "_windowserver", state: "running",
                            cpuPercent: (wholeMac ?? 0) * cores, cpuSampleAvailable: wholeMac != nil,
                            residentBytes: isOwn ? megabytes << 20 : 0, memorySampleAvailable: isOwn, threadCount: isOwn ? 12 : nil,
                            parentPID: parent, command: path, identity: identity, canTerminate: isOwn,
                            footprintBytes: isOwn ? megabytes << 20 : nil, shortLivedCPUPercent: shortLived.map { $0 * cores },
                            shortLivedNames: shortLivedNames)
    }

    private static let chrome = "/Applications/Safari.app/Contents"
    private static let own: [ProcessEntry] = [
        process(801, "zsh", "/bin/zsh", wholeMac: 32.9, parent: 806, megabytes: 6, shortLived: 32.7, shortLivedNames: ["esbuild", "clang"]),
        process(802, "node", "/usr/local/bin/node", wholeMac: 6.1, parent: 801, megabytes: 910, shortLived: 2.2),
        process(803, "tsc", "/usr/local/bin/tsc", wholeMac: 12.4, megabytes: 640),
        process(804, "Safari", "\(chrome)/MacOS/Safari", wholeMac: 2.4, megabytes: 420),
        process(805, "Safari Helper", "\(chrome)/Helpers/Safari Helper", wholeMac: 3.1, megabytes: 380),
        process(806, "Terminal", "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", wholeMac: 2.2, megabytes: 210),
        process(807, "Finder", "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", wholeMac: 1.8, megabytes: 160),
        process(808, "Music", "/System/Applications/Music.app/Contents/MacOS/Music", wholeMac: 1.1, megabytes: 260),
        process(809, "Mail", "/System/Applications/Mail.app/Contents/MacOS/Mail", wholeMac: 0.6, megabytes: 240),
    ]
    private static let others: [ProcessEntry] = [
        process(410, "WindowServer", "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", wholeMac: 8.9, owner: 88),
        process(411, "fseventsd", "/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/FSEvents.framework/Versions/A/Support/fseventsd",
                wholeMac: 4.6, owner: 0),
    ]

    private func model() -> PocketModel {
        var reading = SystemSnapshot(
            capturedAt: Date(timeIntervalSince1970: 1_800_000_000), hardwareModel: "Mac16,1", logicalCPUCount: Int(Self.cores),
            cpuUserPercent: 61.3, cpuSystemPercent: 17.1, cpuIdlePercent: 21.6, physicalMemoryBytes: 32 << 30, freeMemoryBytes: 6 << 30,
            wiredMemoryBytes: 4 << 30, compressedMemoryBytes: 2 << 30, appMemoryBytes: 12 << 30, uptimeSeconds: 273_600,
            thermalState: "nominal", volumes: [],
            power: PowerSnapshot(source: "AC Power", batteryPresent: false, chargePercent: nil, isCharging: nil, lowPowerMode: false))
        reading.loadAverages = [18.4, 12.2, 9.1]
        let system = reading
        let snapshot = Self.snapshot
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false,
                                readSystemSnapshot: { system }, readProcessSnapshot: { snapshot }, readSleepHolders: { [] },
                                historyStore: PowerHistoryStore(url: FileManager.default.temporaryDirectory
                                    .appendingPathComponent("cpu-cause-\(UUID().uuidString).json")))
        model.suppressResourceAlerts = true
        // The list is kept only while a surface shows it.
        model.navigation.open(PerformanceTab.processes)
        model.setMainWindowVisible(true)
        model.system = system
        model.processes = snapshot.processes
        model.otherUserProcesses = snapshot.otherUserProcesses
        model.unattributedCPUPercent = snapshot.unattributedCPUPercent
        model.lastUpdate = system.capturedAt
        return model
    }

    private static var snapshot: ProcessSnapshot {
        var snapshot = ProcessSnapshot(capturedAt: Date(timeIntervalSince1970: 1_800_000_000), processes: own,
                                       listedProcessCount: own.count + others.count, unreadableProcessCount: 0)
        snapshot.otherUserProcesses = others
        snapshot.unattributedCPUPercent = 2.3
        return snapshot
    }

    func testTaskManagerNamesTheCause() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let model = model()
        for dark in [false, true] {
            for selected in [false, true] {
                let state = ProcessListState()
                if selected, let shell = model.processes.first(where: { $0.name == "zsh" }) { state.choose(shell) }
                let variant = PageRenderHarness.Variant(name: dark ? "dark" : "light", width: 1_100, height: 620, dark: dark, scale: 1)
                try PageRenderHarness.render(ProcessesView(model: model, state: state, focusSearch: .constant(false), forgottenGuard: nil,
                                                           finishWatcher: .shared).padding(24),
                                             name: selected ? "task-manager-details" : "task-manager", into: directory, variants: [variant])
            }
        }
    }

    /// Per core, the rows and the remainder are shares of one core each.
    func testBothSurfacesPerCore() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let saved = UserDefaults.standard.string(forKey: ProcessCPUScale.key)
        UserDefaults.standard.set(ProcessCPUScale.perCore.rawValue, forKey: ProcessCPUScale.key)
        addTeardownBlock { UserDefaults.standard.set(saved, forKey: ProcessCPUScale.key) }
        let model = model()
        try PageRenderHarness.render(ProcessesView(model: model, state: ProcessListState(), focusSearch: .constant(false), forgottenGuard: nil,
                                                   finishWatcher: .shared).padding(24),
                                     name: "task-manager-per-core", into: directory,
                                     variants: [PageRenderHarness.Variant(name: "light", width: 1_100, height: 620, dark: false, scale: 1)])
        try PageRenderHarness.render(PocketMenuBarView(model: model, history: MenuBarHistory.shared, content: .module(.cpu)),
                                     name: "menu-bar-cpu-per-core", into: directory,
                                     variants: [PageRenderHarness.Variant(name: "light", width: PocketMenuBarView.width, height: 560, dark: false,
                                                                          scale: 1)])
    }

    func testTheCPUPopoverNamesTheCause() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let model = model()
        for dark in [false, true] {
            let variant = PageRenderHarness.Variant(name: dark ? "dark" : "light", width: PocketMenuBarView.width, height: 860,
                                                    dark: dark, scale: 1)
            try PageRenderHarness.render(PocketMenuBarView(model: model, history: MenuBarHistory.shared, content: .module(.cpu)),
                                         name: "menu-bar-cpu", into: directory, variants: [variant])
        }
    }
}
