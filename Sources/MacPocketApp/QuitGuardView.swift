import AppKit
import ApplicationServices
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Tools → Kapatma Koruması: guard ⌘Q and ⌘W against accidental presses.
struct QuitGuardView: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [quitMode, closeMode, holdTime, doublePress, scopeItem] + LastWindowQuitSection.searchItems
    private static let quitMode = SettingsSearchItem("quitGuard.quit", section: "", title: "Uygulamadan çık",
                                                     keywords: "cmd q ⌘Q quit hold basılı tut")
    private static let closeMode = SettingsSearchItem("quitGuard.close", section: "", title: "Pencereyi kapat",
                                                      keywords: "cmd w ⌘W close hold basılı tut")
    private static let holdTime = SettingsSearchItem("quitGuard.hold", section: "Zamanlama", title: "Basılı tutma süresi",
                                                     keywords: "hold duration")
    private static let doublePress = SettingsSearchItem("quitGuard.doublePress", section: "Zamanlama",
                                                        title: "İki basış arasındaki en uzun süre", keywords: "double press interval")
    private static let scopeItem = SettingsSearchItem("quitGuard.scope", section: "Uygulamalar", title: "Koruma kapsamı",
                                                      keywords: "apps exclude hariç")

    @ObservedObject private var service = QuitGuardService.shared
    @ObservedObject private var runtime = PocketModuleRuntime.shared
    @ObservedObject private var closeBehavior = LastWindowQuitService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Kapatma Koruması",
                              subtitle: "⌘Q ve ⌘W’ye yanlışlıkla basınca uygulama ya da pencere kapanmasın; basılı tut veya iki kez bas.",
                              icon: "hand.raised.fill") {
                statusBadge
            } summary: {
                if service.status == .needsPermission {
                    PocketPermissionCard.accessibility(granted: false, detail: "Kısayolları yakalamak için.")
                }
                if service.status == .tapFailed {
                    HStack(spacing: PocketSpacing.m) {
                        PocketMessage("Kısayollar yakalanamadı. Erişilebilirlik iznini kontrol edip yeniden dene.", tone: .critical)
                        Button("Yeniden Dene") { service.configure(retryFailedTap: true) }
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.l) {
                    // The module switch, as on the other input pages; the service's own flag lags behind it
                    // while the runtime starts the module.
                    if !runtime.available.contains(.quitGuard) {
                        PocketModuleOffCard(module: .quitGuard)
                    } else {
                        shortcutCard(.quit, title: Self.quitMode.titleKey, mode: $service.settings.quitMode)
                            .settingsSearchAnchor(Self.quitMode)
                        shortcutCard(.closeWindow, title: Self.closeMode.titleKey, mode: $service.settings.closeMode)
                            .settingsSearchAnchor(Self.closeMode)
                        timing
                        scope
                        LastWindowQuitSection()
                    }
                }
                .padding(.bottom, PocketSpacing.l)
            }
        }
        .pocketPage()
        .onAppear { service.configure() }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch service.status.including(closeBehaviorActive: closeBehavior.moduleRunning && closeBehavior.settings.isActive,
                                        trusted: closeBehavior.trusted) {
        case .active:
            PocketStatusBadge(text: "Etkin", systemImage: "checkmark.circle.fill", tone: .success)
        case .needsPermission:
            PocketStatusBadge(text: "İzin bekliyor", systemImage: "lock", tone: .warning)
        case .tapFailed:
            PocketStatusBadge(text: "Başlatılamadı", systemImage: "exclamationmark.triangle.fill", tone: .critical)
        case .off, .moduleOff:
            PocketStatusBadge(text: "Kapalı", systemImage: "circle", tone: .neutral)
        }
    }

    private func shortcutCard(_ shortcut: GuardedShortcut, title: LocalizedStringKey, mode: Binding<QuitGuardMode>) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(spacing: PocketSpacing.s) {
                Text(verbatim: shortcut.symbol)
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .padding(.horizontal, PocketSpacing.s).padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(title).font(.title3.weight(.semibold))
            }
            GlassTabBar(tabs: QuitGuardMode.allCases.map { GlassTab(id: $0, title: $0.title, symbol: $0.symbol) }, selection: mode, label: Text(title))
                .frame(maxWidth: 460)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private var timing: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Zamanlama", icon: "timer")
            slider(Self.holdTime.titleKey, value: $service.settings.holdDuration, range: QuitGuardSettings.holdRange)
                .settingsSearchAnchor(Self.holdTime)
            slider(Self.doublePress.titleKey, value: $service.settings.doublePressInterval, range: QuitGuardSettings.doublePressRange)
                .settingsSearchAnchor(Self.doublePress)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private func slider(_ title: LocalizedStringKey, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: PocketSpacing.m) {
            Text(title).frame(width: 240, alignment: .leading)
            Slider(value: value, in: range, step: 0.05) { Text(title) }.labelsHidden().frame(maxWidth: 260)
            Text("\(value.wrappedValue.formatted(.number.precision(.fractionLength(2)).locale(pocketLocale))) sn")
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
        }
    }

    private var scope: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Uygulamalar", icon: "app.badge")
            Picker(Self.scopeItem.title, selection: $service.settings.scope) {
                Text("Tüm uygulamalar, listedekiler hariç").tag(QuitGuardSettings.Scope.allExcept)
                Text("Yalnız listedeki uygulamalar").tag(QuitGuardSettings.Scope.only)
            }
            .pickerStyle(.radioGroup)
            .settingsSearchAnchor(Self.scopeItem)
            ForEach(service.settings.apps, id: \.self) { bundleID in
                HStack(spacing: PocketSpacing.s) {
                    PocketAppIcon(url: NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID), size: 20)
                    Text(Self.name(of: bundleID))
                    Text(bundleID).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { service.settings.apps.removeAll { $0 == bundleID } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(Self.name(of: bundleID)) uygulamasını listeden çıkar")
                }
            }
            Button { addApplications() } label: { Label("Uygulama ekle…", systemImage: "plus") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    static func name(of bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundleID
    }

    private func addApplications() {
        service.settings.addApps(Self.chooseApplications().compactMap(\.bundleIdentifier))
    }

    /// The apps the person picks in an open panel; empty when cancelled.
    static func chooseApplications() -> [Bundle] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.compactMap { Bundle(url: $0) }
    }
}

/// Kapatma Koruması › Kapatma davranışı: quit chosen apps when their last window closes.
private struct LastWindowQuitSection: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [quitsWithLastWindow]
    private static let quitsWithLastWindow = SettingsSearchItem("quitGuard.lastWindow", section: "Kapatma davranışı",
                                                                title: "Son penceresi kapanınca uygulamadan çık", keywords: "quit last window")

    @ObservedObject private var service = LastWindowQuitService.shared
    /// Apps the picker turned down, named in a message.
    @State private var refused: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Kapatma davranışı", icon: "rectangle.portrait.and.arrow.right")
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Toggle(Self.quitsWithLastWindow.title, isOn: $service.settings.enabled)
                    .settingsSearchAnchor(Self.quitsWithLastWindow)
                Text("Listedeki bir uygulamanın son penceresini kapattığında uygulama da kapanır; kaydedilmemiş bir belge varsa uygulama önce sorar. Küçültülmüş pencereler ve başka masaüstlerindeki pencereler de sayılır.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if service.needsPermission {
                PocketPermissionCard.accessibility(granted: false, detail: "Pencerelerin kapandığını görmek için.")
            }
            if service.settings.apps.isEmpty {
                Text("Henüz uygulama eklenmedi.").foregroundStyle(.secondary)
            }
            ForEach(service.settings.apps, id: \.self) { bundleID in
                HStack(spacing: PocketSpacing.s) {
                    PocketAppIcon(url: NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID), size: 20)
                    Text(QuitGuardView.name(of: bundleID))
                    Text(bundleID).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { service.settings.apps.removeAll { $0 == bundleID } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(QuitGuardView.name(of: bundleID)) uygulamasını listeden çıkar")
                }
            }
            if !refused.isEmpty {
                PocketMessage(String(localized: "Eklenemedi: \(refused.formatted(.list(type: .and).locale(pocketLocale))). Finder, MacPocket ve yalnız menü çubuğunda ya da arka planda çalışan uygulamalar kapatılmaz."),
                              tone: .warning)
            }
            Button { addApplications() } label: { Label("Uygulama ekle…", systemImage: "plus") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private func addApplications() {
        var added: [String] = []
        var refusedNames: [String] = []
        for bundle in QuitGuardView.chooseApplications() {
            guard let id = bundle.bundleIdentifier, LastWindowQuitRules.canChoose(id), !Self.runsWithoutDockIcon(bundle) else {
                refusedNames.append(FileManager.default.displayName(atPath: bundle.bundlePath).replacingOccurrences(of: ".app", with: ""))
                continue
            }
            if !service.settings.apps.contains(id), !added.contains(id) { added.append(id) }
        }
        refused = refusedNames
        service.settings.apps.append(contentsOf: added)
    }

    /// Menu bar and background apps have no windows to close.
    private static func runsWithoutDockIcon(_ bundle: Bundle) -> Bool {
        let info = bundle.infoDictionary ?? [:]
        return Self.flag(info["LSUIElement"]) || Self.flag(info["LSBackgroundOnly"])
    }

    private static func flag(_ value: Any?) -> Bool {
        (value as? Bool) ?? (value as? NSNumber)?.boolValue ?? ((value as? String).map { $0 == "1" || $0.lowercased() == "true" || $0.uppercased() == "YES" } ?? false)
    }
}

extension QuitGuardMode {
    var title: String {
        switch self {
        case .off: String(localized: "Kapalı")
        case .hold: String(localized: "Basılı tut")
        case .doublePress: String(localized: "İki kez bas")
        }
    }

    var symbol: String {
        switch self {
        case .off: "circle.slash"
        case .hold: "hand.tap"
        case .doublePress: "repeat"
        }
    }
}
