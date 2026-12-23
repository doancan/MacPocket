import MacPocketShared
import SwiftUI
import WidgetKit

public struct SystemStatusWidgetView: View {
    @Environment(\.widgetFamily) private var environmentFamily
    @Environment(\.widgetRenderingMode) private var renderingMode
    private let entry: SystemStatusEntry
    /// WidgetKit supplies the size through the environment; tests pass it because that key is read-only.
    private let familyOverride: WidgetFamily?
    private let text: SystemStatusText

    init(entry: SystemStatusEntry, family: WidgetFamily? = nil, text: SystemStatusText = SystemStatusText()) {
        self.entry = entry; familyOverride = family; self.text = text
    }

    public var body: some View {
        let family = familyOverride ?? environmentFamily
        Group {
            if let snapshot = entry.snapshot {
                content(snapshot, family: family)
            } else {
                SystemStatusEmptyView(text: text)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(SystemStatusLink.url(for: nil))
    }

    @ViewBuilder private func content(_ snapshot: SystemStatusSnapshot, family: WidgetFamily) -> some View {
        let freshness = SystemStatusFreshness(snapshot: snapshot, at: entry.date)
        let items = SystemStatusPresentation.readings(slots: entry.configuration.slots, capacity: SystemStatusPresentation.capacity(of: family),
                                                      snapshot: snapshot)
            .map { SystemStatusPresentation.item($0, in: snapshot, at: entry.date, text: text) }
        let scene = SystemStatusScene(items: items, look: entry.configuration.look,
                                      ink: SystemStatusInk(accent: entry.configuration.accent, fullColor: renderingMode == .fullColor,
                                                           dimmed: freshness != .current),
                                      time: text.moment(snapshot.date, now: entry.date),
                                      notice: SystemStatusPresentation.notice(freshness, text: text),
                                      title: text("Mac Durumu"), measured: text("Ölçüm: \(text.moment(snapshot.date, now: entry.date))"))
        if items.isEmpty {
            Text(verbatim: text("Bu widget’ta ölçüm seçili değil. Widget’ı düzenleyip bir ölçüm seç."))
                .font(.caption).foregroundStyle(SystemStatusInk.secondary)
        } else {
            switch family {
            case .systemSmall: SystemStatusSmallView(scene: scene)
            case .systemMedium: SystemStatusMediumView(scene: scene)
            default: SystemStatusLargeView(scene: scene)
            }
        }
    }
}

/// Everything a size needs to lay itself out.
struct SystemStatusScene {
    let items: [SystemStatusItem]
    let look: SystemStatusLook
    let ink: SystemStatusInk
    let time: String
    /// Set while the readings are not current.
    let notice: String?
    let title: String
    let measured: String

    var noticeAndTime: String { notice.map { "\($0) · \(time)" } ?? time }
}

private struct SystemStatusEmptyView: View {
    let text: SystemStatusText

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "gauge.with.dots.needle.33percent").font(.title2).foregroundStyle(SystemStatusInk.secondary)
                .accessibilityHidden(true)
            Text(verbatim: text("Henüz ölçüm yok")).font(.headline).foregroundStyle(SystemStatusInk.primary)
            Text(verbatim: text("MacPocket’i aç; ölçümler kısa süre içinde burada görünür."))
                .font(.caption).foregroundStyle(SystemStatusInk.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Parts

/// Opens the reading's page, and is one VoiceOver element that says the whole reading.
private struct SystemStatusReadingLink<Content: View>: View {
    let item: SystemStatusItem
    @ViewBuilder let content: Content

    var body: some View {
        if let url = SystemStatusLink.url(for: item.reading) {
            Link(destination: url) { content.contentShape(.rect) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: item.spoken))
                .accessibilityAddTraits(.isLink)
        }
    }
}

private struct SystemStatusName: View {
    let item: SystemStatusItem
    let ink: SystemStatusInk
    var font = Font.caption
    var showsSymbol = true

    var body: some View {
        HStack(spacing: 4) {
            if showsSymbol { Image(systemName: item.symbol).imageScale(.small).frame(width: 15, alignment: .leading) }
            Text(verbatim: item.name).lineLimit(1).minimumScaleFactor(0.8)
            SystemStatusWarningMark(level: item.level, ink: ink)
        }
        .font(font).foregroundStyle(SystemStatusInk.secondary)
    }
}

private struct SystemStatusValue: View {
    let item: SystemStatusItem
    let ink: SystemStatusInk
    let font: Font

    var body: some View {
        Text(verbatim: item.value ?? "—").font(font.weight(.semibold).monospacedDigit()).foregroundStyle(ink.value)
            .lineLimit(1).minimumScaleFactor(0.6)
    }
}

private struct SystemStatusDetail: View {
    let item: SystemStatusItem
    var lines = 1

    var body: some View {
        if let detail = item.detail {
            Text(verbatim: detail).font(.caption2).foregroundStyle(SystemStatusInk.secondary)
                .lineLimit(lines).multilineTextAlignment(.leading).minimumScaleFactor(0.8)
        }
    }
}

/// The widget's name and the time of its readings, or why they are not current.
private struct SystemStatusHeader: View {
    let scene: SystemStatusScene

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: scene.title).font(.caption.weight(.semibold))
            Spacer(minLength: 8)
            if scene.notice != nil { Image(systemName: "clock.badge.exclamationmark").font(.caption2) }
            Text(verbatim: scene.noticeAndTime).font(.caption2.monospacedDigit())
        }
        .lineLimit(1).foregroundStyle(SystemStatusInk.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [scene.title, scene.notice, scene.measured].compactMap(\.self).joined(separator: ", ")))
    }
}

// MARK: - Sizes

/// One reading in full, up to two more as lines.
struct SystemStatusSmallView: View {
    let scene: SystemStatusScene

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let hero = scene.items.first {
                SystemStatusReadingLink(item: hero) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            SystemStatusName(item: hero, ink: scene.ink, font: .caption.weight(.semibold))
                            Spacer(minLength: 4)
                            Text(verbatim: scene.time).font(.caption2.monospacedDigit()).foregroundStyle(SystemStatusInk.secondary).fixedSize()
                        }
                        figure(hero)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer(minLength: 6)
            VStack(spacing: 4) {
                // The notice takes the last line: that readings are old matters more than one more of them.
                ForEach(scene.items.dropFirst().prefix(scene.notice == nil ? 2 : 1)) { item in
                    SystemStatusReadingLink(item: item) {
                        HStack(spacing: 4) {
                            SystemStatusName(item: item, ink: scene.ink)
                            Spacer(minLength: 4)
                            SystemStatusValue(item: item, ink: scene.ink, font: .caption).layoutPriority(1)
                        }
                    }
                }
                if let notice = scene.notice {
                    HStack(spacing: 4) {
                        Image(systemName: "clock.badge.exclamationmark").imageScale(.small).frame(width: 15, alignment: .leading)
                        Text(verbatim: notice).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                    }
                    .font(.caption).lineLimit(1).foregroundStyle(SystemStatusInk.primary)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder private func figure(_ item: SystemStatusItem) -> some View {
        let color = scene.ink.mark(item.level)
        switch scene.look {
        case .ring where item.fraction != nil:
            HStack(spacing: 10) {
                SystemStatusRing(fraction: item.fraction, color: color, lineWidth: 7) {
                    SystemStatusValue(item: item, ink: scene.ink, font: .callout).padding(.horizontal, 5)
                }
                .frame(width: 74, height: 74)
                if item.detailAddsFact { SystemStatusDetail(item: item, lines: 3) }
            }
            // A ring on its own stands in the middle.
            .frame(maxWidth: .infinity, alignment: item.detailAddsFact ? .leading : .center)
        case .bar where item.fraction != nil:
            VStack(alignment: .leading, spacing: 4) {
                SystemStatusValue(item: item, ink: scene.ink, font: .title)
                if let fraction = item.fraction { SystemStatusBar(fraction: fraction, color: color) }
                SystemStatusDetail(item: item)
            }
        case .trend where item.trend != nil:
            VStack(alignment: .leading, spacing: 4) {
                SystemStatusValue(item: item, ink: scene.ink, font: .title2)
                if let trend = item.trend { SystemStatusTrendChart(trend: trend, color: color).frame(minHeight: 30, maxHeight: 44) }
            }
        default:
            VStack(alignment: .leading, spacing: 2) {
                SystemStatusValue(item: item, ink: scene.ink, font: .largeTitle)
                SystemStatusDetail(item: item)
            }
        }
    }
}

/// Up to four readings side by side: rings in a row, the other looks two by two.
struct SystemStatusMediumView: View {
    let scene: SystemStatusScene

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SystemStatusHeader(scene: scene)
            Spacer(minLength: 6)
            if scene.look == .ring {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(scene.items) { item in SystemStatusReadingLink(item: item) { ring(item) } }
                }
            } else {
                let rows = stride(from: 0, to: scene.items.count, by: 2).map { Array(scene.items[$0..<min($0 + 2, scene.items.count)]) }
                ForEach(rows, id: \.first?.id) { row in
                    if row.first?.id != rows.first?.first?.id { Spacer(minLength: 6) }
                    HStack(alignment: .top, spacing: 20) {
                        ForEach(row) { item in
                            SystemStatusReadingLink(item: item) { cell(item).frame(maxWidth: .infinity, alignment: .topLeading) }
                        }
                        // A reading alone in its row keeps its column.
                        if row.count == 1, rows.count > 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }
                }
                if rows.count == 1 { Spacer(minLength: 0) }
            }
        }
    }

    private func ring(_ item: SystemStatusItem) -> some View {
        VStack(spacing: 4) {
            SystemStatusRing(fraction: item.fraction, color: scene.ink.mark(item.level), lineWidth: 7) {
                Image(systemName: item.symbol).font(.title3).foregroundStyle(scene.ink.value)
            }
            .frame(width: 70, height: 70)
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    SystemStatusWarningMark(level: item.level, ink: scene.ink).font(.caption)
                    SystemStatusValue(item: item, ink: scene.ink, font: .callout)
                }
                Text(verbatim: item.name).font(.caption2).foregroundStyle(SystemStatusInk.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func cell(_ item: SystemStatusItem) -> some View {
        let color = scene.ink.mark(item.level)
        if scene.look == .bar, let fraction = item.fraction {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    SystemStatusName(item: item, ink: scene.ink)
                    Spacer(minLength: 4)
                    SystemStatusValue(item: item, ink: scene.ink, font: .callout).layoutPriority(1)
                }
                SystemStatusBar(fraction: fraction, color: color)
                SystemStatusDetail(item: item)
            }
        } else {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    SystemStatusName(item: item, ink: scene.ink)
                    SystemStatusValue(item: item, ink: scene.ink, font: .title2)
                    SystemStatusDetail(item: item)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if scene.look == .trend, let trend = item.trend {
                    SystemStatusTrendChart(trend: trend, color: color).frame(width: 60, height: 40)
                }
            }
        }
    }
}

/// The first reading with its course over the last hours, the others as rows.
struct SystemStatusLargeView: View {
    let scene: SystemStatusScene

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SystemStatusHeader(scene: scene)
            if let hero = scene.items.first { SystemStatusReadingLink(item: hero) { lead(hero) } }
            VStack(spacing: 0) {
                ForEach(scene.items.dropFirst()) { item in
                    Divider()
                    SystemStatusReadingLink(item: item) { row(item).frame(maxHeight: .infinity) }
                }
            }
        }
    }

    private func lead(_ item: SystemStatusItem) -> some View {
        let color = scene.ink.mark(item.level)
        return HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                SystemStatusName(item: item, ink: scene.ink, font: .callout)
                SystemStatusValue(item: item, ink: scene.ink, font: .largeTitle)
                if scene.look == .bar, let fraction = item.fraction {
                    SystemStatusBar(fraction: fraction, color: color, height: 8).padding(.bottom, 4)
                }
                SystemStatusDetail(item: item)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if scene.look == .ring, let fraction = item.fraction {
                    SystemStatusRing(fraction: fraction, color: color, lineWidth: 10) {
                        Image(systemName: item.symbol).font(.title).foregroundStyle(scene.ink.value)
                    }
                    .frame(width: 88, height: 88)
                } else if scene.look == .trend, let trend = item.trend {
                    SystemStatusTrendChart(trend: trend, color: color).frame(width: 180, height: 76)
                }
            }
        }
        .frame(height: 92)
    }

    private func row(_ item: SystemStatusItem) -> some View {
        let color = scene.ink.mark(item.level)
        return HStack(spacing: 10) {
            Image(systemName: item.symbol).font(.body).foregroundStyle(SystemStatusInk.secondary).frame(width: 24)
            VStack(alignment: .leading, spacing: 0) {
                SystemStatusName(item: item, ink: scene.ink, font: .callout, showsSymbol: false)
                SystemStatusDetail(item: item)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SystemStatusValue(item: item, ink: scene.ink, font: .callout)
            if let figureWidth {
                Group {
                    if scene.look == .ring, let fraction = item.fraction {
                        SystemStatusRing(fraction: fraction, color: color, lineWidth: 4) { EmptyView() }.frame(width: 26, height: 26)
                    } else if scene.look == .bar, let fraction = item.fraction {
                        SystemStatusBar(fraction: fraction, color: color)
                    } else if scene.look == .trend, let trend = item.trend {
                        SystemStatusTrendChart(trend: trend, color: color).frame(height: 26)
                    } else {
                        Color.clear.frame(height: 1)
                    }
                }
                .frame(width: figureWidth)
            }
        }
    }

    /// One column for all rows, so values share an edge whether or not their row has a figure; none when no row has one.
    private var figureWidth: CGFloat? {
        let rows = scene.items.dropFirst()
        return switch scene.look {
        case .ring: rows.contains { $0.fraction != nil } ? 26 : nil
        case .bar: rows.contains { $0.fraction != nil } ? 72 : nil
        case .trend: rows.contains { $0.trend != nil } ? 72 : nil
        case .number: nil
        }
    }
}

public struct SystemStatusWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: SystemStatusSnapshot.widgetKind, intent: SystemStatusConfigurationIntent.self,
                               provider: SystemStatusProvider()) { entry in
            SystemStatusWidgetView(entry: entry)
        }
        .configurationDisplayName("Mac Durumu")
        .description("İşlemci, bellek, disk, pil ve daha fazlası; hangilerinin görüneceğini sen seçersin.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
