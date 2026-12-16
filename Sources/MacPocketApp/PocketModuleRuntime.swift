import AppKit
import Combine
import MacPocketCore
import MacPocketSSH
import SwiftUI

@MainActor
final class PocketModuleRuntime: ObservableObject {
    static let shared = PocketModuleRuntime()
    @Published private(set) var available = Set(PocketModule.allCases.filter { $0.isAvailable() })
    @Published private(set) var message: String?
    private var lifecycle: ModuleLifecycle?
    private var observer: AnyCancellable?
    private var shuttingDown = false

    private init() {}

    func start(model: PocketModel, statusItem: PocketStatusItemController) {
        guard lifecycle == nil else { return }
        AppFreezerService.recoverAfterCrash()
        RemovedFeatureRecovery.run()
        NightModeService.recoverAfterCrashIfDisabled()
        // Before any module applies pointer settings: put back what a crashed or killed run left changed.
        MousePointerService.recoverAfterCrash()
        MicrophoneMuteService.recoverAfterCrash()
        // Closures defer all singleton access until the module is started.
        lifecycle = ModuleLifecycle(bindings: [
            .windowSwitcher: .init(start: { WindowSwitcherHotkeyController.shared.start() }, stop: { WindowSwitcherHotkeyController.shared.stopForModule() }),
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
                NightModeService.shared.stopForModule()
                DisplayBrightnessService.shared.stopForModule()
            }),
            .freezer: .init(start: { AppFreezerService.shared.start() }, stop: { AppFreezerService.shared.stopForModule() }),
            .screenGrab: .init(start: { ScreenGrabService.shared.start() }, stop: { ScreenGrabService.shared.stopForModule() }, canStop: { !ScreenGrabService.shared.busy }),
            .screenshot: .init(start: { ScreenshotService.shared.start() }, stop: { ScreenshotService.shared.stopForModule() }, canStop: { ScreenshotService.shared.canSuspendModule }),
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
            }, stop: {
                MouseClickFilterService.shared.stopForModule()
                MouseButtonService.shared.stopForModule()
            }),
            .mouseScroll: .init(start: {
                MouseScrollService.shared.start()
                MousePointerService.shared.start()
            }, stop: {
                MousePointerService.shared.stopForModule()
                MouseScrollService.shared.stopForModule()
            }),
            .trackpad: .init(start: { TrackpadGestureService.shared.start() }, stop: { TrackpadGestureService.shared.stopForModule() }),
            .audioOutput: .init(start: {
                AudioOutputService.shared.start()
                MonitorVolumeService.shared.start()
                MicrophoneMuteService.shared.start()
                MusicLaunchGuardService.shared.start()
            }, stop: {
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
            // (it keeps moved tools pointing at the right place, ADR 0014 and 0021).
            .developer: .init(start: {}, stop: {}, canStop: { SimulatorRecordings.shared.active.isEmpty }),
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

    /// Whether the module's services were started (and not stopped since); false before launch reconciles.
    func isRunning(_ module: PocketModule) -> Bool { lifecycle?.running.contains(module) == true }

    func setAvailable(_ module: PocketModule, _ enabled: Bool) {
        guard !shuttingDown else { return }
        if lifecycle?.setAvailable(module, enabled) == false {
            message = Self.busyMessage(module)
        } else {
            message = nil
        }
        refreshAvailability()
    }

    private func reconcile() {
        guard !shuttingDown else { return }
        if let rejected = lifecycle?.reconcile(), let module = PocketModule.allCases.first(where: rejected.contains) {
            message = Self.busyMessage(module)
        }
        refreshAvailability()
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

extension PocketTool {
    var module: PocketModule? {
        switch self {
        case .windowSwitcher: .windowSwitcher
        case .windowLayout: .windowLayout
        case .clipboard: .clipboard
        case .quitGuard: .quitGuard
        case .brightness, .displays: .displays
        case .freezer: .freezer
        case .screenGrab: .screenGrab
        case .screenshot: .screenshot
        // Fare spans two modules (buttons; scrolling and pointer); each tab shows its own module state.
        case .trackpad: .trackpad
        case .audio: .audioOutput
        case .mixer: .mixer
        case .recorder: .recorder
        case .commandBar: .commandBar
        case .shelf: .shelf
        case .dockPreview: .dockPreview
        case .textSnippets: .textSnippets
        case .menuBarOrganizer: .menuBarOrganizer
        default: nil
        }
    }
}

struct PocketModuleSettings: View {
    @ObservedObject private var runtime = PocketModuleRuntime.shared
    @State private var search = ""

    private var matching: [PocketModule] {
        PocketModule.allCases.filter { search.isEmpty || $0.localizedTitle.localizedStandardContains(search) }
    }

    var body: some View {
        Form {
            Section {
                Text("Kullanmadığın modülleri kapat. Kısayolları ve arka plan servisleri durur; ayarların ve geçmişin korunur.")
                    .foregroundStyle(.secondary)
                TextField("Modül ara…", text: $search)
                    .accessibilityLabel("Modül ara")
                if let message = runtime.message {
                    Label(message, systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("modules.message")
                }
            } header: { Text("Modüller") }
            Section {
                ForEach(matching) { module in
                    Toggle(isOn: Binding(get: { runtime.available.contains(module) }, set: { runtime.setAvailable(module, $0) })) {
                        Text(module.localizedTitle)
                    }
                    .accessibilityLabel(Text(verbatim: module.localizedTitle))
                    .accessibilityIdentifier("module.\(module.rawValue)")
                }
                if matching.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            } footer: {
                Text("Bir modülü açmak, aracın kendi ayarlarında kapattığın seçenekleri açmaz. Ekran ve Gece Modu; parlaklık, gece rengi ve ekran ayarlarını birlikte yönetir.")
            }
        }
        .formStyle(.grouped)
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
