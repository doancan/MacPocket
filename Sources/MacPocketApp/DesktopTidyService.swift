import AppKit
import MacPocketCore
import MacPocketScreenshot
import MacPocketUI

/// Screenshot tool → Masaüstü düzeni: moves screenshots and screen recordings older than a few days off the
/// Desktop, once an hour while the screenshot tool runs, and can put the last run's files back.
@MainActor
final class DesktopTidyService: ObservableObject {
    static let shared = DesktopTidyService()

    /// The last run that moved something, kept so it can be undone after a relaunch.
    struct LastRun: Codable, Equatable {
        var date: Date
        var moves: [DesktopTidyMove]
    }

    @Published private(set) var running = false
    @Published private(set) var lastRun: LastRun?
    @Published private(set) var message: String?
    /// What the page says about captures that are old enough to move now.
    enum Due: Equatable {
        /// The rule is off: the Desktop is not read, so the page asks for no Desktop access.
        case off
        case counting
        case counted(Int)
        /// The Desktop could not be read (permission, a missing folder); the reason is shown.
        case unreadable(String)
    }

    @Published private(set) var due = Due.counting

    /// The number to move now; nil while counting or when the Desktop can't be read.
    var dueCount: Int? {
        if case .counted(let count) = due { count } else { nil }
    }

    private var timer: Timer?
    private var moduleRunning = false
    private var lastCheck = Date.distantPast
    private static let lastRunKey = "MacPocket.screenshot.tidyLastRun"
    private static let keptBackKey = "MacPocket.screenshot.tidyKeptBack"
    /// Files Undo put back on the Desktop, oldest first; no later run moves them again.
    private var keptBack: [DesktopTidyFileKey]

    private init() {
        lastRun = UserDefaults.standard.data(forKey: Self.lastRunKey).flatMap { try? JSONDecoder().decode(LastRun.self, from: $0) }
        keptBack = UserDefaults.standard.data(forKey: Self.keptBackKey).flatMap { try? JSONDecoder().decode([DesktopTidyFileKey].self, from: $0) } ?? []
    }

    private var settings: ScreenshotSettings { ScreenshotService.shared.settings }

    static var defaultFolder: URL {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Screenshots", isDirectory: true)
    }

    var folder: URL { settings.tidyFolder.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Self.defaultFolder }

    private static var desktop: URL { FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0] }

    /// MacPocket's names in both languages and the name macOS uses for its own captures.
    private static var prefixes: [String] {
        var prefixes = [String(localized: "Ekran Resmi"), String(localized: "Ekran Kaydı"),
                        "Ekran Resmi", "Ekran Kaydı", "Screenshot", "Screen Recording"]
        if let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "name") { prefixes.append(custom) }
        return Array(Set(prefixes))
    }

    func start() {
        guard !moduleRunning else { return }
        moduleRunning = true
        scheduleChecks()
        runIfDue()
    }

    /// The periodic check runs only while the rule is on; turning it off leaves nothing waking up.
    private func scheduleChecks() {
        guard moduleRunning, settings.tidyDesktop else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.runIfDue() }
        }
    }

    func stopForModule() {
        moduleRunning = false
        timer?.invalidate()
        timer = nil
    }

    /// Settings changed: the page counts again and asks before anything moves now (`runNow`); the automatic run
    /// waits a full interval.
    func settingsChanged() {
        guard moduleRunning else { return }
        lastCheck = Date()
        scheduleChecks()
        due = .counting
        Task { await countDue() }
    }

    private func runIfDue() {
        guard moduleRunning, settings.tidyDesktop, !running, Date().timeIntervalSince(lastCheck) >= DesktopTidy.interval else { return }
        lastCheck = Date()
        Task { await run(announce: true) }
    }

    /// Counts what a run would move now, for the page.
    func countDue() async {
        guard moduleRunning else { return }
        guard settings.tidyDesktop else {
            due = .off
            return
        }
        let ageDays = settings.tidyAgeDays, prefixes = Self.prefixes, desktop = Self.desktop, keptBack = Set(keptBack)
        let count = await Task.detached(priority: .utility) {
            Result {
                DesktopTidy.candidates(try DesktopTidyRunner.files(in: desktop), prefixes: prefixes, ageDays: ageDays, now: Date(),
                                       keptBack: keptBack).count
            }
        }.value
        switch count {
        case .success(let count): due = .counted(count)
        case .failure(let error): due = .unreadable(error.localizedDescription)
        }
    }

    func runNow() { Task { await run(announce: true) } }

    private func run(announce: Bool) async {
        guard moduleRunning, !running else { return }
        running = true
        defer { running = false }
        let ageDays = settings.tidyAgeDays, action = settings.tidyAction, folder = folder, prefixes = Self.prefixes, desktop = Self.desktop
        let keptBack = Set(keptBack)
        let result = await Task.detached(priority: .utility) { () -> Result<DesktopTidyReport, Error> in
            Result {
                let due = DesktopTidy.candidates(try DesktopTidyRunner.files(in: desktop), prefixes: prefixes, ageDays: ageDays, now: Date(),
                                                 keptBack: keptBack)
                return DesktopTidyRunner().tidy(due, action: action, folder: folder, calendar: .current)
            }
        }.value
        switch result {
        case .failure(let error):
            message = String(localized: "Masaüstü okunamadı: \(error.localizedDescription)")
            due = .unreadable(error.localizedDescription)
        case .success(let report):
            if !report.moved.isEmpty { remember(LastRun(date: Date(), moves: report.moved)) }
            message = Self.failureMessage(report)
            due = .counted(report.failed.count)
            guard announce, !report.moved.isEmpty else { return }
            let text = action == .moveToTrash
                ? String(localized: "\(report.moved.count) eski çekim Masaüstü’nden Çöp Sepeti’ne taşındı.")
                : String(localized: "\(report.moved.count) eski çekim Masaüstü’nden taşındı.")
            PocketToast.show(text, symbol: "sparkles.rectangle.stack",
                             action: .init(title: String(localized: "Toast.undo", defaultValue: "Geri Al")) { [weak self] in self?.undo() })
        }
    }

    func undo() {
        guard let lastRun, !running else { return }
        running = true
        Task {
            let report = await Task.detached(priority: .userInitiated) { DesktopTidyRunner().undo(lastRun.moves) }.value
            running = false
            keepBack(report.restored)
            // Files that could not go back stay listed, so a second try (after freeing the name) can finish.
            // Files that are gone from where they were put can never go back, so they are dropped.
            let left = report.remaining(of: lastRun.moves)
            remember(left.isEmpty ? nil : LastRun(date: lastRun.date, moves: left))
            message = Self.failureMessage(report)
            await countDue()
            if !report.moved.isEmpty {
                PocketToast.show(String(localized: "\(report.moved.count) çekim Masaüstü’ne geri kondu."), symbol: "arrow.uturn.backward")
            }
        }
    }

    func dismissMessage() { message = nil }

    #if DEBUG
    /// Page images (render tests) show these states without reading the Desktop.
    func showForRendering(due: Due, lastRun: LastRun?, message: String?) {
        self.due = due
        self.lastRun = lastRun
        self.message = message
    }
    #endif

    private func keepBack(_ keys: [DesktopTidyFileKey]) {
        guard !keys.isEmpty else { return }
        keptBack = Array((keptBack.filter { !keys.contains($0) } + keys).suffix(DesktopTidy.keptBackLimit))
        if let data = try? JSONEncoder().encode(keptBack) { UserDefaults.standard.set(data, forKey: Self.keptBackKey) }
    }

    private func remember(_ run: LastRun?) {
        lastRun = run
        if let run, let data = try? JSONEncoder().encode(run) {
            UserDefaults.standard.set(data, forKey: Self.lastRunKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.lastRunKey)
        }
    }

    private static func failureMessage(_ report: DesktopTidyReport) -> String? {
        guard let first = report.failed.first else { return nil }
        let detail = String(localized: "“\(first.name)” taşınamadı: \(first.reason)")
        return report.failed.count == 1 ? detail : String(localized: "\(report.failed.count) dosya taşınamadı.") + " " + detail
    }
}
