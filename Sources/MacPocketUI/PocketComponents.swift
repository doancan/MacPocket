import MacPocketShared
import SwiftUI

package struct PocketSectionHeader<Trailing: View>: View {
    let title: Text
    var icon: String?
    @ViewBuilder let trailing: Trailing

    package init(_ title: LocalizedStringKey, icon: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = Text(title)
        self.icon = icon
        self.trailing = trailing()
    }

    /// Already-localized or user data text, shown verbatim.
    @_disfavoredOverload
    package init<S: StringProtocol>(_ title: S, icon: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = Text(title)
        self.icon = icon
        self.trailing = trailing()
    }

    @Environment(\.pocketTint) private var tint

    package var body: some View {
        HStack(spacing: PocketSpacing.s) {
            Group {
                if let icon {
                    Label { title } icon: { Image(systemName: icon).foregroundStyle(tint) }
                } else {
                    title
                }
            }
            // Only the title is a heading; buttons beside it stay buttons for VoiceOver.
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: PocketSpacing.s)
            trailing.font(.callout).foregroundStyle(.secondary)
        }
        .font(.title3.weight(.semibold))
    }
}

extension PocketSectionHeader where Trailing == EmptyView {
    package init(_ title: LocalizedStringKey, icon: String? = nil) {
        self.init(title, icon: icon) { EmptyView() }
    }

    @_disfavoredOverload
    package init<S: StringProtocol>(_ title: S, icon: String? = nil) {
        self.init(title, icon: icon) { EmptyView() }
    }
}


/// Inline status message. Errors stay selectable so users can copy them into a report.
package struct PocketMessage: View {
    let message: Text
    let tone: PocketTone
    /// Shows a close button when set.
    private var dismiss: (() -> Void)?

    package init(_ message: LocalizedStringKey, error: Bool = false) {
        self.message = Text(message)
        tone = error ? .warning : .success
    }

    package init(_ message: LocalizedStringKey, tone: PocketTone) {
        self.message = Text(message)
        self.tone = tone
    }

    /// Already-localized text (for example an error's `localizedDescription`), shown verbatim. Generic like
    /// `Text`'s own overload: a concrete `String` overload would win over the key for literals followed by
    /// further arguments (`PocketMessage("…", tone: .warning)`), leaving them unlocalized.
    @_disfavoredOverload
    package init<S: StringProtocol>(_ message: S, error: Bool = false) {
        self.message = Text(message)
        tone = error ? .warning : .success
    }

    @_disfavoredOverload
    package init<S: StringProtocol>(_ message: S, tone: PocketTone) {
        self.message = Text(message)
        self.tone = tone
    }

    package var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
            Image(systemName: tone.symbol).foregroundStyle(tone.color)
                .accessibilityHidden(true)
            message.foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let dismiss {
                Button("Kapat", systemImage: "xmark", action: dismiss)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Kapat")
            }
        }
        .font(.callout)
        .padding(PocketSpacing.m)
        .background(tone.color.opacity(0.1), in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous)
                .strokeBorder(tone.color.opacity(0.25), lineWidth: 0.5)
        }
        .accessibilityElement(children: dismiss == nil ? .combine : .contain)
    }

    /// The same message with a close button.
    package func dismissible(_ action: @escaping () -> Void) -> PocketMessage {
        var copy = self
        copy.dismiss = action
        return copy
    }
}

package struct PocketStatusBadge: View {
    let text: Text
    var systemImage: String?
    var tone: PocketTone = .neutral
    /// A colour of its own instead of the tone's, for a badge that names a kind rather than a state.
    var tint: Color?
    /// On a selected table or list row the highlight is the background: the badge turns white like the row's text.
    @Environment(\.backgroundProminence) private var prominence

    package init(text: LocalizedStringKey, systemImage: String? = nil, tone: PocketTone = .neutral) {
        self.text = Text(text)
        self.systemImage = systemImage
        self.tone = tone
    }

    package init(_ text: Text, systemImage: String? = nil, tint: Color) {
        self.text = text
        self.systemImage = systemImage
        self.tint = tint
    }

    /// A composed text, such as a label with a running timer.
    package init(_ text: Text, systemImage: String? = nil, tone: PocketTone = .neutral) {
        self.text = text
        self.systemImage = systemImage
        self.tone = tone
    }

    /// Already-localized or user data text, shown verbatim.
    @_disfavoredOverload
    package init<S: StringProtocol>(text: S, systemImage: String? = nil, tone: PocketTone = .neutral) {
        self.text = Text(text)
        self.systemImage = systemImage
        self.tone = tone
    }

    package var body: some View {
        let selected = prominence == .increased
        Group {
            if let systemImage {
                Label { text } icon: { Image(systemName: systemImage) }
            } else {
                text
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(selected ? Color.white : tint?.readableText ?? tone.readableTextColor)
        .padding(.horizontal, PocketSpacing.s)
        .padding(.vertical, PocketSpacing.xxs + 1)
        // Selected: no fill, so the white text keeps the row text's own contrast on the highlight; an outline keeps the shape.
        .background((tint ?? tone.color).opacity(selected ? 0 : 0.12), in: Capsule())
        .overlay { if selected { Capsule().strokeBorder(Color.white.opacity(0.7), lineWidth: 1) } }
    }
}

/// The one row every running scan on Disk Yöneticisi shows, whatever the tab: spinner, title, counters, the
/// item being read and a way out. Escape cancels, so the shortcut is the same everywhere.
package struct PocketScanStatus: View {
    let title: String
    var counters: String?
    var current: String?
    /// 0...1 when the scan can say how far along it is; nil keeps the indeterminate spinner.
    var fraction: Double?
    let onCancel: () -> Void

    package init(title: String, counters: String? = nil, current: String? = nil, fraction: Double? = nil,
                 onCancel: @escaping () -> Void) {
        self.title = title
        self.counters = counters
        self.current = current
        self.fraction = fraction
        self.onCancel = onCancel
    }

    package var body: some View {
        HStack(spacing: PocketSpacing.m) {
            if let fraction {
                ProgressView(value: fraction).progressViewStyle(.circular).controlSize(.small)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(verbatim: title).font(.callout.weight(.medium))
                .lineLimit(1).truncationMode(.middle).layoutPriority(2)
            if let counters {
                Text(verbatim: counters).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(1).layoutPriority(1)
            }
            if let current, !current.isEmpty {
                Text(verbatim: current).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: PocketSpacing.s)
            Button("Durdur", role: .cancel, action: onCancel)
                .keyboardShortcut(.cancelAction)
                .controlSize(.small)
        }
        .frame(minHeight: 22)
        .pocketCard(padding: PocketSpacing.m, radius: PocketRadius.medium)
        .accessibilityElement(children: .contain)
    }
}

extension View {
    /// VoiceOver users cannot see the scan row appear or go. The owner of the scan state says when it starts and
    /// ends: the row itself also disappears when the person only switches tabs.
    package func announcesScan(running: Bool) -> some View {
        onChange(of: running) { _, isRunning in
            AccessibilityNotification.Announcement(isRunning ? String(localized: "Tarama başladı") : String(localized: "Tarama bitti")).post()
        }
    }
}

/// An empty or not-yet-run state: icon, one-line title, at most one line of detail and one primary action
/// that matches the page's toolbar. Pinned to the top of its space: centring it left a screen of nothing
/// above and below.
package struct PocketEmptyState<Actions: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    var detail: LocalizedStringKey?
    @ViewBuilder let actions: Actions

    package init(title: LocalizedStringKey, systemImage: String, detail: LocalizedStringKey? = nil,
                 @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.systemImage = systemImage
        self.detail = detail
        self.actions = actions()
    }

    package var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let detail { Text(detail) }
        } actions: {
            actions
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, PocketSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

extension PocketEmptyState where Actions == EmptyView {
    package init(title: LocalizedStringKey, systemImage: String, detail: LocalizedStringKey? = nil) {
        self.init(title: title, systemImage: systemImage, detail: detail) { EmptyView() }
    }
}

/// Progress row shown while a long operation runs.
package struct PocketProgressRow: View {
    let message: Text

    package init(message: LocalizedStringKey) { self.message = Text(message) }

    /// Already-localized text, shown verbatim.
    @_disfavoredOverload
    package init<S: StringProtocol>(message: S) { self.message = Text(message) }

    package var body: some View {
        HStack(spacing: PocketSpacing.s) {
            ProgressView().controlSize(.small)
            message.font(.callout).foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer(minLength: 0)
        }
        .pocketCard(padding: PocketSpacing.m)
        .accessibilityElement(children: .combine)
    }
}


/// Compact KPI tile with an optional live sparkline.
/// Text parameters are localization keys; pass dynamic values by interpolation (`"\(value)"`).
package struct PocketMetricTile: View {
    let title: LocalizedStringKey
    let value: LocalizedStringKey
    let detail: LocalizedStringKey
    var icon: String
    var color: Color
    var history: [Double] = []
    /// Upper bound for the sparkline's y-axis; nil scales to the data.
    var historyCeiling: Double? = 100

    package init(title: LocalizedStringKey, value: LocalizedStringKey, detail: LocalizedStringKey, icon: String, color: Color,
                 history: [Double] = [], historyCeiling: Double? = 100) {
        self.title = title
        self.value = value
        self.detail = detail
        self.icon = icon
        self.color = color
        self.history = history
        self.historyCeiling = historyCeiling
    }

    /// The value in the tile's color, dark or light enough to read; the icon and the trend line keep the color itself.
    package static func valueColor(_ color: Color) -> Color { color.readableText }

    package var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack(spacing: PocketSpacing.s) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold)).foregroundStyle(color)
                    .frame(width: 22, height: 22)
                    .background(color.opacity(0.14), in: Circle())
                Text(title).font(.callout.weight(.medium)).foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Self.valueColor(color))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(detail)
                .font(.subheadline).foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
            // Space is always reserved so tiles with and without a trend line align in a row.
            Group {
                if history.count > 1 {
                    PocketSparkline(values: history, color: color, ceiling: historyCeiling)
                } else {
                    Color.clear
                }
            }
            .frame(height: 26)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .pocketCard(padding: PocketSpacing.m)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text("\(Text(value)). \(Text(detail))"))
    }
}

package struct PocketSparkline: View {
    let values: [Double]
    let color: Color
    var ceiling: Double? = 100
    var floor: Double = 0

    package init(values: [Double], color: Color, ceiling: Double? = 100, floor: Double = 0) {
        self.values = values
        self.color = color
        self.ceiling = ceiling
        self.floor = floor
    }

    package var body: some View {
        Canvas { context, size in
            let curve = SparklineCurve(values: values, floor: floor, ceiling: ceiling, size: size)
            guard let first = curve.points.first, let last = curve.points.last else { return }
            var line = Path()
            line.move(to: first)
            for segment in curve.segments {
                line.addCurve(to: segment.end, control1: segment.control1, control2: segment.control2)
            }
            var area = line
            area.addLine(to: CGPoint(x: last.x, y: size.height))
            area.addLine(to: CGPoint(x: first.x, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.28), color.opacity(0.02)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

/// Circular capacity ring. The value is clamped to 0…1.
package struct PocketRing: View {
    let fraction: Double
    let color: Color
    var lineWidth: CGFloat = 7

    package init(fraction: Double, color: Color, lineWidth: CGFloat = 7) {
        self.fraction = fraction
        self.color = color
        self.lineWidth = lineWidth
    }

    package var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.15), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, fraction)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                // No implicit animation: live samples arrive every 1–2 s, and animating each one
                // keeps the render loop busy for a large share of the interval.
        }
        .accessibilityHidden(true)
    }
}

/// Ring with a centered value and a caption underneath.
/// Text parameters are localization keys; pass dynamic values by interpolation (`"\(value)"`).
package struct PocketRingMetric: View {
    let title: LocalizedStringKey
    let value: LocalizedStringKey
    let fraction: Double?
    let color: Color
    var size: CGFloat = 76

    package init(title: LocalizedStringKey, value: LocalizedStringKey, fraction: Double?, color: Color, size: CGFloat = 76) {
        self.title = title
        self.value = value
        self.fraction = fraction
        self.color = color
        self.size = size
    }

    package var body: some View {
        VStack(spacing: PocketSpacing.s) {
            ZStack {
                PocketRing(fraction: fraction ?? 0, color: color)
                Text(value).font(.headline).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(PocketSpacing.s)
            }
            .frame(width: size, height: size)
            Text(title).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(value))
    }
}

/// The "…" button at the end of a row, holding the row's less used actions.
package struct PocketMoreMenu<Items: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let items: Items

    package init(_ title: LocalizedStringKey, @ViewBuilder items: () -> Items) {
        self.title = title
        self.items = items()
    }

    package var body: some View {
        Menu { items } label: {
            Label {
                Text(title)
            } icon: {
                // The symbol is only a few points tall; a line of text gives the button the height of the ones beside it.
                Text(verbatim: " ").overlay { Image(systemName: "ellipsis") }.frame(minWidth: 14)
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .labelStyle(.iconOnly)
        .controlSize(.small)
        .fixedSize()
        .help(title)
    }
}
