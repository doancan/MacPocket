import MacPocketAIUsage
import MacPocketUI
import SwiftUI
import UsageCore

/// Every tracked account with its limits and where each appears: the menu bar item and the panels (popover,
/// floating panel, the page's overview). Changes apply at once (ADR 0027).
struct AIUsageLimitCustomizeList: View {
    @ObservedObject var service: AIUsageService
    /// Narrower spacing for the popover.
    var dense = false

    private static let column: CGFloat = 46

    var body: some View {
        VStack(alignment: .leading, spacing: dense ? PocketSpacing.s : PocketSpacing.m) {
            Text("Her limitin menü çubuğunda ve panellerde görünüp görünmeyeceğini seç. Yeni bildirilen limitler her yerde görünür.")
                .font(.caption).foregroundStyle(AIUsagePalette.secondaryText).fixedSize(horizontal: false, vertical: true)
            if service.enabledAccounts.isEmpty {
                Text("Etkin hesap yok.").font(.callout).foregroundStyle(.secondary)
            } else {
                columnHeader
                ForEach(service.enabledAccounts) { account in
                    accountCard(account)
                }
            }
        }
    }

    private var columnHeader: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Text("Menü").frame(width: Self.column).help("Menü çubuğu öğesinde göster")
            Text("Panel").frame(width: Self.column).help("Açılır panelde, yüzen panelde ve genel bakışta göster")
        }
        .font(.caption.weight(.medium)).foregroundStyle(AIUsagePalette.secondaryText)
        .padding(.trailing, dense ? PocketSpacing.s + 2 : 14)
        .accessibilityHidden(true)
    }

    private func accountCard(_ account: AIUsageAccount) -> some View {
        let snapshot = service.snapshot(for: account)
        let rows = service.settings.limitRows(for: account, snapshot: snapshot)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                HStack(spacing: 7) {
                    AIUsageProviderIcon(provider: account.provider, size: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(account.name).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                        Text(account.provider.localizedTitle).font(.caption).foregroundStyle(AIUsagePalette.secondaryText)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: PocketSpacing.s)
                check(isOn: account.showInMenuBar, label: String(localized: "\(account.name): menü çubuğunda göster")) { shown in
                    var updated = account
                    updated.showInMenuBar = shown
                    service.update(updated)
                }
                check(isOn: account.showInPanel, label: String(localized: "\(account.name): panellerde göster")) { shown in
                    var updated = account
                    updated.showInPanel = shown
                    service.update(updated)
                }
            }
            if rows.isEmpty {
                Text(AIUsageText.status(snapshot)).font(.caption).foregroundStyle(AIUsagePalette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Divider()
                ForEach(rows) { row in limitRow(row, account: account) }
                menuBarValuePicker(account, rows: rows)
            }
        }
        .modifier(AIUsageCustomizeCard(dense: dense))
    }

    private func limitRow(_ row: AIUsageLimitRow, account: AIUsageAccount) -> some View {
        let title = AIUsageText.limitTitle(row.limit)
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout).fixedSize(horizontal: false, vertical: true)
                if !row.reported {
                    Text("Şu an bildirilmiyor").font(.caption).foregroundStyle(AIUsagePalette.secondaryText)
                }
            }
            .padding(.leading, 23)
            Spacer(minLength: PocketSpacing.s)
            check(isOn: row.placement.menuBar, label: String(localized: "\(title): menü çubuğunda göster")) { shown in
                service.place(row.limit, of: account, menuBar: shown, panel: row.placement.panel)
            }
            .disabled(!account.showInMenuBar)
            check(isOn: row.placement.panel, label: String(localized: "\(title): panellerde göster")) { shown in
                service.place(row.limit, of: account, menuBar: row.placement.menuBar, panel: shown)
            }
            .disabled(!account.showInPanel)
        }
        .contextMenu { AIUsageLimitMenu(service: service, account: account, limit: row.limit) }
    }

    /// The limit the account's menu bar value shows; only limits on the menu bar can be chosen.
    private func menuBarValuePicker(_ account: AIUsageAccount, rows: [AIUsageLimitRow]) -> some View {
        let choices = rows.filter { $0.reported && $0.placement.menuBar }
        return Picker("Menü çubuğu değeri", selection: Binding(
            get: { choices.contains { $0.pinned } ? account.menuBarLimitID : nil },
            set: { id in service.pinMenuBarLimit(choices.first { $0.key.limitID == id }?.limit, of: account) }
        )) {
            Text("En çok kullanılan limit").tag(String?.none)
            if !choices.isEmpty { Divider() }
            ForEach(choices) { Text(AIUsageText.limitTitle($0.limit)).tag(Optional($0.key.limitID)) }
        }
        .pocketMenuPicker().controlSize(.small).font(.caption)
        .disabled(!account.showInMenuBar || choices.isEmpty)
        .padding(.leading, 23).padding(.top, 2)
    }

    private func check(isOn: Bool, label: String, set: @escaping @MainActor (Bool) -> Void) -> some View {
        Toggle(label, isOn: Binding(get: { isOn }, set: set))
            .toggleStyle(.checkbox).labelsHidden()
            .frame(width: Self.column)
            .accessibilityLabel(label)
    }
}

private struct AIUsageCustomizeCard: ViewModifier {
    let dense: Bool
    func body(content: Content) -> some View {
        if dense {
            content.menuBarSection()
        } else {
            content.padding(14).background(.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.06)) }
        }
    }
}

/// The right-click menu of one limit, wherever the limit is shown.
struct AIUsageLimitMenu: View {
    @ObservedObject var service: AIUsageService
    let account: AIUsageAccount
    let limit: UsageLimit

    var body: some View {
        let account = service.settings.accounts.first { $0.id == self.account.id } ?? self.account
        let placement = service.settings.placement(AIUsageLimitKey(accountID: account.id, limitID: limit.id))
        let pinned = account.menuBarLimitID == limit.id
        Toggle("Menü Çubuğunda Göster", isOn: Binding(get: { placement.menuBar }, set: {
            service.place(limit, of: account, menuBar: $0, panel: placement.panel)
        }))
        Toggle("Panellerde Göster", isOn: Binding(get: { placement.panel }, set: {
            service.place(limit, of: account, menuBar: placement.menuBar, panel: $0)
        }))
        Button("Bu Limiti Gizle") { service.place(limit, of: account, menuBar: false, panel: false) }
            .disabled(placement.isHidden)
        if let group = AIUsageSettings.group(of: limit) {
            Button("“\(group)” Limitlerini Gizle") { service.setGroup(group, of: account, shown: false) }
        }
        Divider()
        if pinned {
            Button("Menü Çubuğunda En Çok Kullanılanı Göster") { service.pinMenuBarLimit(nil, of: account) }
        } else {
            Button("Menü Çubuğu Değeri Olarak Kullan") { service.pinMenuBarLimit(limit, of: account) }
        }
    }
}

/// The right-click menu of an account's header: the account on or off each surface, without removing it.
struct AIUsageAccountMenu: View {
    @ObservedObject var service: AIUsageService
    let account: AIUsageAccount

    var body: some View {
        // The stored account, so a menu built before a change still shows and writes the current switches.
        let account = service.settings.accounts.first { $0.id == self.account.id } ?? self.account
        Toggle("Hesabı Menü Çubuğunda Göster", isOn: Binding(get: { account.showInMenuBar }, set: { shown in
            var updated = account
            updated.showInMenuBar = shown
            service.update(updated)
        }))
        Toggle("Hesabı Panellerde Göster", isOn: Binding(get: { account.showInPanel }, set: { shown in
            var updated = account
            updated.showInPanel = shown
            service.update(updated)
        }))
    }
}

/// The page's list of what the panels leave out, each with a way to bring it back.
struct AIUsageHiddenLimitsSection: View {
    @ObservedObject var service: AIUsageService

    var body: some View {
        let accounts = service.accountsWithHiddenLimits
        if !accounts.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Gizli Limitler").font(.headline)
                Text("Panellerde gösterilmeyen hesaplar ve limitler. Kotaları yine takip edilir.")
                    .font(.caption).foregroundStyle(AIUsagePalette.secondaryText)
                ForEach(accounts) { account in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 7) {
                            AIUsageProviderIcon(provider: account.provider, size: 16)
                            Text(account.name).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            if !account.showInPanel {
                                Button("Hesabı Göster") {
                                    var updated = account
                                    updated.showInPanel = true
                                    service.update(updated)
                                }
                            }
                        }
                        ForEach(service.settings.limitRows(for: account, snapshot: service.snapshot(for: account))
                            .filter { !$0.placement.panel }) { row in
                            hiddenRow(row, account: account)
                        }
                    }
                }
            }
            .controlSize(.small)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.06)) }
        }
    }

    private func hiddenRow(_ row: AIUsageLimitRow, account: AIUsageAccount) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
            VStack(alignment: .leading, spacing: 1) {
                Text(AIUsageText.limitTitle(row.limit)).font(.callout)
                Text(placementText(row, account: account)).font(.caption).foregroundStyle(AIUsagePalette.secondaryText)
            }
            .padding(.leading, 23)
            Spacer()
            if row.reported {
                Text(AIUsageService.percent(service.settings.mode.percent(row.limit.percentUsed)))
                    .font(.callout.weight(.medium).monospacedDigit())
            }
            Button("Göster") { service.place(row.limit, of: account, menuBar: true, panel: true) }
        }
        .contextMenu { AIUsageLimitMenu(service: service, account: account, limit: row.limit) }
    }

    private func placementText(_ row: AIUsageLimitRow, account: AIUsageAccount) -> String {
        let onMenuBar = row.placement.menuBar && account.showInMenuBar
        let place = onMenuBar ? String(localized: "Yalnız menü çubuğunda") : String(localized: "Her yerde gizli")
        return row.reported ? place : place + " · " + String(localized: "Şu an bildirilmiyor")
    }
}
