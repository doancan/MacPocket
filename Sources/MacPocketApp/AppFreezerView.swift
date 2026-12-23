import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// One running app as the freezer page lists it.
struct FreezerAppRow: Identifiable, Equatable {
    struct Source: Equatable {
        let pid: pid_t
        let bundleID: String
        let name: String
        let bundleURL: URL?
        let version: String?
        let isActive: Bool
        /// Why the app can never be frozen; such apps are listed so the person sees why, not left out silently.
        var protection: AppFreezer.Protection? = nil
    }

    let source: Source
    /// Where the app lives and its version, shown only when another running app has the same name (a second
    /// copy, a beta, a web app shim), so the rows can be told apart. The PID is added when even those match.
    let detail: String?
    var id: pid_t { source.pid }

    static func rows(from sources: [Source]) -> [FreezerAppRow] {
        let byName = Dictionary(grouping: sources, by: \.name)
        let sorted = sources.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.pid < $1.pid : order == .orderedAscending
        }
        return sorted.map { source in
            guard let namesakes = byName[source.name], namesakes.count > 1 else { return FreezerAppRow(source: source, detail: nil) }
            let description = location(of: source)
            let ambiguous = namesakes.filter { location(of: $0) == description }.count > 1
            let parts = [description.isEmpty ? nil : description, ambiguous ? "PID \(source.pid)" : nil].compactMap { $0 }
            return FreezerAppRow(source: source, detail: parts.joined(separator: " · "))
        }
    }

    private static func location(of source: Source) -> String {
        let folder = source.bundleURL.map { ($0.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
        let version = source.version.map { String(localized: "Sürüm \($0)") }
        return [folder, version].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Tools → Uygulama Dondurucu.
struct AppFreezerView: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [automatic, rulesItem]
    private static let automatic = SettingsSearchItem("freezer.enabled", section: "", title: "Otomatik dondurma",
                                                      keywords: "app nap battery pil auto freeze")
    private static let rulesItem = SettingsSearchItem("freezer.rules", section: "", title: "Kurallar",
                                                      keywords: "apps delay bekleme uygulama ekle yalnız pilde rules")

    @ObservedObject private var service = AppFreezerService.shared
    @State private var rows: [FreezerAppRow] = []
    @State private var hasBattery = false

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Uygulama Dondurucu",
                              subtitle: "Seçtiğin uygulamalar arka planda bir süre kalınca dondurulur ve işlemci kullanmaz; öne geldiklerinde anında çözülür.",
                              icon: "snowflake") {
                Toggle(Self.automatic.title, isOn: $service.settings.enabled)
                    .pocketSwitch()
                    .help("Kurallardaki uygulamaları bekleme süresi dolunca dondurur. Elle dondurduğun uygulamalar bu anahtardan bağımsızdır; kapatınca hepsi çözülür.")
                    .settingsSearchAnchor(Self.automatic)
            } summary: {
                status
            }
            if !service.moduleRunning {
                PocketMessage("Uygulama Dondurucu modülü kapalı: hiçbir uygulama dondurulmaz. Ayarlar › Modüller’den açabilirsin.", tone: .warning)
            }
            if let notice = service.notice {
                HStack(alignment: .top, spacing: PocketSpacing.s) {
                    PocketMessage(notice, tone: .warning)
                    Button { service.dismissNotice() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Uyarıyı kapat")
                }
            }
            PocketMessage("Ses çalan ya da kaydeden uygulamalar dondurulmaz. Dosya indiren veya senkronize eden uygulamaları ekleme: dondurulduklarında bu işler de durur.", tone: .neutral)
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.l) {
                    rules
                    current
                }
                .padding(.bottom, PocketSpacing.l)
            }
        }
        .pocketPage()
        .onAppear {
            hasBattery = PowerInspector.overview().hasBattery
            reload()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in reload() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in reload() }
        // Which app is in front decides which "Şimdi dondur" is available.
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { _ in reload() }
    }

    private var status: some View {
        let count = service.frozen.count
        return HStack(spacing: PocketSpacing.m) {
            Image(systemName: "snowflake")
                .font(.title3)
                .foregroundStyle(count > 0 ? PocketTone.accent.color : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Group {
                    if count > 0 { Text("\(count) uygulama dondurulmuş") } else { Text("Dondurulmuş uygulama yok") }
                }
                .font(.headline)
                Group {
                    if count > 0 {
                        Text("Birini öne getirdiğinde hemen çözülür.")
                    } else {
                        Text("Kurallardaki uygulamalar bekleme süresi dolunca burada sayılır.")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: PocketSpacing.m)
            Button("Tümünü çöz") { service.thawAll() }
                .disabled(count == 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader(Self.rulesItem.titleKey, icon: "list.bullet")
                .settingsSearchAnchor(Self.rulesItem)
            if service.settings.rules.isEmpty {
                Text("Henüz kural yok. Aşağıdan çalışan bir uygulamayı ekleyebilir ya da Uygulamalar klasöründen seçebilirsin.")
                    .foregroundStyle(.secondary)
            }
            ForEach($service.settings.rules) { $rule in
                let name = Self.name(rule.bundleID)
                HStack(spacing: PocketSpacing.m) {
                    PocketAppIcon(url: NSWorkspace.shared.urlForApplication(withBundleIdentifier: rule.bundleID), size: 24)
                    Text(name)
                    Spacer()
                    // A battery-only rule carried over from another Mac stays visible, so it can be turned off.
                    if hasBattery || rule.onlyOnBattery {
                        Toggle("Yalnız pilde", isOn: $rule.onlyOnBattery)
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                            .help("Mac pilden çalışırken dondurur; adaptöre takınca uygulama çözülür.")
                            .accessibilityLabel("\(name) yalnız pilde dondurulsun")
                    }
                    Picker("Bekleme", selection: $rule.delayMinutes) {
                        ForEach(AppFreezeRule.delayChoices, id: \.self) { Text("\($0) dk sonra").tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .pocketMenuPicker()
                    .accessibilityLabel("\(name) bekleme süresi")
                    Button { service.settings.rules.removeAll { $0.bundleID == rule.bundleID } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(name) kuralını kaldır")
                }
            }
            Button { chooseApplications() } label: { Label("Uygulama ekle…", systemImage: "plus") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private var current: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Çalışan uygulamalar", icon: "app.badge")
            if rows.isEmpty {
                Text("Dondurulabilecek çalışan uygulama yok.").foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                runningRow(row)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private func runningRow(_ row: FreezerAppRow) -> some View {
        let app = row.source
        let isFrozen = service.frozen[app.pid] != nil
        let ruled = service.settings.rules.contains { $0.bundleID == app.bundleID }
        return HStack(spacing: PocketSpacing.m) {
            PocketAppIcon(url: app.bundleURL, size: 22)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                HStack(spacing: PocketSpacing.s) {
                    Text(app.name)
                    if isFrozen {
                        PocketStatusBadge(text: "Donduruldu", systemImage: "snowflake", tone: .accent)
                    } else if app.protection != nil {
                        PocketStatusBadge(text: "Korunuyor", systemImage: "lock", tone: .neutral)
                    } else if let hold = service.holds[app.pid] {
                        holdBadge(hold)
                    } else if app.isActive {
                        PocketStatusBadge(text: "Önde", tone: .neutral)
                    }
                }
                // Shown as text, not only as help: a disabled button may not show its tooltip.
                if let protection = app.protection {
                    Text(Self.protectionReason(protection))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let detail = row.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(app.bundleURL?.path ?? detail)
                }
            }
            Spacer()
            if !ruled, app.protection == nil {
                Button("Kural ekle") { service.settings.rules.append(AppFreezeRule(bundleID: app.bundleID)) }
                    .controlSize(.small)
                    .accessibilityLabel("\(app.name) için kural ekle")
            }
            if isFrozen {
                Button("Çöz") { service.thaw(app.pid) }
                    .controlSize(.small)
                    .accessibilityLabel("\(app.name) uygulamasını çöz")
            } else {
                Button("Şimdi dondur") { service.freezeNow(app.pid, name: app.name) }
                    .controlSize(.small)
                    .disabled(freezeUnavailableReason(app) != nil || service.pendingFreeze != nil)
                    .help(freezeUnavailableReason(app) ?? String(localized: "Uygulama, öne getirene ya da çözene kadar donar."))
                    .accessibilityLabel("\(app.name) uygulamasını şimdi dondur")
                    .accessibilityHint(freezeUnavailableReason(app) ?? String(localized: "Uygulama, öne getirene ya da çözene kadar donar."))
            }
        }
    }

    /// A due app left running because of sound: the rule is working, it is waiting for the sound to stop.
    private func holdBadge(_ hold: FreezeHold) -> some View {
        Group {
            switch hold {
            case .audioInUse:
                PocketStatusBadge(text: "Ses kullanıyor, dondurulmadı", systemImage: "speaker.wave.2", tone: .warning)
                    .help("Ses çalan ya da kaydeden uygulamalar dondurulmaz. Ses durunca dondurulur; bu arada birkaç dakikada bir yeniden bakılır.")
            case .audioUnknown:
                PocketStatusBadge(text: "Ses durumu okunamadı, dondurulmadı", systemImage: "speaker.slash", tone: .warning)
                    .help("Uygulamanın ses çalıp çalmadığı okunamadı; görüşme ya da müzik yarıda kesilmesin diye dondurulmadı.")
            }
        }
    }

    static func protectionReason(_ protection: AppFreezer.Protection) -> String {
        switch protection {
        case .developerTool:
            String(localized: "Terminaller ve kod düzenleyiciler dondurulmaz: içlerinde çalışan derlemeler, sunucular ve oturumlar da dururdu.")
        case .system:
            String(localized: "Sistem uygulamaları dondurulmaz: Mac yanıt vermez hale gelebilir.")
        case .macPocket:
            String(localized: "MacPocket dondurulmaz.")
        }
    }

    /// Why "Şimdi dondur" is off for this app, shown as its help text; nil when it can be pressed.
    private func freezeUnavailableReason(_ app: FreezerAppRow.Source) -> String? {
        if let protection = app.protection { return Self.protectionReason(protection) }
        if !service.moduleRunning { return String(localized: "Uygulama Dondurucu modülü kapalı. Ayarlar › Modüller’den açabilirsin.") }
        if app.isActive { return String(localized: "Öndeki uygulama dondurulamaz. Başka bir uygulamaya geçince dondurabilirsin.") }
        return nil
    }

    private func reload() {
        let sources = NSWorkspace.shared.runningApplications.compactMap { app -> FreezerAppRow.Source? in
            guard app.activationPolicy == .regular, !app.isTerminated, app.processIdentifier != getpid(),
                  let bundleID = app.bundleIdentifier, !bundleID.isEmpty else { return nil }
            let version = app.bundleURL.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String }
            return FreezerAppRow.Source(pid: app.processIdentifier, bundleID: bundleID, name: app.localizedName ?? bundleID,
                                        bundleURL: app.bundleURL, version: version, isActive: app.isActive,
                                        protection: AppFreezer.protection(for: bundleID))
        }
        rows = FreezerAppRow.rows(from: sources)
    }

    private static func name(_ bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundleID
    }

    private func chooseApplications() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let chosen = panel.urls.compactMap { url in Bundle(url: url)?.bundleIdentifier.map { (url: url, bundleID: $0) } }
        let refused = chosen.filter { !AppFreezer.canFreeze($0.bundleID) }
        service.settings.addRules(for: chosen.map(\.bundleID).filter { AppFreezer.canFreeze($0) })
        // One sentence per reason, so a terminal and Finder chosen together each get their own explanation.
        let byReason = Dictionary(grouping: refused) { AppFreezer.protection(for: $0.bundleID) }
        let sentences = [AppFreezer.Protection.developerTool, .system, .macPocket].compactMap { protection -> String? in
            guard let apps = byReason[protection], !apps.isEmpty else { return nil }
            let names = apps.map { FileManager.default.displayName(atPath: $0.url.path).replacingOccurrences(of: ".app", with: "") }
                .formatted(.list(type: .and))
            return String(localized: "\(names) kurala eklenmedi. \(Self.protectionReason(protection))")
        }
        if !sentences.isEmpty { service.show(notice: sentences.joined(separator: " ")) }
    }
}
