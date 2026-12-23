import Foundation

/// The groups of Settings › Modules, in the order they are shown.
public enum PocketModuleCategory: String, CaseIterable, Identifiable, Sendable {
    case monitoring, windowsAndDock, input, clipboardAndFiles, displayAndAudio, capture, network, developer, ai

    public var id: String { rawValue }

    public var localizedTitle: String { String(localized: titleResource) }

    /// The title before it is resolved, so a search can also find it in the other language.
    public var titleResource: LocalizedStringResource {
        switch self {
        case .monitoring: "İzleme"
        case .windowsAndDock: "Pencereler ve Dock"
        case .input: "Giriş Aygıtları"
        case .clipboardAndFiles: "Pano ve Dosyalar"
        case .displayAndAudio: "Ekran ve Ses"
        case .capture: "Ekran Yakalama"
        case .network: "Ağ"
        case .developer: "Geliştirici"
        case .ai: "AI"
        }
    }

    /// The category's modules in catalog order.
    public var modules: [PocketModule] { PocketModule.allCases.filter { $0.category == self } }
}

extension PocketModule {
    public var category: PocketModuleCategory {
        switch self {
        case .bluetoothBattery, .weather, .forgottenProcesses, .benchmark: .monitoring
        case .windowSwitcher, .windowLayout, .dockPreview, .menuBarOrganizer, .quitGuard, .freezer: .windowsAndDock
        case .mouseButtons, .mouseScroll, .trackpad, .commandBar: .input
        case .clipboard, .shelf, .textSnippets: .clipboardAndFiles
        case .displays, .audioOutput, .mixer: .displayAndAudio
        case .screenGrab, .screenshot, .recorder: .capture
        case .networkTools, .ssh: .network
        case .developer: .developer
        case .aiUsage: .ai
        }
    }

    /// An SF Symbol name.
    public var symbol: String {
        switch self {
        case .windowSwitcher: "macwindow.on.rectangle"
        case .windowLayout: "rectangle.split.2x1"
        case .clipboard: "doc.on.clipboard"
        case .quitGuard: "hand.raised.fill"
        case .displays: "display.2"
        case .freezer: "snowflake"
        case .mouseButtons: "computermouse"
        case .mouseScroll: "arrow.up.arrow.down.circle"
        case .screenGrab: "text.viewfinder"
        case .screenshot: "camera.viewfinder"
        case .bluetoothBattery: "battery.75percent"
        case .trackpad: "rectangle.and.hand.point.up.left"
        case .audioOutput: "hifispeaker.2"
        case .mixer: "slider.vertical.3"
        case .recorder: "record.circle"
        case .commandBar: "command"
        case .shelf: "tray.2"
        case .dockPreview: "dock.rectangle"
        case .menuBarOrganizer: "menubar.rectangle"
        case .textSnippets: "text.badge.plus"
        case .aiUsage: "gauge.with.dots.needle.50percent"
        case .weather: "cloud.sun.fill"
        case .ssh: "server.rack"
        case .developer: "chevron.left.forwardslash.chevron.right"
        case .benchmark: "gauge.with.dots.needle.67percent"
        case .networkTools: "network"
        case .forgottenProcesses: "hourglass"
        }
    }

    /// One line on what the module does, for Settings › Modules.
    public var localizedSummary: String {
        switch self {
        case .windowSwitcher: String(localized: "Açık pencereler arasında klavyeyle geçiş yap.")
        case .windowLayout: String(localized: "Pencereleri kısayollarla yarıya, çeyreğe veya başka ekrana yerleştir.")
        case .clipboard: String(localized: "Kopyaladıklarını sakla, ara ve yeniden yapıştır.")
        case .quitGuard: String(localized: "⌘Q ve ⌘W yanlışlıkla basıldığında uygulamayı açık tut.")
        case .displays: String(localized: "Harici ekran parlaklığı, gece rengi ve çözünürlük ayarları.")
        case .freezer: String(localized: "Arka planda bekleyen uygulamaları dondurup pili ve işlemciyi koru.")
        case .mouseButtons: String(localized: "Farenin yan tuşlarına ve tekerleğine eylem ata.")
        case .mouseScroll: String(localized: "Kaydırma yönünü, hızını ve imleç ivmesini ayarla.")
        case .screenGrab: String(localized: "Ekrandaki metni, QR kodunu ve rengi kısayolla al.")
        case .screenshot: String(localized: "Alan, pencere veya tam ekran çek ve işaretle.")
        case .bluetoothBattery: String(localized: "Bağlı aksesuarların pil düzeyini İstatistik Çubuğu’nda göster.")
        case .trackpad: String(localized: "Trackpad dokunuşlarına ve kaydırmalarına eylem ata.")
        case .audioOutput: String(localized: "Ses çıkışları arasında kısayolla geç, monitör sesini ayarla.")
        case .mixer: String(localized: "Her uygulamanın sesini ayrı ayarla.")
        case .recorder: String(localized: "Ekranı sistem sesi ve mikrofonla kaydet.")
        case .commandBar: String(localized: "Araçları, uygulamaları ve pencereleri tek aramada bul.")
        case .shelf: String(localized: "Dosya, metin ve bağlantıları bir rafta topla.")
        case .dockPreview: String(localized: "Dock simgesinin üzerinde uygulamanın pencerelerini gör.")
        case .menuBarOrganizer: String(localized: "Diğer uygulamaların menü çubuğu simgelerini sırala ve gizle.")
        case .textSnippets: String(localized: "Yazdığın kısaltmaları hazır metinlere dönüştür.")
        case .aiUsage: String(localized: "AI aboneliklerinin kotalarını ve sıfırlanma zamanlarını izle.")
        case .weather: String(localized: "Hava durumunu İstatistik Çubuğu’nda göster.")
        case .ssh: String(localized: "SSH sunucularını, anahtarlarını ve hızlı bağlantıyı yönet.")
        case .developer: String(localized: "Simülatörler, projeler, araç zinciri ve depolama yeri.")
        case .benchmark: String(localized: "İşlemci, GPU, bellek ve disk testleri; stres testi.")
        case .networkTools: String(localized: "Trafik, Wi-Fi, yerel ağ, hız testi, portlar ve hosts dosyası.")
        case .forgottenProcesses: String(localized: "Unutulup işlemciyi yoran süreçleri bul ve haber ver.")
        }
    }

    /// Whether the module does work on its own while the window is closed: timers, sampling, event taps or
    /// system observers. Modules that only wait for their shortcut or their page are not counted.
    public var runsInBackground: Bool {
        switch self {
        case .windowLayout, .screenGrab, .screenshot, .recorder, .commandBar, .developer, .benchmark: false
        case .windowSwitcher, .clipboard, .quitGuard, .displays, .freezer, .mouseButtons, .mouseScroll, .bluetoothBattery,
             .trackpad, .audioOutput, .mixer, .shelf, .dockPreview, .menuBarOrganizer, .aiUsage, .weather, .ssh,
             .networkTools, .forgottenProcesses, .textSnippets: true
        }
    }

    /// The privacy permissions the module needs to work, from `PermissionUsageMap`. Notifications are left out:
    /// they only add alerts, the module works without them.
    public var requiredPermissions: [OnboardingPermission] {
        OnboardingPermission.allCases.filter { permission in
            permission != .notifications
                && PermissionUsageMap.usage(permission, availableModules: [self]).activeModules.contains(self)
        }
    }

    /// The modules switched on in `defaults`; a missing or unreadable value counts as on.
    public static func available(in defaults: UserDefaults = .standard) -> Set<PocketModule> {
        Set(allCases.filter { $0.isAvailable(in: defaults) })
    }
}

/// A named set of modules for Settings › Modules. A set that matches none of them is shown as custom.
public enum PocketModulePreset: String, CaseIterable, Identifiable, Sendable {
    case everything, essentials, developer

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .everything: String(localized: "Her Şey")
        case .essentials: String(localized: "Temel")
        case .developer: String(localized: "Geliştirici")
        }
    }

    public var localizedSummary: String {
        switch self {
        case .everything: String(localized: "Her modül açık.")
        case .essentials: String(localized: "Hafif: izleme, pano ve pencere araçları.")
        case .developer: String(localized: "Temel modüller, Geliştirici, Ağ Yönetimi, SSH ve AI Kullanımı.")
        }
    }

    public var modules: Set<PocketModule> {
        switch self {
        case .everything: Set(PocketModule.allCases)
        case .essentials: Self.modules(in: [.monitoring, .clipboardAndFiles, .windowsAndDock])
        case .developer: Self.essentials.modules.union(Self.modules(in: [.developer, .network, .ai]))
        }
    }

    /// The preset whose modules are exactly `enabled`, or nil for a custom set.
    public static func matching(_ enabled: Set<PocketModule>) -> PocketModulePreset? {
        allCases.first { $0.modules == enabled }
    }

    /// What applying the preset to `enabled` turns off and on, in catalog order.
    public func change(from enabled: Set<PocketModule>) -> PocketModuleChange {
        PocketModuleChange(from: enabled, to: modules)
    }

    private static func modules(in categories: Set<PocketModuleCategory>) -> Set<PocketModule> {
        Set(PocketModule.allCases.filter { categories.contains($0.category) })
    }
}

/// The difference between two module sets; used to describe a preset before and after it is applied, and to undo it.
public struct PocketModuleChange: Equatable, Sendable {
    public let turningOff: [PocketModule]
    public let turningOn: [PocketModule]

    public init(from current: Set<PocketModule>, to target: Set<PocketModule>) {
        turningOff = PocketModule.allCases.filter { current.contains($0) && !target.contains($0) }
        turningOn = PocketModule.allCases.filter { !current.contains($0) && target.contains($0) }
    }

    public var isEmpty: Bool { turningOff.isEmpty && turningOn.isEmpty }
}

/// Whether something owned by modules is shown or opened. "Owners" are the modules a page, tool, tab or item
/// belongs to: none means it is part of the core app and always shown; several (the Mouse tool spans buttons and
/// scrolling) mean it is shown while any of them is on.
public enum ModuleVisibility {
    public static func isVisible(owners: Set<PocketModule>, available: Set<PocketModule>) -> Bool {
        owners.isEmpty || !owners.isDisjoint(with: available)
    }

    /// `items` without those whose owners are all off, in their order.
    public static func visible<Item>(_ items: [Item], available: Set<PocketModule>,
                                     owners: (Item) -> Set<PocketModule>) -> [Item] {
        items.filter { isVisible(owners: owners($0), available: available) }
    }

    /// The module to show in Settings › Modules instead of opening a destination whose owners are all off: the first
    /// in catalog order. Nil when the destination can open.
    public static func blockingModule(owners: Set<PocketModule>, available: Set<PocketModule>) -> PocketModule? {
        guard !isVisible(owners: owners, available: available) else { return nil }
        return PocketModule.allCases.first(where: owners.contains)
    }
}
