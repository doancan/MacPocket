import AppKit
import Combine
import MacPocketClipboard
import MacPocketCore
import MacPocketHomebrew
import MacPocketMenuBarOrganizer
import MacPocketProcesses
import MacPocketScreenshot
import MacPocketSSH
import MacPocketUI
import MacPocketWindowSwitcher
import SwiftUI

@MainActor
final class PocketModuleRuntime: ObservableObject {
    static let shared = PocketModuleRuntime()
    @Published private(set) var available = Set(PocketModule.allCases.filter { $0.isAvailable() })
    @Published private(set) var message: String?
    /// The module whose refusal `message` explains, so the message can go once that module's work ends.
    private var refusedModule: PocketModule?
    private var lifecycle: ModuleLifecycle?
    private var observer: AnyCancellable?
    private var shuttingDown = false
    /// The app's model, given by `start`; read when Settings opens, because its window action is set later.
    private weak var model: PocketModel?

    private init() {}

    func start(model: PocketModel, statusItem: PocketStatusItemController) {
        guard lifecycle == nil else { return }
        self.model = model
        AppFreezerService.recoverAfterCrash()
        RemovedFeatureRecovery.run()
        NightModeService.recoverAfterCrashIfDisabled()
        // Before any module applies pointer settings: put back what a crashed or killed run left changed.
        MousePointerService.recoverAfterCrash()
        MicrophoneMuteService.recoverAfterCrash()
        // Closures defer all singleton access until the module is started.
        lifecycle = ModuleLifecycle(bindings: [
            .windowSwitcher: .init(start: { WindowSwitcherHotkeyController.shared.start() }, stop: { [weak self] in
                WindowSwitcherHotkeyController.shared.stopForModule(quitting: self?.shuttingDown == true)
            }),
            .windowLayout: .init(start: { WindowLayoutService.shared.start() }, stop: { WindowLayoutService.shared.stopForModule() }),
            .clipboard: .init(start: { [weak statusItem] in
                ClipboardService.shared.start()
                statusItem?.follow(.clipboard, running: true)
            }, stop: { [weak statusItem] in
                statusItem?.follow(.clipboard, running: false)
                ClipboardService.shared.stopForModule()
            }),
            .quitGuard: .init(start: {
                QuitGuardService.shared.start()
                LastWindowQuitService.shared.start()
            }, stop: {
                LastWindowQuitService.shared.stopForModule()
                QuitGuardService.shared.stopForModule()
            }),
            .displays: .init(start: {
                DisplayBrightnessService.shared.start()
                NightModeService.shared.start()
                DisplaySettingsService.shared.start()
            }, stop: {
                DisplaySettingsService.shared.stopForModule()
                NightModeService.shared.stopForModule(quitting: PocketModuleRuntime.shared.shuttingDown)
                DisplayBrightnessService.shared.stopForModule()
            }),
            .freezer: .init(start: { AppFreezerService.shared.start() }, stop: { AppFreezerService.shared.stopForModule() }),
            .screenGrab: .init(start: { ScreenGrabService.shared.start() }, stop: { ScreenGrabService.shared.stopForModule() }, canStop: { !ScreenGrabService.shared.busy }),
            .screenshot: .init(start: { ScreenshotService.shared.start(); DesktopTidyService.shared.start() },
                          stop: { ScreenshotService.shared.stopForModule(); DesktopTidyService.shared.stopForModule() }, canStop: { ScreenshotService.shared.canSuspendModule }),
            .bluetoothBattery: .init(start: { [weak statusItem] in
                BluetoothBatteryService.shared.start()
                statusItem?.follow(.bluetoothBattery, running: true)
            }, stop: { [weak statusItem] in
                statusItem?.follow(.bluetoothBattery, running: false)
                BluetoothBatteryService.shared.stopForModule()
            }),
            .mouseButtons: .init(start: {
                MouseButtonService.shared.start()
                MouseClickFilterService.shared.start()
            }, stop: { [weak self] in
                MouseClickFilterService.shared.stopForModule()
                MouseButtonService.shared.stopForModule(quitting: self?.shuttingDown == true)
            }),
            .mouseScroll: .init(start: {
                MouseScrollService.shared.start()
                MousePointerService.shared.start()
            }, stop: {
                MousePointerService.shared.stopForModule()
                MouseScrollService.shared.stopForModule()
            }),
            .trackpad: .init(start: { TrackpadGestureService.shared.start() }, stop: { TrackpadGestureService.shared.stopForModule() }),
            .audioOutput: .init(start: { [weak statusItem] in
                AudioOutputService.shared.start()
                MonitorVolumeService.shared.start()
                MicrophoneMuteService.shared.start()
                MusicLaunchGuardService.shared.start()
                statusItem?.follow(.audioOutput, running: true)
            }, stop: { [weak statusItem] in
                statusItem?.follow(.audioOutput, running: false)
                MusicLaunchGuardService.shared.stopForModule()
                MicrophoneMuteService.shared.stopForModule()
                MonitorVolumeService.shared.stopForModule()
                AudioOutputService.shared.stopForModule()
            }),
            .mixer: .init(start: { VolumeMixerService.shared.start() }, stop: { VolumeMixerService.shared.stopForModule() }),
            .recorder: .init(start: { ScreenRecorderService.shared.start() }, stop: { ScreenRecorderService.shared.stopForModule() }, canStop: {
                let recorder = ScreenRecorderService.shared
                return !recorder.isRecording && !recorder.transitioning && !recorder.isSaving
            }),
            .commandBar: .init(start: { [weak model] in if let model { CommandBarService.shared.start(model: model) } }, stop: { CommandBarService.shared.stopForModule() }),
            .shelf: .init(start: { ShelfService.shared.start() }, stop: { ShelfService.shared.stopForModule() }),
            .menuBarOrganizer: .init(start: { MenuBarOrganizerService.shared.start() }, stop: { MenuBarOrganizerService.shared.stopForModule() }),
            .dockPreview: .init(start: { DockPreviewService.shared.start() }, stop: { DockPreviewService.shared.stopForModule() }),
            .textSnippets: .init(start: { TextSnippetService.shared.start() }, stop: { TextSnippetService.shared.stopForModule() }),
            // The menu bar asks for forecasts and quotas only while their items are shown; it follows these modules.
            .aiUsage: .init(start: { [weak statusItem] in statusItem?.follow(.aiUsage, running: true) },
                            stop: { [weak statusItem] in statusItem?.follow(.aiUsage, running: false) }),
            .weather: .init(start: { [weak statusItem] in statusItem?.follow(.weather, running: true) },
                            stop: { [weak statusItem] in statusItem?.follow(.weather, running: false) }),
            .ssh: .init(start: { [weak model] in
                SSHRuntime.shared.start {
                    guard let model else { return }
                    model.navigation.select(.ssh)
                    model.openMainWindow?()
                }
            }, stop: { SSHRuntime.shared.stop() }, canStop: { !SSHRuntime.shared.hasUnsavedChanges }),
            // The Developer page's models live with the page; the storage location service is not part of the module
            // (it keeps moved tools pointing at the right place, ADR 0014 and 0021). Unattended Homebrew updates run
            // only while the module is on (ADR 0028).
            .developer: .init(start: { HomebrewAutoUpdater.shared.start() }, stop: { HomebrewAutoUpdater.shared.stop() },
                              canStop: { SimulatorRecordings.shared.active.isEmpty }),
            .benchmark: .init(start: {}, stop: { BenchmarkModel.created?.releaseForModuleStop() },
                              canStop: { BenchmarkModel.created?.isBusy != true }),
            .networkTools: .init(start: {
                ConnectionWatchService.shared.start()
                LANScannerModel.created?.startForModule()
            }, stop: {
                LANScannerModel.created?.stopForModule()
                ConnectionWatchService.shared.stop()
            }, canStop: { SpeedTestModel.created?.running != true && LANScannerModel.created?.scanning != true }),
            .forgottenProcesses: .init(start: { ForgottenGuardService.shared.startForModule() },
                                       stop: { ForgottenGuardService.shared.stopForModule() })
        ])
        reconcile()
        observer = DefaultsKeyObserver.shared.observe(PocketModule.allCases.map(\.availabilityKey)) { [weak self] in self?.reconcile() }
    }

    /// Opens Settings › Modules with `module` highlighted: where an intent, a link or a shortcut to one of the
    /// module's pages goes while the module is off.
    func showInSettings(_ module: PocketModule? = nil) {
        PocketSettingsNavigation.shared.show(module)
        openSettingsWindow()
    }

    /// Brings the Settings window forward, also before the main window has appeared.
    func openSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let open = model?.openSettingsWindow {
            open()
        } else {
            // Before the main window has appeared the SwiftUI action is not set yet, and the old
            // showSettingsWindow: action no longer opens a SwiftUI Settings scene: use the app menu's Settings item.
            guard let menu = NSApp.mainMenu?.items.first?.submenu,
                  let index = menu.items.firstIndex(where: { $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command })
            else { return }
            menu.performActionForItem(at: index)
        }
    }

    /// Switches the modules on and off to match `target` (a preset, or the set before one to undo it). Returns what
    /// actually changed; a busy module stays on and its message is shown.
    @discardableResult
    func apply(_ target: Set<PocketModule>) -> PocketModuleChange {
        guard !shuttingDown else { return PocketModuleChange(from: available, to: available) }
        let before = available
        let change = PocketModuleChange(from: before, to: target)
        var refused: PocketModule?
        for module in change.turningOn { lifecycle?.setAvailable(module, true) }
        for module in change.turningOff where lifecycle?.setAvailable(module, false) == false {
            refused = refused ?? module
        }
        showRefusal(of: refused)
        refreshAvailability()
        return PocketModuleChange(from: before, to: available)
    }

    /// Whether the module's services were started (and not stopped since); false before launch reconciles.
    func isRunning(_ module: PocketModule) -> Bool { lifecycle?.running.contains(module) == true }

    func setAvailable(_ module: PocketModule, _ enabled: Bool) {
        guard !shuttingDown else { return }
        showRefusal(of: lifecycle?.setAvailable(module, enabled) == false ? module : nil)
        refreshAvailability()
    }

    private func reconcile() {
        guard !shuttingDown else { return }
        if let rejected = lifecycle?.reconcile(), let module = PocketModule.allCases.first(where: rejected.contains) {
            showRefusal(of: module)
        }
        refreshAvailability()
    }

    /// Drops the "finish first" message once the work that refused the switch has ended, so it does not stay up
    /// until another switch is flipped. Called when the module list is shown again.
    func clearFinishedRefusal() {
        guard let refusedModule, lifecycle?.isBusy(refusedModule) != true else { return }
        showRefusal(of: nil)
    }

    private func showRefusal(of module: PocketModule?) {
        refusedModule = module
        message = module.map(Self.busyMessage)
    }

    private func refreshAvailability() {
        let next = Set(PocketModule.allCases.filter { $0.isAvailable() })
        if available != next { available = next }
    }

    private static func busyMessage(_ module: PocketModule) -> String {
        switch module {
        case .recorder:
            String(localized: "Ekran Kaydı modülünü kapatmadan önce kaydı durdur ve dosyanın kaydedilmesini bekle.")
        case .screenshot:
            String(localized: "Bu modülü kapatmadan önce çekimi bitir veya iptal et; düzenleyicideki değişiklikleri kaydet ve dışa aktarmanın bitmesini bekle.")
        case .ssh:
            String(localized: "SSH Yöneticisi modülünü kapatmadan önce değişiklikleri kaydet veya geri al.")
        case .developer:
            String(localized: "Geliştirici modülünü kapatmadan önce simülatör kayıtlarını durdur.")
        case .benchmark:
            String(localized: "Performans modülünü kapatmadan önce testin bitmesini bekle veya testi durdur.")
        case .networkTools:
            String(localized: "Ağ Yönetimi modülünü kapatmadan önce hız testinin veya ağ taramasının bitmesini bekle.")
        default:
            String(localized: "Bu modülü kapatmadan önce devam eden işlemin bitmesini bekle.")
        }
    }

    func shutdown() {
        shuttingDown = true
        observer = nil
        lifecycle?.stopAll()
    }
}

struct DisabledModuleView: View {
    let module: PocketModule
    @ObservedObject private var runtime = PocketModuleRuntime.shared

    var body: some View {
        ContentUnavailableView {
            Label(String(localized: "\(module.localizedTitle) kapalı"), systemImage: "pause.circle")
        } description: {
            Text("Bu modülün arka plan servisleri ve kısayolları durduruldu. Tekrar açtığında kayıtlı ayarlarınla devam edersin.")
        } actions: {
            Button("Modülü Aç") { runtime.setAvailable(module, true) }
                .buttonStyle(.pocketPrimary)
        }
    }
}
