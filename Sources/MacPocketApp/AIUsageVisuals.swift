import AppKit
import MacPocketAIUsage
import MacPocketCore
import SwiftUI
import UsageCore

struct AIUsageProviderIcon: View {
    let provider: AIUsageProvider
    var size: CGFloat = 18
    var body: some View {
        Group {
            if let asset = Self.assets[provider] {
                Image(nsImage: asset).resizable().renderingMode(.template).interpolation(.high)
                    .frame(width: size * (provider == .claude ? 1.25 : 1), height: size * (provider == .claude ? 1.25 : 1))
                    .frame(width: size, height: size)
            } else { Image(systemName: provider.symbol).font(.system(size: size * 0.85, weight: .medium)) }
        }
        .foregroundStyle(provider == .claude ? Color(red: 0.85, green: 0.47, blue: 0.34) : .primary)
        .accessibilityHidden(true)
    }
    private static let assets: [AIUsageProvider: NSImage] = {
        var images: [AIUsageProvider: NSImage] = [:]
        for (provider, name) in [(AIUsageProvider.claude, "AIProviderClaude"), (.codex, "AIProviderOpenAI")] {
            if let url = Bundle.main.url(forResource: name, withExtension: "png"), let image = NSImage(contentsOf: url) { images[provider] = image }
        }
        return images
    }()
}

enum AIUsagePalette {
    static let secondaryText = Color.primary.opacity(0.8)
    /// Darker than the system orange in the light appearance, so the symbol keeps 3:1 against a white card.
    static let paceWarning = Color(light: 0xB86100, dark: 0xFF9F0A)
    static func color(_ limit: UsageLimit, warning: Double, critical: Double) -> Color {
        if limit.percentUsed >= critical { return .red }
        if limit.percentUsed >= warning { return .orange }
        if limit.id.hasPrefix("weekly_scoped") { return .purple }
        return limit.id == "session" ? .green : .cyan
    }
    static func symbol(_ snapshot: UsageSnapshot?) -> String {
        guard let snapshot else { return "ellipsis" }
        switch snapshot.status {
        case .ok: return "checkmark.circle"
        case .needsSignIn: return "person.crop.circle.badge.questionmark"
        case .keychainDenied: return "lock.slash"
        case .rateLimited: return "hourglass"
        case .stale: return "clock.badge.exclamationmark"
        case .error: return "exclamationmark.triangle"
        }
    }
    static func shortTitle(_ limit: UsageLimit) -> String {
        if limit.id == "session" { return String(localized: "Quota.short.session", defaultValue: "O") }
        if limit.id == "weekly_all" { return String(localized: "Quota.short.weekly", defaultValue: "H") }
        if limit.id == "monthly" { return String(localized: "Quota.short.monthly", defaultValue: "A") }
        return String(localized: "Quota.short.model", defaultValue: "M")
    }
}

struct AIUsageBar: View {
    let percent: Double
    let color: Color
    var vertical = false
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: vertical ? .bottom : .leading) {
                Capsule().fill(.primary.opacity(0.09))
                Capsule().fill(colorScheme == .light ? color.mix(with: .black, by: 0.3) : color)
                    .frame(width: vertical ? nil : geometry.size.width * fraction,
                           height: vertical ? geometry.size.height * fraction : nil)
            }
        }
        .frame(width: vertical ? 8 : nil, height: vertical ? nil : 6)
        .accessibilityHidden(true)
    }
    private var fraction: Double { min(100, max(0, percent.isFinite ? percent : 0)) / 100 }
}

/// A problem worth reading: the text stays at full contrast, the symbol carries the warning color.
struct AIUsageNoticeLabel: View {
    let text: String
    var symbol = "exclamationmark.triangle.fill"
    var body: some View {
        Label {
            Text(text).foregroundStyle(AIUsagePalette.secondaryText).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(AIUsagePalette.paceWarning)
        }
        .font(.system(size: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The time left until a limit resets and, under it, where the current pace takes the limit by then.
struct AIUsageResetLabel: View {
    let limit: UsageLimit
    /// When the reading was taken: the pace is the average up to that moment, not up to now.
    let measuredAt: Date?
    @Environment(\.locale) private var locale
    var body: some View {
        if let date = limit.resetsAt {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(alignment: .leading, spacing: 2) {
                    Text(date <= context.date ? String(localized: "Sıfırlanma bekleniyor")
                         : String(localized: "\(AIUsageText.duration(from: context.date, to: date, locale: locale)) sonra sıfırlanır"))
                        .help(String(localized: "Sıfırlanma: \(date.formatted(date: .abbreviated, time: .shortened))"))
                    if let pace = AIUsagePaceText(limit: limit, measuredAt: measuredAt, now: context.date, locale: locale) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            if pace.runsOut {
                                Image(systemName: "hourglass.bottomhalf.filled").foregroundStyle(AIUsagePalette.paceWarning)
                                    .accessibilityHidden(true)
                            }
                            Text(pace.text)
                        }
                        .help(pace.runsOut ? String(localized: "Şimdiye kadarki ortalama hızla kota sıfırlanmadan biter.")
                              : String(localized: "Şimdiye kadarki ortalama hızla kota sıfırlanmaya kadar yeter."))
                    }
                }
            }
            .font(.system(size: 11)).foregroundStyle(AIUsagePalette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The forecast in words: "Bu hızla biter: 17:40" (a weekday is added when it is not today) or "Bu hızla yeter".
struct AIUsagePaceText {
    let text: String
    let runsOut: Bool

    init?(limit: UsageLimit, measuredAt: Date?, now: Date, locale: Locale = .current, calendar: Calendar = .current) {
        // A reading taken before a reset that has since passed says nothing about the new window.
        guard let measuredAt, let reset = limit.resetsAt, reset > now,
              let pace = AIUsagePace.forecast(limit, now: measuredAt) else { return nil }
        switch pace {
        case .lasts:
            text = String(localized: "Bu hızla yeter")
            runsOut = false
        case .runsOut(let date):
            // A forecast whose moment has passed belongs to an old reading; a new one will replace it.
            guard date > now else { return nil }
            let clock = pocketClockTime(date, calendar: calendar, timeZone: calendar.timeZone)
            let time = calendar.isDate(date, inSameDayAs: now)
                ? clock
                : date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.wide))
                    + " " + clock
            text = String(localized: "Bu hızla biter: \(time)")
            runsOut = true
        }
    }
}

@MainActor
enum AIUsageMenuBarImage {
    static func make(service: AIUsageService, settings: MenuBarModuleSettings, dark: Bool) -> NSImage? {
        let pinned = service.enabledAccounts.filter(\.showInMenuBar)
        guard !pinned.isEmpty, settings.style == .value else { return nil }
        let content = HStack(spacing: 6) {
            ForEach(Array(pinned.prefix(3).enumerated()), id: \.element.id) { index, account in
                if index > 0 { Text("·").foregroundStyle(.secondary) }
                AIUsageProviderIcon(provider: account.provider, size: 13)
                if pinned.filter({ $0.provider == account.provider }).count > 1 {
                    Text(String(account.name.prefix(5))).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                let snapshot = service.snapshot(for: account)
                Text(snapshot?.headlineLimit.map { AIUsageService.percent(service.settings.mode.percent($0.percentUsed)) } ?? "—")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(textColor(snapshot, settings: settings))
                if snapshot != nil && snapshot?.status != .ok { Text("!").font(.system(size: 9, weight: .semibold)).foregroundStyle(.orange) }
            }
            if pinned.count > 3 { Text("+\(pinned.count - 3)").font(.system(size: 10)).foregroundStyle(.secondary) }
        }.frame(height: 22).padding(.horizontal, 3).fixedSize()
            .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        let image = renderer.nsImage
        image?.isTemplate = false
        return image
    }
    private static func textColor(_ snapshot: UsageSnapshot?, settings: MenuBarModuleSettings) -> Color {
        guard settings.colorMode == .thresholds, let used = snapshot?.headlineLimit?.percentUsed else { return .primary }
        return used >= (settings.criticalThreshold ?? 85) ? .red : used >= (settings.warningThreshold ?? 65) ? .orange : .primary
    }
}
