import AppKit
import MacPocketAIUsage
import MacPocketCore
import MacPocketUI
import SwiftUI
import UsageCore
import MacPocketShared

struct AIUsageDetailView: View {
    @ObservedObject var service: AIUsageService
    /// The popover's own customize mode: the limits list replaces the cards until Done.
    @State private var customizing: Bool
    init(service: AIUsageService = .shared, customizing: Bool = false) {
        self.service = service
        _customizing = State(initialValue: customizing)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if customizing {
                    Text("Limitleri Özelleştir").font(.callout.weight(.semibold))
                    Spacer()
                    Button("Bitti") { customizing = false }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                } else {
                    Text(service.settings.mode.localizedTitle).font(.caption).foregroundStyle(AIUsagePalette.secondaryText)
                    Spacer()
                    Button { Task { await service.refresh(manual: true) } } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                        .labelStyle(.iconOnly).disabled(!service.active || !service.refreshing.isEmpty)
                        .help(service.refreshHelp)
                    Button { customizing = true } label: { Label("Limitleri Özelleştir", systemImage: "checklist") }
                        .labelStyle(.iconOnly).help("Limitleri Özelleştir")
                        .disabled(service.enabledAccounts.isEmpty)
                    Button { AIUsageIntegration.openSettingsWindow?() } label: { Label("Hesaplar", systemImage: "slider.horizontal.3") }
                        .labelStyle(.iconOnly)
                }
            }.controlSize(.small).buttonStyle(.borderless)
            if service.settings.accounts.isEmpty {
                AIUsageEmptyView { AIUsageIntegration.openSettingsWindow?() }
            } else if service.enabledAccounts.isEmpty {
                Text("Tüm hesaplar duraklatıldı. Takibi sürdürmek için Hesaplar’dan bir hesabı etkinleştir.")
                    .font(.callout).foregroundStyle(.secondary)
            } else if customizing {
                ScrollView { AIUsageLimitCustomizeList(service: service, dense: true) }.frame(maxHeight: 440)
            } else if service.panelAccounts.isEmpty {
                AIUsageAllHiddenNotice { customizing = true }
            } else {
                ScrollView {
                    // One card per account, as the other panel tabs group their readings.
                    VStack(spacing: PocketSpacing.s) {
                        ForEach(service.panelAccounts) { account in
                            AIUsageAccountQuotaView(account: account, snapshot: service.panelSnapshot(for: account), settings: service.settings,
                                refreshing: service.refreshing.contains(account.id), dense: true, service: service,
                                onCustomize: { customizing = true })
                                .menuBarSection()
                        }
                    }
                }.frame(maxHeight: 440)
            }
            if !service.active && !customizing { Button("AI kullanım takibini etkinleştir") { AIUsageIntegration.shared.enableMenuBar() } }
            if let error = service.storageError { AIUsageNoticeLabel(text: error) }
            HStack {
                Text("Yüzen panel").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Toggle("Yüzen kota panelini göster", isOn: Binding(get: { service.settings.floatingPanel }, set: { value in
                    var settings = service.settings
                    settings.floatingPanel = value
                    service.setSettings(settings)
                })).labelsHidden().pocketSwitch()
            }
        }
    }
}

struct AIUsageDashboardView: View {
    @ObservedObject var service: AIUsageService
    let onAdd: () -> Void
    let onCustomize: () -> Void
    var onRemove: ((AIUsageAccount) -> Void)?
    var body: some View {
        if service.settings.accounts.isEmpty { AIUsageEmptyView(onAdd: onAdd).frame(maxWidth: .infinity, maxHeight: .infinity) }
        else if service.enabledAccounts.isEmpty {
            ContentUnavailableView {
                Label("Hesaplar duraklatıldı", systemImage: "pause.circle")
            } description: { Text("Tüm hesaplar duraklatıldı. Takibi sürdürmek için Hesaplar’dan bir hesabı etkinleştir.") }
        } else {
            ScrollView {
                LazyVStack(spacing: PocketSpacing.m) {
                    if service.panelAccounts.isEmpty { AIUsageAllHiddenNotice(onCustomize: onCustomize).padding(.vertical, PocketSpacing.m) }
                    ForEach(service.panelAccounts) { account in
                        AIUsageAccountQuotaView(account: account, snapshot: service.panelSnapshot(for: account), settings: service.settings,
                            refreshing: service.refreshing.contains(account.id), service: service, onCustomize: onCustomize,
                            onRemove: onRemove.map { remove in { remove(account) } })
                            .padding(14).background(.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.06)) }
                    }
                    AIUsageHiddenLimitsSection(service: service)
                }.padding(.horizontal, 22).padding(.vertical, 14)
            }
        }
    }
}

struct AIUsageEmptyView: View {
    let onAdd: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 18) {
                ForEach(AIUsageProvider.allCases) { AIUsageProviderIcon(provider: $0, size: 26) }
            }.padding(.bottom, PocketSpacing.xs)
            Text("Kotanı tek bakışta gör.").font(.title3.weight(.semibold))
            Text("Claude, Codex, Grok, Antigravity ve GLM hesaplarını ekle; oturum ve haftalık limitlerini birlikte izle.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button("İlk Hesabı Ekle", systemImage: "plus", action: onAdd).buttonStyle(.pocketPrimary)
        }.padding(PocketSpacing.xl).frame(maxWidth: 400)
    }
}

/// Shown where every account or limit is taken off the panels, so the empty space explains itself.
struct AIUsageAllHiddenNotice: View {
    let onCustomize: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Label("Tüm hesaplar ve limitler panellerden gizlendi.", systemImage: "eye.slash")
                .font(.callout).foregroundStyle(AIUsagePalette.secondaryText).fixedSize(horizontal: false, vertical: true)
            Button("Limitleri Özelleştir", action: onCustomize).controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AIUsageAccountQuotaView: View {
    let account: AIUsageAccount
    /// The reading with only the limits this surface shows.
    let snapshot: UsageSnapshot?
    let settings: AIUsageSettings
    var refreshing = false
    var dense = false
    /// Adds the right-click menus that place the account and each limit.
    var service: AIUsageService?
    var onCustomize: (() -> Void)?
    /// Offered only when the account's source is gone; the caller confirms before removing.
    var onRemove: (() -> Void)?

    private var warning: (title: LocalizedStringKey, symbol: String, color: Color)? {
        guard snapshot?.status == .ok, let used = snapshot?.headlineLimit?.percentUsed, used.isFinite else { return nil }
        if used >= 100 { return ("Kota doldu", "exclamationmark.circle.fill", .red) }
        if used >= settings.critical { return ("Az kota kaldı", "exclamationmark.circle.fill", .red) }
        if used >= settings.warning { return ("Kota azalıyor", "exclamationmark.triangle.fill", AIUsagePalette.paceWarning) }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(alignment: .center, spacing: 10) {
                AIUsageProviderIcon(provider: account.provider, size: dense ? 20 : 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(account.name).font((dense ? Font.body : .title3).weight(.semibold))
                        .lineLimit(1).truncationMode(.middle).help(account.name)
                    HStack(spacing: 5) {
                        Text(account.provider.localizedTitle)
                        if let date = snapshot?.fetchedAt {
                            Text("·").accessibilityHidden(true)
                            TimelineView(.periodic(from: .now, by: 30)) { _ in Text(date, style: .relative) }
                                .help(String(localized: "Son veri: \(date.dayAndTime(date: .abbreviated, time: .shortened))"))
                        }
                    }.font(.subheadline).foregroundStyle(AIUsagePalette.secondaryText)
                }
                .layoutPriority(1)
                .accessibilityElement(children: .combine)
                .contextMenu { accountMenu }
                Spacer(minLength: 4)
                if refreshing {
                    ProgressView().controlSize(.small).accessibilityLabel("Kotalar yenileniyor")
                } else if let warning {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 5) {
                            Image(systemName: warning.symbol).foregroundStyle(warning.color).accessibilityHidden(true)
                            Text(warning.title).foregroundStyle(.primary)
                        }.fixedSize()
                        Image(systemName: warning.symbol).foregroundStyle(warning.color).accessibilityLabel(Text(warning.title))
                    }
                    .font(.subheadline.weight(.medium))
                    .help(Text(warning.title))
                }
            }
            if let snapshot, !snapshot.limits.isEmpty {
                // Limits of one model or of tool calls take a full row under the provider-wide pair.
                let isNarrow: (UsageLimit) -> Bool = { $0.id.hasPrefix("weekly_scoped") || $0.id == "tools_monthly" }
                let shared = snapshot.limits.filter { !isNarrow($0) }
                let scoped = snapshot.limits.filter(isNarrow)
                LazyVGrid(columns: shared.count == 1 ? [GridItem(.flexible())] :
                          [GridItem(.flexible(), spacing: dense ? 20 : 28, alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)],
                          alignment: .leading, spacing: dense ? 14 : 18) {
                    ForEach(shared) { limit in lane(limit) }
                }
                ForEach(scoped) { limit in lane(limit) }
            }
            if AIUsageText.needsAttention(snapshot) {
                HStack {
                    AIUsageNoticeLabel(text: AIUsageText.status(snapshot), symbol: AIUsagePalette.symbol(snapshot))
                    if snapshot?.status == .sourceMissing, let onRemove {
                        Button("Takibi Kaldır", role: .destructive, action: onRemove).controlSize(.small)
                    }
                }
            } else if snapshot?.status != .ok || snapshot?.limits.isEmpty == true {
                Label(AIUsageText.status(snapshot), systemImage: AIUsagePalette.symbol(snapshot))
                    .font(.callout).foregroundStyle(AIUsagePalette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func lane(_ limit: UsageLimit) -> some View {
        let tint = AIUsagePalette.color(limit, warning: settings.warning, critical: settings.critical)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(AIUsageText.limitTitle(limit)).font(.callout.weight(.medium))
                    .foregroundStyle(AIUsagePalette.secondaryText).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text(AIUsageService.percent(settings.mode.percent(limit.percentUsed)))
                    .pocketScaledFont(size: dense ? 23 : 27, weight: .semibold, design: .rounded, relativeTo: .title).monospacedDigit()
                    .foregroundStyle(.primary)
                    .fixedSize()
            }
            AIUsageBar(percent: settings.mode.percent(limit.percentUsed), color: tint)
                .opacity(snapshot?.status == .ok ? 1 : 0.45)
            AIUsageResetLabel(limit: limit, measuredAt: snapshot?.status == .ok ? snapshot?.fetchedAt : nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(AIUsageText.limitTitle(limit)): \(AIUsageService.percent(settings.mode.percent(limit.percentUsed))) · \(settings.mode.localizedTitle)"))
        .accessibilityValue(accessibilityValue(limit))
        .contextMenu {
            if let service {
                AIUsageLimitMenu(service: service, account: account, limit: limit)
                customizeItem
            }
        }
    }

    @ViewBuilder private var accountMenu: some View {
        if let service {
            AIUsageAccountMenu(service: service, account: account)
            customizeItem
        }
    }

    @ViewBuilder private var customizeItem: some View {
        Divider()
        Button("Limitleri Özelleştir…") { (onCustomize ?? AIUsageIntegration.openCustomize)() }
    }
}

extension AIUsageAccountQuotaView {
    /// The reset time and the pace, which the combined lane would otherwise read only as its label.
    fileprivate func accessibilityValue(_ limit: UsageLimit, now: Date = .now) -> String {
        let reset = limit.resetsAt.map { String(localized: "Sıfırlanma: \($0.dayAndTime(date: .abbreviated, time: .shortened))") }
        let pace = AIUsagePaceText(limit: limit, measuredAt: snapshot?.status == .ok ? snapshot?.fetchedAt : nil, now: now)?.text
        return [reset, pace].compactMap { $0 }.joined(separator: ". ")
    }
}

struct AIUsageFloatingView: View {
    @ObservedObject var service: AIUsageService
    var body: some View {
        Group {
            if service.settings.floatingHorizontal {
                HStack(spacing: 10) {
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) { accountItems }
                    }.scrollIndicators(.hidden)
                    controls(horizontal: true)
                }.padding(10)
            } else {
                VStack(spacing: 9) {
                    controls(horizontal: false)
                    ScrollView(.vertical) { VStack(spacing: 12) { accountItems } }.scrollIndicators(.hidden)
                }.padding(9)
            }
        }
        // The glass draws its own edge, and the scroll views sit inside the padding, so no extra stroke and
        // no clip (a clip over scrolling content renders it offscreen).
        .adaptiveGlass(.regular, in: RoundedRectangle(cornerRadius: LiquidGlass.compactRadius, style: .continuous))
    }
    @ViewBuilder private var accountItems: some View {
        if service.enabledAccounts.isEmpty {
            Button { AIUsageIntegration.openSettingsWindow?() } label: { Label("Hesap Ekle", systemImage: "plus") }
                .labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 50, height: 50)
        } else if service.panelAccounts.isEmpty {
            Button { AIUsageIntegration.openCustomize() } label: { Label("Limitleri Özelleştir", systemImage: "eye.slash") }
                .labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 50, height: 50)
                .help("Tüm hesaplar ve limitler panellerden gizlendi.")
        } else {
            ForEach(Array(service.panelAccounts.enumerated()), id: \.element.id) { index, account in
                if index > 0 {
                    Rectangle().fill(.primary.opacity(0.12))
                        .frame(width: service.settings.floatingHorizontal ? 1 : 48, height: service.settings.floatingHorizontal ? 40 : 1)
                }
                AIUsageStripAccount(account: account, snapshot: service.panelSnapshot(for: account), settings: service.settings,
                                    service: service)
            }
        }
    }
    private func controls(horizontal: Bool) -> some View {
        let layout = horizontal ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            AIUsagePanelDragHandle().frame(width: horizontal ? 16 : 10, height: 14)
                .help("Paneli sürükle")
            Button { AIUsageIntegration.openSettingsWindow?() } label: { Label("Hesaplar", systemImage: "slider.horizontal.3") }
            Button {
                var settings = service.settings
                settings.floatingHorizontal.toggle()
                service.setSettings(settings)
            } label: { Label("Yönü Değiştir", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") }
            Button {
                var settings = service.settings
                settings.floatingPanel = false
                service.setSettings(settings)
            } label: { Label("Yüzen Paneli Kapat", systemImage: "xmark") }
        }
        .font(.caption).labelStyle(.iconOnly).buttonStyle(.borderless).glassLegibleSecondary()
    }
}

private struct AIUsageStripAccount: View {
    let account: AIUsageAccount
    /// The reading with only the limits the panels show.
    let snapshot: UsageSnapshot?
    let settings: AIUsageSettings
    let service: AIUsageService
    private var limits: [UsageLimit] {
        let primary = [snapshot?.sessionLimit, snapshot?.weeklyLimit].compactMap { $0 }
        return primary.isEmpty ? snapshot?.headlineLimit.map { [$0] } ?? [] : primary
    }
    var body: some View {
        Button { AIUsageIntegration.openSettingsWindow?() } label: {
            Group {
                if settings.floatingHorizontal { horizontal }
                else { vertical }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            AIUsageAccountMenu(service: service, account: account)
            Divider()
            // Every limit the panels show, each with its own placement menu.
            ForEach(snapshot?.limits ?? []) { limit in
                Menu(AIUsageText.limitTitle(limit)) { AIUsageLimitMenu(service: service, account: account, limit: limit) }
            }
            Divider()
            Button("Limitleri Özelleştir…") { AIUsageIntegration.openCustomize() }
        }
        .help(helpText)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(helpText)
    }
    private var identity: some View {
        HStack(spacing: 5) {
            AIUsageProviderIcon(provider: account.provider, size: 13)
            Text(account.name).font(.caption.weight(.medium)).lineLimit(1).truncationMode(.tail)
        }
    }
    private var vertical: some View {
        VStack(spacing: 6) {
            identity
            if limits.isEmpty { missing.frame(height: 72) }
            else {
                HStack(spacing: 8) {
                    ForEach(limits) { limit in
                        VStack(spacing: 4) {
                            percent(limit).font(.caption.weight(.semibold).monospacedDigit())
                            AIUsageBar(percent: settings.mode.percent(limit.percentUsed), color: tint(limit), vertical: true).frame(height: 49)
                            Text(AIUsagePalette.shortTitle(limit)).pocketScaledFont(size: 9, relativeTo: .caption2).glassLegibleSecondary()
                        }.frame(width: 29)
                    }
                }
            }
            if snapshot?.status != .ok && !limits.isEmpty { Image(systemName: AIUsagePalette.symbol(snapshot)).pocketScaledFont(size: 9, relativeTo: .caption2).foregroundStyle(.orange) }
        }.frame(width: 76)
    }
    private var horizontal: some View {
        VStack(alignment: .leading, spacing: 7) {
            identity
            if limits.isEmpty { missing.frame(maxWidth: .infinity, alignment: .leading) }
            else {
                ForEach(limits) { limit in
                    HStack(spacing: 5) {
                        Text(AIUsagePalette.shortTitle(limit)).pocketScaledFont(size: 9, relativeTo: .caption2).glassLegibleSecondary().frame(width: 11)
                        AIUsageBar(percent: settings.mode.percent(limit.percentUsed), color: tint(limit))
                        percent(limit).font(.caption.weight(.semibold).monospacedDigit()).frame(width: 31, alignment: .trailing)
                    }
                }
            }
        }.frame(width: 146)
    }
    private var missing: some View {
        VStack(spacing: 5) {
            Image(systemName: AIUsagePalette.symbol(snapshot)).font(.title3).foregroundStyle(.secondary)
            Text("—").font(.callout.monospacedDigit())
        }
    }
    private func percent(_ limit: UsageLimit) -> Text { Text(AIUsageService.percent(settings.mode.percent(limit.percentUsed))) }
    private func tint(_ limit: UsageLimit) -> Color {
        AIUsagePalette.color(limit, warning: settings.warning, critical: settings.critical).opacity(snapshot?.status == .ok ? 1 : 0.5)
    }
    private var helpText: String {
        var lines = [account.name + " · " + account.provider.localizedTitle, settings.mode.localizedTitle]
        for limit in limits {
            var line = AIUsageText.limitTitle(limit) + ": " + AIUsageService.percent(settings.mode.percent(limit.percentUsed))
            if let date = limit.resetsAt { line += " · " + String(localized: "Sıfırlanma: \(date.dayAndTime(date: .abbreviated, time: .shortened))") }
            lines.append(line)
        }
        if let date = snapshot?.fetchedAt { lines.append(String(localized: "Son veri: \(date.dayAndTime(date: .abbreviated, time: .shortened))")) }
        if snapshot?.status != .ok { lines.append(AIUsageText.status(snapshot)) }
        return lines.joined(separator: "\n")
    }
}

private struct AIUsagePanelDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Handle(frame: .zero) }
    func updateNSView(_ view: NSView, context: Context) {}
    private final class Handle: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.secondaryLabelColor.withAlphaComponent(0.5).setFill()
            for y in stride(from: CGFloat(3), to: bounds.height - 2, by: 4) {
                NSBezierPath(roundedRect: CGRect(x: bounds.midX - 2, y: y, width: 4, height: 2), xRadius: 1, yRadius: 1).fill()
            }
        }
    }
}

extension AIUsageService {
    /// The Refresh button's tooltip. A press before the providers' minimum gap between requests (or a rate limit)
    /// has passed sends nothing, so it says when the next press will.
    var refreshHelp: String {
        guard let next = nextManualRefresh() else { return String(localized: "Kotaları şimdi yenile") }
        return String(localized: "Sağlayıcının bekleme süresi sürüyor; sonraki yenileme: \(AIUsageText.clockTime(next))")
    }
}
