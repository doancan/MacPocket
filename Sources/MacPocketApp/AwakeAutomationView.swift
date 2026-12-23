import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI
import UniformTypeIdentifiers

struct AwakeAutomationView: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [enabled, conditions, timeLimit, displayItem, lockItem]
    private static let enabled = SettingsSearchItem("power.awake.automation", section: "Uyanık tut", title: "Koşullu uyanık tutma",
                                                    keywords: "keep awake automation otomasyon")
    private static let conditions = SettingsSearchItem("power.awake.conditions", section: "Uyanık tut", title: "Koşullar",
                                                       keywords: "automation otomasyon app running charging uygulama")
    private static let timeLimit = SettingsSearchItem("power.awake.limit", section: "Uyanık tut", title: "Otomasyonun süre sınırı",
                                                      keywords: "automation limit")
    private static let displayItem = SettingsSearchItem("power.awake.automationDisplay", section: "Uyanık tut",
                                                        title: "Otomasyonda ekranı da açık tut", keywords: "automation display")
    private static let lockItem = SettingsSearchItem("power.awake.automationLock", section: "Uyanık tut",
                                                     title: "Oturum kilitliyken duraklat", keywords: "automation lock pause")

    @ObservedObject var service: AwakeAutomationService
    @State private var selectionError: String?

    /// The limits the picker offers, shortest first.
    static let presetLimitMinutes = [30, 60, 120, 240, 480, 10_080]

    private static func presetTitle(_ minutes: Int) -> LocalizedStringKey {
        switch minutes {
        case 30: "30 dakika"
        case 60: "1 saat"
        case 120: "2 saat"
        case 240: "4 saat"
        case 480: "8 saat"
        default: "7 gün (en uzun)"
        }
    }

    /// A label for a limit the presets do not cover (an imported setting; the core accepts one minute to a week),
    /// so the picker shows the stored value instead of an empty menu. Nil for a preset.
    static func customLimitLabel(minutes: Int, locale: Locale = pocketLocale) -> String? {
        guard !presetLimitMinutes.contains(minutes) else { return nil }
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.days, .hours, .minutes], width: .wide).locale(locale))
    }

    /// Shows the limit a session runs with, which is not the stored number when that is out of range.
    private var limit: Binding<Int> {
        Binding(get: { service.settings.effectiveMinutes }, set: { service.settings.maximumMinutes = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            Toggle(Self.enabled.title, isOn: $service.settings.enabled)
                .pocketSwitchRow().accessibilityLabel(Self.enabled.title)
                .settingsSearchAnchor(Self.enabled)
            if service.settings.enabled {
                Text(service.ownedSessionID != nil ? String(localized: "Koşullu uyanık tutma etkin") : service.status.localizedTitle)
                    .font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                Picker(Self.conditions.title, selection: $service.settings.match) {
                    ForEach(AwakeAutomationMatch.allCases) { Text($0.localizedTitle).tag($0) }
                }.accessibilityLabel(Self.conditions.title)
                    .pocketMenuPicker()
                    .settingsSearchAnchor(Self.conditions)
                ForEach(AwakeAutomationCondition.allCases) { condition in
                    HStack {
                        Toggle(condition.localizedTitle, isOn: Binding(get: { service.settings.conditions.contains(condition) }, set: { on in
                            if on { service.settings.conditions.insert(condition) } else { service.settings.conditions.remove(condition) }
                        })).toggleStyle(.checkbox).accessibilityLabel(Text(condition.localizedTitle))
                        if service.settings.conditions.contains(condition) {
                            Text(service.matching.contains(condition) ? "Sağlandı" : "Bekleniyor").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if service.settings.conditions.contains(.applicationRunning) {
                    ForEach(service.settings.applicationIDs.sorted(), id: \.self) { id in
                        HStack {
                            Text(verbatim: service.settings.applicationNames[id] ?? id).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            Button {
                                var settings = service.settings
                                settings.applicationIDs.remove(id)
                                settings.applicationNames.removeValue(forKey: id)
                                service.settings = settings
                            } label: { Label("Kaldır", systemImage: "minus.circle") }.labelStyle(.iconOnly).help("Kaldır")
                        }.font(.callout)
                    }
                    Button("Uygulama Seç…", action: chooseApp).disabled(service.settings.applicationIDs.count >= 128)
                    if service.settings.applicationIDs.isEmpty {
                        Text("Uygulama koşulunu kullanmak için en az bir uygulama seç.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Picker(Self.timeLimit.title, selection: limit) {
                    if let label = Self.customLimitLabel(minutes: service.settings.effectiveMinutes) {
                        Text(verbatim: label).tag(service.settings.effectiveMinutes)
                        Divider()
                    }
                    ForEach(Self.presetLimitMinutes, id: \.self) { minutes in
                        if minutes == Self.presetLimitMinutes.last { Divider() }
                        Text(Self.presetTitle(minutes)).tag(minutes)
                    }
                }.accessibilityLabel(Self.timeLimit.title)
                    .pocketMenuPicker()
                    .settingsSearchAnchor(Self.timeLimit)
                Toggle(Self.displayItem.title, isOn: $service.settings.keepDisplayAwake)
                    .settingsSearchAnchor(Self.displayItem)
                Toggle(Self.lockItem.title, isOn: $service.settings.pauseWhenLocked)
                    .settingsSearchAnchor(Self.lockItem)
                Text("Koşullar bitince otomasyon durur. Süre sınırı, kilitte geçen süreyi de kapsar; koşullar yeniden sağlanmadan kendiliğinden yenilenmez.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if service.status == .manualPause || service.status == .limitReached {
                    Button("Otomasyonu Yeniden Değerlendir") { service.resume() }
                }
            }
            Text("Elle başlatma ve durdurma önceliklidir. Otomasyon, koşullar önce bozulup yeniden sağlanana kadar bekler; elle başlatılan oturumu değiştirmez.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error = service.error {
                PocketMessage(error, tone: .warning)
                Button("Yeniden Dene") { service.resume() }
            }
            if let selectionError { PocketMessage(selectionError, tone: .warning) }
        }
    }
    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = String(localized: "Koşula Ekle")
        guard panel.runModal() == .OK else { return }
        let result = AwakeAutomationAppPicking.add(urls: panel.urls, to: service.settings)
        selectionError = result.hadUnreadableBundle ? String(localized: "Seçilen paketin uygulama kimliği okunamadı.") : nil
        service.settings = result.settings
    }
}

/// Adds the chosen app bundles to the automation's app list; the warning reflects this pick only.
enum AwakeAutomationAppPicking {
    static let maximumApplications = 128

    static func add(urls: [URL], to settings: AwakeAutomationSettings) -> (settings: AwakeAutomationSettings, hadUnreadableBundle: Bool) {
        var settings = settings
        var hadUnreadableBundle = false
        for url in urls {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, ApplicationUpdateURL.validBundleID(id) else {
                hadUnreadableBundle = true
                continue
            }
            guard settings.applicationIDs.count < maximumApplications || settings.applicationIDs.contains(id) else { break }
            settings.applicationIDs.insert(id)
            settings.applicationNames[id] = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? url.deletingPathExtension().lastPathComponent
        }
        return (settings, hadUnreadableBundle)
    }
}
