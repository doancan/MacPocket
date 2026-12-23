import AppKit
import MacPocketAIUsage
import MacPocketCore
import MacPocketUI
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
        return AIUsagePace.isSessionWindow(limit.id) ? .green : .cyan
    }
    static func symbol(_ snapshot: UsageSnapshot?) -> String {
        guard let snapshot else { return "ellipsis" }
        switch snapshot.status {
        case .ok: return "checkmark.circle"
        case .needsSignIn: return "person.crop.circle.badge.questionmark"
        case .keychainDenied: return "lock.slash"
        case .sourceMissing: return "folder.badge.questionmark"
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
                        .help(String(localized: "Sıfırlanma: \(date.dayAndTime(date: .abbreviated, time: .shortened))"))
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

/// The AI usage item in the menu bar: each pinned account's mark, its label when another account of the same
/// provider is pinned, its quota and a status symbol when it needs attention. A colored image, so it is drawn for
/// the bar's light or dark appearance and cannot be recolored afterwards.
@MainActor
enum AIUsageMenuBarImage {
    /// Colors measured against the light and dark bar (`AIUsageMenuBarImageTests`): text keeps 4.5:1, the status
    /// symbol 3:1. The label shares the quota's color and steps down in size and weight, not in opacity, which
    /// fades away on the translucent bar. The alarm colors are darker on the light bar than
    /// `MenuBarRenderer.color(for:)`, which targets 3:1 for strokes; this item draws them as text.
    struct Ink {
        let text: NSColor
        let warning: NSColor
        let critical: NSColor
        let separator: NSColor

        init(dark: Bool) {
            text = MenuBarSurface(dark: dark).foreground
            warning = Self.rgb(dark ? 0xFFA23A : 0x9C3D00)
            critical = Self.rgb(dark ? 0xFF6961 : 0xB3141B)
            separator = text.withAlphaComponent(0.4)
        }

        func color(for level: MenuBarLevel) -> NSColor {
            switch level {
            case .normal: text
            case .warning: warning
            case .critical: critical
            }
        }

        private static func rgb(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }

    /// One account as the item draws it.
    struct Entry: Equatable {
        let id: UUID
        let provider: AIUsageProvider
        let label: String?
        let value: String
        let level: MenuBarLevel
        let needsAttention: Bool
    }

    /// The accounts drawn side by side and how many more are pinned.
    static func entries(service: AIUsageService, settings: MenuBarModuleSettings) -> (shown: [Entry], hidden: Int) {
        let pinned = service.menuBarAccounts
        let labels = service.menuBarLabels
        let shown = pinned.prefix(AIUsageService.menuBarAccountLimit).map { account in
            let snapshot = service.snapshot(for: account)
            let limit = service.menuBarLimit(for: account)
            return Entry(id: account.id, provider: account.provider, label: labels[account.id],
                         value: limit.map { AIUsageService.percent(service.settings.mode.percent($0.percentUsed)) } ?? "—",
                         level: level(limit, settings: settings), needsAttention: AIUsageText.needsAttention(snapshot))
        }
        return (shown, pinned.count - shown.count)
    }

    /// Everything `make` draws that the reading's text does not carry (each account's own alarm level and
    /// attention mark), so the status item re-renders when any of it changes.
    static func renderKey(service: AIUsageService, settings: MenuBarModuleSettings) -> String {
        let (shown, hidden) = entries(service: service, settings: settings)
        return shown.map { "\($0.id)|\($0.label ?? "")|\($0.value)|\($0.level.rawValue)|\($0.needsAttention)" }
            .joined(separator: ";") + "+\(hidden)"
    }

    static func make(service: AIUsageService, settings: MenuBarModuleSettings, dark: Bool) -> NSImage? {
        let (shown, hidden) = entries(service: service, settings: settings)
        guard !shown.isEmpty, settings.style == .value else { return nil }
        let ink = Ink(dark: dark)
        let content = HStack(spacing: 6) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                if index > 0 {
                    Capsule().fill(Color(nsColor: ink.separator)).frame(width: 1, height: 10)
                }
                HStack(spacing: 3) {
                    AIUsageProviderIcon(provider: entry.provider, size: 13)
                    if let label = entry.label {
                        Text(verbatim: label).font(.system(size: 10))
                    }
                    Text(verbatim: entry.value)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color(nsColor: ink.color(for: entry.level)))
                    // One plain glyph stays legible at menu bar size; the reason is in the description and tooltip.
                    if entry.needsAttention {
                        Image(systemName: "exclamationmark.circle.fill").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color(nsColor: ink.warning))
                    }
                }
            }
            if hidden > 0 {
                Text(verbatim: "+\(hidden)").font(.system(size: 10, weight: .medium).monospacedDigit())
            }
        }
        .foregroundStyle(Color(nsColor: ink.text))
        .frame(height: 22).padding(.horizontal, 3).fixedSize()
        .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        let image = renderer.nsImage
        image?.isTemplate = false
        image?.accessibilityDescription = service.menuBarImageDescription
        return image
    }

    /// The quota's alarm level by the share used, whichever way the quota is shown.
    /// A limit whose reset has passed shows the old window's value until the next reading, so it gets no alarm colour.
    static func level(_ limit: UsageLimit?, settings: MenuBarModuleSettings, now: Date = .now) -> MenuBarLevel {
        guard settings.colorMode == .thresholds, let used = limit?.percentUsed else { return .normal }
        if let reset = limit?.resetsAt, reset <= now { return .normal }
        let defaults = AIUsageSettings()
        if used >= (settings.criticalThreshold ?? defaults.critical) { return .critical }
        return used >= (settings.warningThreshold ?? defaults.warning) ? .warning : .normal
    }
}
