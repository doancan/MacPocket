import Foundation

/// Availability is independent of a tool's own settings. Turning a module off preserves those settings.
public enum PocketModule: String, CaseIterable, Identifiable, Sendable {
    case menuBarOrganizer
    case windowSwitcher, windowLayout, clipboard, quitGuard, displays, freezer
    case mouseButtons
    case screenGrab, screenshot, bluetoothBattery, mouseScroll, trackpad, audioOutput, mixer, recorder, commandBar, shelf, dockPreview
    case textSnippets
    // Page-level areas (ADR 0021). Appended so the start order of the earlier modules does not change.
    case aiUsage, weather, ssh, developer, benchmark, networkTools, forgottenProcesses

    public var id: String { rawValue }
    public var availabilityKey: String { "MacPocket.modules.\(rawValue).available" }

    public func isAvailable(in defaults: UserDefaults = .standard) -> Bool {
        // Existing installations retain every tool; missing/corrupt values never silently disable one.
        defaults.object(forKey: availabilityKey) as? Bool ?? true
    }

    public var localizedTitle: String { String(localized: titleResource) }

    /// The title before it is resolved, so a search can also find it in the other language.
    public var titleResource: LocalizedStringResource {
        switch self {
        case .windowSwitcher: "Pencere Geçişi"
        case .windowLayout: "Pencere Yerleşimi"
        case .clipboard: "Pano Geçmişi"
        case .quitGuard: "Kapatma Koruması"
        case .displays: "Ekran ve Gece Modu"
        case .freezer: "Uygulama Dondurucu"
        case .screenGrab: "Ekrandan Al"
        case .screenshot: "Ekran Görüntüsü"
        case .bluetoothBattery: "Bluetooth Pilleri"
        case .mouseScroll: "Fare Kaydırma ve İmleç"
        case .trackpad: "Trackpad"
        case .mouseButtons: "Fare Tuşları"
        case .audioOutput: "Ses Çıkışı"
        case .mixer: "Ses Mikseri"
        case .recorder: "Ekran Kaydı"
        case .commandBar: "Komut Çubuğu"
        case .shelf: "Dosya Rafı"
        case .dockPreview: "Dock Önizlemeleri"
        case .menuBarOrganizer: "Menü Çubuğu Düzenleyici"
        case .textSnippets: "Metin Kısayolları"
        case .aiUsage: "AI Kullanımı"
        case .weather: "Hava Durumu"
        case .ssh: "SSH Yöneticisi"
        case .developer: "Geliştirici"
        case .benchmark: "Performans"
        case .networkTools: "Ağ Yönetimi"
        case .forgottenProcesses: "Unutulan süreçler"
        }
    }
}

/// Lazy, idempotent service ownership. Binding closures must not capture already-created services.
/// A rejected stop leaves both the running service and its saved availability intact.
@MainActor
public final class ModuleLifecycle {
    public struct Binding {
        public var start: () -> Void
        public var stop: () -> Void
        public var canStop: () -> Bool

        public init(start: @escaping () -> Void, stop: @escaping () -> Void, canStop: @escaping () -> Bool = { true }) {
            self.start = start
            self.stop = stop
            self.canStop = canStop
        }
    }

    public private(set) var running: Set<PocketModule> = []
    private let bindings: [PocketModule: Binding]
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard, bindings: [PocketModule: Binding]) {
        self.defaults = defaults
        self.bindings = bindings
    }

    /// Also reconciles preference import/reset. Does not instantiate disabled, never-started services.
    @discardableResult
    public func reconcile() -> Set<PocketModule> {
        var rejected: Set<PocketModule> = []
        for module in PocketModule.allCases {
            guard let binding = bindings[module] else { continue }
            if module.isAvailable(in: defaults) {
                if running.insert(module).inserted { binding.start() }
            } else if running.contains(module) {
                guard binding.canStop() else {
                    defaults.set(true, forKey: module.availabilityKey)
                    rejected.insert(module)
                    continue
                }
                running.remove(module)
                binding.stop()
            }
        }
        return rejected
    }

    @discardableResult
    public func setAvailable(_ module: PocketModule, _ available: Bool) -> Bool {
        if !available, running.contains(module), let binding = bindings[module], !binding.canStop() { return false }
        defaults.set(available, forKey: module.availabilityKey)
        return !reconcile().contains(module)
    }

    /// Whether the running module has work that keeps it from stopping right now.
    public func isBusy(_ module: PocketModule) -> Bool {
        running.contains(module) && bindings[module]?.canStop() == false
    }

    /// Quit only touches services which were started, in reverse start order.
    public func stopAll() {
        for module in PocketModule.allCases.reversed() where running.remove(module) != nil {
            bindings[module]?.stop()
        }
    }
}
