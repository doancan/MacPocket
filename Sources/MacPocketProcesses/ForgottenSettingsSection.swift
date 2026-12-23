import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI
import UserNotifications

/// Settings › İzleme › Unutulan süreçler: the switch, when work counts as forgotten, what to do per kind, pause,
/// the exemptions and the history.
package struct ForgottenSettingsSections: View {
    @Bindable var service: ForgottenGuardService
    let host: ProcessesHost
    @State private var notificationStatus: UNAuthorizationStatus?
    @State private var confirmClearHistory = false

    static let cpuChoices: [Double] = [10, 25, 50, 100]
    static let minuteChoices = [10, 15, 30, 60, 120]
    static let graceChoices = [30, 60, 120, 300]

    /// The rows Settings search finds; each row below takes its label from its item.
    package static let searchItems = [watchItem, batteryItem, graceItem]
    private static let watchItem = SettingsSearchItem("forgotten.watch", section: "Unutulan süreçler", title: "Unutulan süreçleri izle",
                                                      keywords: "forgotten idle runaway cpu boşta", owners: [.forgottenProcesses])
    private static let batteryItem = SettingsSearchItem("forgotten.battery", section: "Unutulan süreçler",
                                                        title: "Pille çalışırken süreyi yarıya indir", keywords: "battery pil",
                                                        owners: [.forgottenProcesses])
    private static let graceItem = SettingsSearchItem("forgotten.grace", section: "Ne yapılsın", title: "Otomatik durdurmadan önce bekle",
                                                      keywords: "auto stop grace otomatik durdur", owners: [.forgottenProcesses])

    package init(service: ForgottenGuardService, host: ProcessesHost) {
        self.service = service
        self.host = host
    }

    package var body: some View {
        Section {
            Toggle(Self.watchItem.title, isOn: $service.settings.enabled)
                .settingsSearchAnchor(Self.watchItem)
            Text("Kimse bakmazken uzun süre işlemci kullanan işleri fark eder: günlerdir açık bir simülatör, bir testin bıraktığı başsız tarayıcı ya da terminali kapatılmış bir sunucu. Varsayılan olarak yalnızca bildirir.")
                .font(.callout).foregroundStyle(.secondary)
            Group {
                HStack {
                    Picker("Eşik", selection: $service.settings.cpuPercent) {
                        ForEach(Self.choices(Self.cpuChoices, including: service.settings.cpuPercent), id: \.self) {
                            Text(verbatim: pocketPercent($0)).tag($0)
                        }
                    }
                    .pocketMenuPicker()
                    Picker("Süre", selection: $service.settings.sustainedMinutes) {
                        ForEach(Self.choices(Self.minuteChoices, including: service.settings.sustainedMinutes), id: \.self) {
                            Text("\($0) dk").tag($0)
                        }
                    }
                    .pocketMenuPicker()
                }
                Text("Eşik bir çekirdeğin yüzdesidir; birbirine ait süreçlerin toplamı sayılır.")
                    .font(.callout).foregroundStyle(.secondary)
                Toggle(Self.batteryItem.title, isOn: $service.settings.stricterOnBattery)
                    .settingsSearchAnchor(Self.batteryItem)
                pauseRow
                notificationRow
            }
            .disabled(!service.settings.enabled)
        } header: { Text(Self.watchItem.section) }

        Section {
            ForEach(ForgottenCategory.allCases, id: \.self) { category in
                Picker(selection: policyBinding(category)) {
                    ForEach(ForgottenPolicy.allCases, id: \.self) { Text(verbatim: ForgottenText.policyTitle($0)).tag($0) }
                } label: {
                    Label(ForgottenText.categoryTitle(category), systemImage: ForgottenText.symbol(category))
                }
                .pocketMenuPicker()
            }
            Picker(Self.graceItem.title, selection: $service.settings.autoGraceSeconds) {
                ForEach(Self.choices(Self.graceChoices, including: service.settings.autoGraceSeconds), id: \.self) {
                    Text("\($0) sn").tag($0)
                }
            }
            .pocketMenuPicker()
            .settingsSearchAnchor(Self.graceItem)
            Text("Otomatik durdurma yalnızca sahipsiz işlere uygulanır: açık bir terminalde, düzenleyicide ya da başka bir uygulamanın altında çalışan hiçbir şey kendiliğinden durdurulmaz. Önce bir bildirim gelir; Çalışmaya devam etsin ile vazgeçebilirsin. Docker ve OrbStack sanal makineleri hiçbir zaman otomatik durdurulmaz.")
                .font(.callout).foregroundStyle(.secondary)
        } header: { Text(Self.graceItem.section) }
        .disabled(!service.settings.enabled)

        Section {
            if service.settings.exemptions.isEmpty {
                Text("Henüz yok. Bir bulguda Yok say › Hep yok say’ı seçtiğinde burada listelenir.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(service.settings.exemptions) { exemption in
                HStack {
                    VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                        Text(verbatim: exemption.label)
                        Text(verbatim: Self.detail(exemption.target)).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Kaldır") { service.removeExemption(exemption) }
                        .accessibilityLabel(String(localized: "\(exemption.label) muafiyetini kaldır"))
                }
            }
        } header: { Text("Hep yok sayılanlar") }

        Section {
            if service.history.isEmpty {
                Text("MacPocket’in durdurduğu ya da yok saydığı işler burada listelenir.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(service.history) { entry in
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: ForgottenText.symbol(entry.category)).foregroundStyle(.secondary).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                        Text(verbatim: entry.title)
                        Text(verbatim: [ForgottenText.historyTitle(entry), ForgottenText.historyOutcome(entry.outcome)]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(verbatim: entry.date.formatted(.dateTime.day().month().hour().minute().locale(AppLocale.twentyFourHour)))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
            if !service.history.isEmpty {
                Button("Geçmişi Temizle…") {
                    if PocketConfirmation.clearForgottenHistory.isSkipped { service.clearHistory() } else { confirmClearHistory = true }
                }
                .pocketConfirmation(Text("Geçmiş temizlensin mi?"), isPresented: $confirmClearHistory, skip: .clearForgottenHistory) {
                    Button("Temizle", role: .destructive) { service.clearHistory() }
                    Button("Vazgeç", role: .cancel) {}
                } message: {
                    Text("MacPocket’in durdurduğu ve yok saydığı işlerin kaydı silinir.")
                }
            }
        } header: { Text("Geçmiş") }
        .task { notificationStatus = await authorizationStatus() }
    }

    @ViewBuilder private var pauseRow: some View {
        HStack {
            if let until = service.activePauseEnd {
                Label(String(localized: "\(until.dayAndTime(date: .abbreviated, time: .shortened)) saatine kadar duraklatıldı"),
                      systemImage: "pause.circle")
                Spacer()
                Button("Sürdür") { service.resume() }
            } else {
                Text("Uyarıları duraklat")
                Spacer()
                ForgottenPauseMenu(service: service)
            }
        }
    }

    @ViewBuilder private var notificationRow: some View {
        if !host.notificationsAvailable() {
            Text("Bildirimler yalnız paketlenmiş MacPocket uygulamasında çalışır; bulgular Görev Yöneticisi’nde görünür.")
                .font(.callout).foregroundStyle(.secondary)
        } else if notificationStatus == .denied {
            HStack {
                Label("MacPocket’ın bildirim izni kapalı; bulgular yalnız uygulamada görünür.", systemImage: "bell.slash")
                    .foregroundStyle(PocketTone.warning.readableTextColor)
                Spacer()
                Button("Bildirim Ayarlarını Aç…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        } else if notificationStatus == .notDetermined || notificationStatus == .provisional {
            HStack {
                Text(notificationStatus == .provisional ? "Bildirimler sessizce Bildirim Merkezi’ne gidiyor." : "Bildirimler henüz istenmedi.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Bildirimlere İzin Ver") {
                    Task {
                        _ = await host.requestNotificationAuthorization()
                        notificationStatus = await authorizationStatus()
                    }
                }
            }
        }
    }

    private func policyBinding(_ category: ForgottenCategory) -> Binding<ForgottenPolicy> {
        Binding(get: { service.settings.policy(for: category) },
                set: { service.settings.policies[category] = $0 })
    }

    /// The fixed choices plus the stored value when it is not one of them (set by an earlier version or by hand).
    static func choices<Value: Comparable>(_ fixed: [Value], including current: Value) -> [Value] {
        fixed.contains(current) ? fixed : (fixed + [current]).sorted()
    }

    private static func detail(_ target: ForgottenExemption.Target) -> String {
        switch target {
        case .executablePath(let path): path
        case .bundleID(let bundleID): bundleID
        case .simulatorUDID(let udid): String(localized: "Simülatör \(udid)")
        case .preset: String(localized: "Hangi Java ya da Python ile çalışırsa çalışsın")
        }
    }

    private func authorizationStatus() async -> UNAuthorizationStatus? {
        guard host.notificationsAvailable() else { return nil }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
