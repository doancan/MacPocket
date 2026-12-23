import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

@MainActor
final class QuickActionService: ObservableObject {
    static let shared = QuickActionService()

    struct Outcome: Equatable {
        let text: String
        let tone: PocketTone
    }

    /// An action waiting for the user's answer on the Hızlı İşlemler page, with the disks it would eject.
    struct PendingConfirmation: Equatable {
        let action: QuickAction
        let volumes: [MountedVolume]
    }

    @Published private(set) var running: QuickAction?
    @Published private(set) var outcome: Outcome?
    @Published private(set) var pending: PendingConfirmation?

    private let defaults: UserDefaults
    private let listVolumes: @MainActor () -> [MountedVolume]
    private let ejectVolumes: @Sendable ([MountedVolume]) async -> VolumeEjectionReport

    init(defaults: UserDefaults = .standard,
         listVolumes: @escaping @MainActor () -> [MountedVolume] = { QuickActionService.ejectableVolumes() },
         ejectVolumes: @escaping @Sendable ([MountedVolume]) async -> VolumeEjectionReport = { await QuickActionService.ejectOnSystem($0) }) {
        self.defaults = defaults
        self.listVolumes = listVolumes
        self.ejectVolumes = ejectVolumes
    }

    /// Whether `action` should ask before it runs. Emptying the Trash always asks, because it can't be undone; Mac
    /// sleep and ejecting ask until the user ticks "Don't ask again", and ejecting with no disk has nothing to ask.
    static func asksFirst(_ action: QuickAction, volumes: [MountedVolume], defaults: UserDefaults = .standard) -> Bool {
        if action == .ejectDisks && volumes.isEmpty { return false }
        return asksFirst(action, defaults: defaults)
    }

    /// Whether `action` asks before it runs, before knowing which disks are attached; menus use it to promise a
    /// question ("…") only when one comes.
    static func asksFirst(_ action: QuickAction, defaults: UserDefaults = .standard) -> Bool {
        guard action.needsConfirmation else { return false }
        guard let confirmation = confirmation(for: action) else { return true }
        return !confirmation.isSkipped(in: defaults)
    }

    /// The "Don't ask again" setting of a confirm-first action; nil for one that always asks.
    static func confirmation(for action: QuickAction) -> PocketConfirmation? {
        switch action {
        case .sleepMac: .sleepMac
        case .ejectDisks: .ejectDisks
        default: nil
        }
    }

    /// Runs `action`, or, when it asks first, keeps the question for the Hızlı İşlemler page and returns true so
    /// the caller opens that page. Every entry point (the page, Overview, the Command Bar) comes through here.
    @discardableResult
    func request(_ action: QuickAction, completion: (@MainActor (Outcome?) -> Void)? = nil) -> Bool {
        let volumes = action == .ejectDisks ? listVolumes() : []
        guard Self.asksFirst(action, volumes: volumes, defaults: defaults) else {
            perform(action, volumes: volumes, completion: completion)
            return false
        }
        pending = PendingConfirmation(action: action, volumes: volumes)
        return true
    }

    /// The user confirmed `pending`; ejecting takes exactly the disks the question listed, and only while they
    /// are still the same disks. The view passes the question it showed, because the dialog may report its
    /// dismissal before it runs the button.
    func confirm(_ pending: PendingConfirmation, completion: (@MainActor (Outcome?) -> Void)? = nil) {
        self.pending = nil
        perform(pending.action, volumes: pending.volumes, recheck: true, completion: completion)
    }

    func cancelConfirmation() { pending = nil }

    private func perform(_ action: QuickAction, volumes: [MountedVolume], recheck: Bool = false,
                         completion: (@MainActor (Outcome?) -> Void)? = nil) {
        guard running == nil else {
            let busy = Outcome(text: String(localized: "Devam eden hızlı işlemin bitmesini bekle."), tone: .warning)
            outcome = busy
            completion?(busy)
            return
        }
        running = action
        outcome = nil
        let (attached, skipped) = recheck && action == .ejectDisks
            ? VolumeEjection.stillAttached(volumes, current: listVolumes()) : (volumes, [])
        Task {
            let result = action == .ejectDisks ? await eject(attached, skipped: skipped) : await Self.run(action)
            running = nil
            outcome = result
            completion?(result)
        }
    }

    func dismiss() { outcome = nil }

    /// Runs every action except ejecting, which needs the disks it was asked about.
    private static func run(_ action: QuickAction) async -> Outcome? {
        switch action {
        case .lockScreen:
            if lockScreen() { return nil }
            return await pmset("displaysleepnow")
        case .sleepDisplay:
            return await pmset("displaysleepnow")
        case .sleepMac:
            return await pmset("sleepnow")
        case .toggleDarkMode:
            return await appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode",
                                     success: nil)
        case .toggleDesktopIcons:
            return await toggleDesktopIcons()
        case .ejectDisks:
            return nil
        case .emptyTrash:
            // Finder answers only when the Trash is empty, which takes minutes for a large one; it goes on after the
            // wait ends, and the other tiles are not held up for it.
            return await appleScript("tell application \"Finder\" to empty trash", success: String(localized: "Çöp Sepeti boşaltıldı."),
                                     stillRunning: String(localized: "Finder Çöp Sepeti’ni boşaltmaya devam ediyor."))
        }
    }

    /// Stopping osascript does not stop what it asked another app to do: a time-out there is not a failure.
    static func failure(_ error: Error, stillRunning: String?) -> Outcome {
        if let stillRunning, error as? BoundedProcess.Failure == .timedOut { return Outcome(text: stillRunning, tone: .neutral) }
        return Outcome(text: error.localizedDescription, tone: .warning)
    }

    /// The login framework's immediate lock, the same call the menu bar lock item uses.
    private static func lockScreen() -> Bool {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
              let symbol = dlsym(handle, "SACLockScreenImmediate") else { return false }
        typealias Lock = @convention(c) () -> Int32
        return unsafeBitCast(symbol, to: Lock.self)() == 0
    }

    /// pmset returns at once; the limit only guards against a stuck power daemon.
    private static func pmset(_ command: String) async -> Outcome? {
        do {
            let result = try await BoundedProcess.run("/usr/bin/pmset", [command], timeout: 10)
            return result.status == 0 ? nil
                : Outcome(text: String(localized: "İşlem tamamlanamadı (\(result.status))."), tone: .warning)
        } catch {
            return Outcome(text: error.localizedDescription, tone: .warning)
        }
    }

    /// Through osascript, off the main thread with a time limit, so a busy Finder can't stall MacPocket.
    /// `stillRunning` is what to say when the time runs out while the work goes on in the other app.
    private static func appleScript(_ source: String, success: String?, timeout: TimeInterval = 60,
                                    stillRunning: String? = nil) async -> Outcome? {
        let result: BoundedProcess.Result
        do {
            result = try await BoundedProcess.run("/usr/bin/osascript", ["-e", source], timeout: timeout)
        } catch {
            return failure(error, stillRunning: stillRunning)
        }
        guard result.status != 0 else { return success.map { Outcome(text: $0, tone: .success) } }
        if result.errorOutput.contains("-1743") {
            return Outcome(text: String(localized: "macOS izin vermedi. Sistem Ayarları › Gizlilik ve Güvenlik › Otomasyon’da MacPocket’e izin ver."),
                           tone: .warning)
        }
        if result.errorOutput.contains("-128") { return nil } // the user cancelled Finder's own confirmation
        let message = result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        return Outcome(text: message.isEmpty ? String(localized: "İşlem tamamlanamadı.") : message, tone: .warning)
    }

    private static func toggleDesktopIcons() async -> Outcome? {
        let shown = desktopIconsVisible
        do { try await setDesktopIcons(visible: !shown) } catch { return Outcome(text: error.localizedDescription, tone: .warning) }
        return Outcome(text: shown ? String(localized: "Masaüstü simgeleri gizlendi.") : String(localized: "Masaüstü simgeleri gösteriliyor."),
                       tone: .success)
    }

    static var desktopIconsVisible: Bool {
        (SystemHiddenSettingsStore().read("CreateDesktop", domain: .finder) as? NSNumber)?.boolValue ?? true
    }

    /// Showing again deletes the key, leaving Finder exactly as macOS ships it. Restarts Finder.
    static func setDesktopIcons(visible: Bool) async throws {
        guard SystemHiddenSettingsStore().write(visible ? nil : .bool(false), key: "CreateDesktop", domain: .finder) else {
            throw NSError(domain: "MacPocket.desktop", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "Finder ayarı kaydedilemedi.")])
        }
        try await KillallRestarter().restart(.finder)
    }

    /// File system calls for every mount, which a slow network share can hold up: read off the main thread
    /// (`loadEjectableVolumes`).
    nonisolated static func ejectableVolumes() -> [MountedVolume] {
        let keys: [URLResourceKey] = [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey,
                                      .volumeIsRootFileSystemKey, .volumeLocalizedNameKey,
                                      .volumeUUIDStringKey, .volumeIdentifierKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return MountedVolume(url: url, identity: identity(of: values), name: values.volumeLocalizedName ?? url.lastPathComponent,
                                 isEjectable: values.volumeIsEjectable ?? false, isRemovable: values.volumeIsRemovable ?? false,
                                 isInternal: values.volumeIsInternal ?? true, isRoot: values.volumeIsRootFileSystem ?? false)
        }
        .filter(\.canEject)
    }

    private func eject(_ volumes: [MountedVolume], skipped: [VolumeEjectionReport.Failure]) async -> Outcome {
        guard !volumes.isEmpty || !skipped.isEmpty else { return Outcome(text: String(localized: "Çıkarılacak disk yok."), tone: .neutral) }
        let report = volumes.isEmpty ? VolumeEjectionReport(ejected: [], failures: []) : await ejectVolumes(volumes)
        let combined = VolumeEjectionReport(ejected: report.ejected, failures: skipped + report.failures)
        return Outcome(text: combined.summary, tone: combined.succeeded ? .success : .warning)
    }

    /// Reads the volumes off the main thread.
    static func loadEjectableVolumes() async -> [MountedVolume] {
        await Task.detached(priority: .userInitiated) { ejectableVolumes() }.value
    }

    /// Unmounting waits for apps that hold the disk (Spotlight, Time Machine), so it goes through FileManager's
    /// asynchronous call and never blocks the main thread.
    static func ejectOnSystem(_ volumes: [MountedVolume]) async -> VolumeEjectionReport {
        await VolumeEjection.eject(volumes, eject: { url in
            do {
                try await FileManager.default.unmountVolume(at: url, options: [.allPartitionsAndEjectDisk, .withoutUI])
            } catch {
                throw ejectRefusal(error) { NSRunningApplication(processIdentifier: $0)?.localizedName ?? processName($0) }
            }
        }, isMounted: isMounted)
    }

    /// The kernel's name for a process, which is all a daemon without an app bundle has.
    nonisolated static func processName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let name = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return name.isEmpty ? nil : name
    }

    struct EjectRefusal: LocalizedError, Equatable {
        let errorDescription: String?
    }

    /// macOS only says the disk "could not be ejected"; the process that refused (its dissenter) says why.
    nonisolated static func ejectRefusal(_ error: Error, appName: (pid_t) -> String?) -> EjectRefusal {
        let nsError = error as NSError
        guard let pid = (nsError.userInfo[NSFileManagerUnmountDissentingProcessIdentifierErrorKey] as? NSNumber)?.int32Value,
              pid > 0 else { return EjectRefusal(errorDescription: nsError.localizedDescription) }
        if let name = appName(pid) { return EjectRefusal(errorDescription: String(localized: "\(name) kullanıyor")) }
        return EjectRefusal(errorDescription: String(localized: "kullanımda, PID \(String(pid))"))
    }

    /// The volume UUID when the file system has one, else the mount's own identifier; both outlive a path being
    /// reused by another disk. Nil when macOS gives neither.
    nonisolated private static func identity(of values: URLResourceValues) -> String? {
        if let uuid = values.volumeUUIDString { return "uuid:\(uuid)" }
        return values.volumeIdentifier.map { "id:\(String(describing: $0))" }
    }

    private static let isMounted: VolumeEjection.IsMounted = { url in
        let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []
        return mounted.contains { $0.standardizedFileURL.path == url.standardizedFileURL.path }
    }
}

/// Tools → Hızlı İşlemler: one-click system actions in a grid of equal tiles.
struct QuickActionsView: View {
    @ObservedObject private var service = QuickActionService.shared
    /// Read when the page appears and on every mount change, never while SwiftUI builds the view.
    @State private var volumes: [MountedVolume] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                PocketPageHeading(title: "Hızlı İşlemler", subtitle: "Sık yapılan sistem işlemlerini tek tıkla çalıştır.", icon: "bolt.circle")
                if let outcome = service.outcome { PocketMessage(outcome.text, tone: outcome.tone) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: PocketSpacing.m)], spacing: PocketSpacing.m) {
                    ForEach(QuickAction.allCases) { action in
                        QuickActionTile(action: action, running: service.running == action,
                                        detail: action == .ejectDisks ? ejectDetail : action.detail) {
                            service.request(action)
                        }
                        .disabled(service.running != nil || (action == .ejectDisks && volumes.isEmpty))
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .pocketPage()
        // A question nobody answered must not come back later with a disk list that no longer holds.
        .onDisappear { service.cancelConfirmation() }
        .task { volumes = await QuickActionService.loadEjectableVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in reloadVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in reloadVolumes() }
        .pocketConfirmation(Text("Mac uyutulsun mu?"), isPresented: asking(.sleepMac), skip: .sleepMac) {
            confirmButton("Uyut")
            Button("Vazgeç", role: .cancel) { service.cancelConfirmation() }
        } message: {
            Text("Açık işler uyku boyunca bekler.")
        }
        .pocketConfirmation(Text("Diskler çıkarılsın mı?"), isPresented: asking(.ejectDisks), skip: .ejectDisks) {
            confirmButton("Çıkar")
            Button("Vazgeç", role: .cancel) { service.cancelConfirmation() }
        } message: {
            Text("Çıkarılacak: \(pendingVolumeNames). Bu disklerdeki açık dosyaları önce kaydet.")
        }
        // Emptying the Trash can't be undone, so it keeps a plain dialog without "Don't ask again".
        .confirmationDialog("Çöp Sepeti’ni boşalt", isPresented: asking(.emptyTrash)) {
            confirmButton("Çöp Sepeti’ni boşalt", role: .destructive)
            Button("Vazgeç", role: .cancel) { service.cancelConfirmation() }
        } message: {
            Text("Çöp Sepeti’ndeki öğeler kalıcı olarak silinir; geri alınamaz.")
        }
    }

    private func reloadVolumes() {
        Task { volumes = await QuickActionService.loadEjectableVolumes() }
    }

    /// Presents the question the service holds for `action`; closing it any other way cancels the action.
    private func asking(_ action: QuickAction) -> Binding<Bool> {
        Binding(get: { service.pending?.action == action },
                set: { presented in if !presented, service.pending?.action == action { service.cancelConfirmation() } })
    }

    /// Captures the question on screen, so confirming runs what the user saw even if the dialog reports its
    /// dismissal first.
    private func confirmButton(_ title: LocalizedStringKey, role: ButtonRole? = nil) -> some View {
        let shown = service.pending
        return Button(title, role: role) { if let shown { service.confirm(shown) } }
    }

    private var pendingVolumeNames: String {
        (service.pending?.volumes ?? []).map(\.name).joined(separator: ", ")
    }

    private var ejectDetail: String {
        volumes.isEmpty ? String(localized: "Takılı harici disk yok.")
            : String(localized: "Çıkarılacak: \(volumes.map(\.name).joined(separator: ", "))")
    }
}

private struct QuickActionTile: View {
    let action: QuickAction
    let running: Bool
    let detail: String
    let perform: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        Button(action: perform) {
            HStack(alignment: .top, spacing: PocketSpacing.m) {
                ZStack {
                    PocketIconTile(symbol: action.symbol, tint: action.tint, size: PocketIconSize.item)
                    if running { ProgressView().controlSize(.small).tint(.white) }
                }
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(action.title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pocketCard()
        .overlay {
            let shape = RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)
            let lit = hovering && isEnabled
            shape.fill(action.tint.opacity(lit ? 0.06 : 0))
                .overlay { shape.strokeBorder(action.tint.opacity(lit ? 0.5 : 0), lineWidth: 1) }
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovering)
        .opacity(isEnabled ? 1 : 0.55)
        .onHover { hovering = $0 }
        .accessibilityHint(Text(detail))
    }
}

extension QuickAction {
    var tint: Color {
        switch self {
        case .lockScreen: Color(hex: 0x5F6B7E)
        case .sleepDisplay: PocketTheme.brand
        case .sleepMac: Color(hex: 0x5B4BFF)
        case .toggleDarkMode: Color(light: 0x2C2C34, dark: 0x77777F)
        case .toggleDesktopIcons: Color(hex: 0x00A6C8)
        case .ejectDisks: PocketTheme.disk
        case .emptyTrash: Color(hex: 0xF2545B)
        }
    }
}
