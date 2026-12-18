import AppKit
import MacPocketCore
import SwiftUI
import UniformTypeIdentifiers
import MacPocketShared

// MARK: - Tokens

/// One spacing scale for every screen; values follow the macOS 8-pt rhythm. The larger steps shrink
/// with the "compact" card density (Settings → Appearance); the window content is rebuilt when it changes.
enum PocketSpacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static var m: CGFloat { 12 * PocketDensity.current.scale }
    static var l: CGFloat { 16 * PocketDensity.current.scale }
    static var xl: CGFloat { 24 * PocketDensity.current.scale }
    static var xxl: CGFloat { 32 * PocketDensity.current.scale }
    /// Outer padding of a detail page.
    static var page: CGFloat { 24 * PocketDensity.current.scale }
}

enum PocketRadius {
    static let small: CGFloat = 6
    static let medium: CGFloat = 10
    static let large: CGFloat = 14
}

/// Semantic tones shared by badges, banners and metric colors.
enum PocketTone {
    case neutral, accent, success, warning, critical

    var color: Color {
        switch self {
        case .neutral: .secondary
        case .accent: PocketTheme.accent
        case .success: PocketTheme.disk
        case .warning: .orange
        case .critical: .red
        }
    }

    var symbol: String {
        switch self {
        case .neutral, .accent: "info.circle"
        case .success: "checkmark.circle"
        case .warning: "exclamationmark.triangle"
        case .critical: "xmark.octagon"
        }
    }

    /// The tone's color darkened (light mode) or lightened (dark mode) toward the label color, so
    /// caption-size badge text reaches the 4.5:1 contrast WCAG AA asks for. The plain tone colors measure 2.1
    /// to 3.0:1 on their tinted badge.
    var readableTextColor: Color { color.readableOnTintedFill }
}

extension Color {
    /// The color as text on its own pale fill: pulled toward the label color, so it stays readable in both
    /// appearances.
    var readableOnTintedFill: Color { mix(with: .primary, by: 0.55) }
}

// MARK: - Type

private struct PocketScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    init(size: CGFloat, weight: Font.Weight, design: Font.Design, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}

extension View {
    /// A system font at a size no text style has (a 9 pt strip label, a 58 pt reading). It keeps `size` at the
    /// default text size and scales with `style` when the person changes it. Prefer a text style
    /// (`.font(.callout)`) whenever one matches the size.
    func pocketScaledFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default,
                          relativeTo style: Font.TextStyle) -> some View {
        modifier(PocketScaledFont(size: size, weight: weight, design: design, relativeTo: style))
    }
}

// MARK: - Surfaces

private struct PocketCardModifier: ViewModifier {
    var padding: CGFloat
    var radius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .padding(padding)
            // The shadow belongs to the background shape only: shadowing the whole card made every
            // text run and icon cast a shadow and forced an offscreen render pass per card.
            .background {
                shape.fill(PocketTheme.panel.shadow(.drop(color: .black.opacity(colorScheme == .dark ? 0.25 : 0.06),
                                                          radius: colorScheme == .dark ? 6 : 10, y: colorScheme == .dark ? 2 : 3)))
            }
            .overlay {
                // Dark mode: a faint top highlight reads as elevation; light mode relies on the shadow.
                shape.strokeBorder(LinearGradient(colors: colorScheme == .dark ? [.white.opacity(0.10), .white.opacity(0.04)]
                                                                               : [.black.opacity(0.06), .black.opacity(0.05)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
            }
    }
}

extension View {
    /// The standard grouped surface: control background, hairline border, continuous corners.
    func pocketCard(padding: CGFloat = PocketSpacing.l, radius: CGFloat = PocketRadius.large) -> some View {
        modifier(PocketCardModifier(padding: padding, radius: radius))
    }

    /// Standard detail-page frame: fills the split view column and pins content to the top leading edge.
    func pocketPage() -> some View {
        padding(PocketSpacing.page)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

extension View {
    /// A grouped settings form inside a page: macOS keeps such forms at a readable width, so it is pinned to
    /// the page's leading edge, under the heading, instead of floating in the middle of a wide window.
    func pocketFormPage() -> some View {
        formStyle(.grouped)
            .contentMargins(.horizontal, 0)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// The app's one switch: the small, Settings-sized switch on every page, card and row, so on/off controls
    /// never mix sizes side by side.
    func pocketSwitch() -> some View { toggleStyle(.switch).controlSize(.small) }

    /// A settings row in a card: the label (title and any detail) on the leading side, the switch on the
    /// trailing edge, as in System Settings. Use `pocketSwitch()` for a switch that sits inline next to other
    /// controls.
    func pocketSwitchRow() -> some View { toggleStyle(PocketSwitchRowStyle()) }
}

private struct PocketSwitchRowStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { PocketSwitchRow(configuration: configuration) }
}

private struct PocketSwitchRow: View {
    let configuration: ToggleStyleConfiguration
    /// Honours `labelsHidden()` like the built-in styles: a row that draws its own label shows only the
    /// switch.
    @Environment(\.labelsVisibility) private var labelsVisibility

    var body: some View {
        // Only the switch is small; the label keeps the row's text size.
        let toggle = Toggle(configuration).toggleStyle(.switch).controlSize(.small).labelsHidden()
        if labelsVisibility == .hidden {
            toggle
        } else {
            HStack(alignment: .center, spacing: PocketSpacing.m) {
                // VoiceOver reads the label once, from the switch itself.
                configuration.label.accessibilityHidden(true)
                Spacer(minLength: PocketSpacing.m)
                toggle
            }
        }
    }
}

// MARK: - Headings

/// The standard top of every page: icon, title and subtitle (with optional actions on the right), then an
/// optional summary, then the page's sections as a full-width tab bar when the page provides them with
/// `pocketPageSections`. Keeping that order here means no page places its tabs differently.
struct PocketPageHeading<Accessory: View, Summary: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let icon: String
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let summary: Summary
    @Environment(\.pocketTint) private var tint
    @Environment(\.pocketPageSections) private var sections
    @State private var availableWidth: CGFloat = 1_000

    init(title: LocalizedStringKey, subtitle: LocalizedStringKey, icon: String,
         @ViewBuilder accessory: () -> Accessory, @ViewBuilder summary: () -> Summary) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.accessory = accessory()
        self.summary = summary()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            headingRow
            summary
            if let sections {
                GlassTabBar(tabs: sections.tabs, selection: sections.selection, tinted: sections.tinted)
                    .accessibilityLabel(sections.label)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var headingRow: some View {
        Group {
            if availableWidth < 760 {
                VStack(alignment: .leading, spacing: PocketSpacing.m) {
                    heading
                    accessory
                }
            } else {
                HStack(alignment: .center, spacing: PocketSpacing.l) {
                    heading
                    Spacer(minLength: PocketSpacing.m)
                    accessory.fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
    }

    private var heading: some View {
        HStack(alignment: .center, spacing: PocketSpacing.l) {
            PocketIconTile(symbol: icon, tint: tint, size: PocketIconSize.page).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(title).font(.system(.title, design: .default, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                subtitleText

            }
        }
    }
}

extension PocketPageHeading {
    /// Above a tab bar the subtitle always takes two lines, so the tabs never move when a tab with a longer or
    /// shorter subtitle is chosen; a longer one ends in an ellipsis, with the whole text in the tooltip. Pages
    /// without tabs let it wrap.
    @ViewBuilder fileprivate var subtitleText: some View {
        let text = Text(subtitle).font(.callout).foregroundStyle(.secondary)
        if sections != nil {
            text.lineLimit(2, reservesSpace: true).truncationMode(.tail).help(Text(subtitle))
        } else {
            text.fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension PocketPageHeading where Summary == EmptyView {
    init(title: LocalizedStringKey, subtitle: LocalizedStringKey, icon: String, @ViewBuilder accessory: () -> Accessory) {
        self.init(title: title, subtitle: subtitle, icon: icon, accessory: accessory) { EmptyView() }
    }
}

extension PocketPageHeading where Accessory == EmptyView, Summary == EmptyView {
    init(title: LocalizedStringKey, subtitle: LocalizedStringKey, icon: String) {
        self.init(title: title, subtitle: subtitle, icon: icon) { EmptyView() } summary: { EmptyView() }
    }
}

/// A page's sections; choosing one replaces the page's content. `PocketPageHeading` shows them as a
/// full-width tab bar under the heading and summary. The selection is type-erased so it can travel through
/// the environment to a heading that a child view owns (each Ağ tool draws its own heading).
struct PocketPageSections {
    fileprivate let tabs: [GlassTab<AnyHashable>]
    fileprivate let selection: Binding<AnyHashable>
    fileprivate let label: Text
    fileprivate let tinted: Bool

    init<ID: Hashable & Sendable>(_ tabs: [GlassTab<ID>], selection: Binding<ID>, label: LocalizedStringKey, tinted: Bool = true) {
        self.tabs = tabs.map { GlassTab(id: AnyHashable($0.id), text: $0.title, symbol: $0.symbol, tint: $0.tint) }
        self.selection = Binding {
            AnyHashable(selection.wrappedValue)
        } set: { erased in
            // Only this page's own tabs can be chosen, so the value is always an `ID`.
            if let id = erased.base as? ID { selection.wrappedValue = id }
        }
        self.label = Text(label)
        self.tinted = tinted
    }
}

extension EnvironmentValues {
    @Entry var pocketPageSections: PocketPageSections?
}

extension View {
    /// Gives the page heading inside this view its sections. Apply it to the heading itself, or to a child
    /// view that draws its own heading, so headings in sheets or unrelated content don't pick the tabs up.
    func pocketPageSections<ID: Hashable & Sendable>(_ tabs: [GlassTab<ID>], selection: Binding<ID>, label: LocalizedStringKey,
                                          tinted: Bool = true) -> some View {
        environment(\.pocketPageSections, PocketPageSections(tabs, selection: selection, label: label, tinted: tinted))
    }
}

struct PocketSectionHeader<Trailing: View>: View {
    let title: Text
    var icon: String?
    @ViewBuilder let trailing: Trailing

    init(_ title: LocalizedStringKey, icon: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = Text(title)
        self.icon = icon
        self.trailing = trailing()
    }

    /// Already-localized or user data text, shown verbatim.
    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, icon: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = Text(title)
        self.icon = icon
        self.trailing = trailing()
    }

    @Environment(\.pocketTint) private var tint

    var body: some View {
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
    init(_ title: LocalizedStringKey, icon: String? = nil) {
        self.init(title, icon: icon) { EmptyView() }
    }

    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, icon: String? = nil) {
        self.init(title, icon: icon) { EmptyView() }
    }
}

// MARK: - Feedback

/// Inline status message. Errors stay selectable so users can copy them into a report.
struct PocketMessage: View {
    let message: Text
    let tone: PocketTone
    /// Shows a close button when set.
    private var dismiss: (() -> Void)?

    init(_ message: LocalizedStringKey, error: Bool = false) {
        self.message = Text(message)
        tone = error ? .warning : .success
    }

    init(_ message: LocalizedStringKey, tone: PocketTone) {
        self.message = Text(message)
        self.tone = tone
    }

    /// Already-localized text (for example an error's `localizedDescription`), shown verbatim. Generic like
    /// `Text`'s own overload: a concrete `String` overload would win over the key for literals followed by
    /// further arguments (`PocketMessage("…", tone: .warning)`), leaving them unlocalized.
    @_disfavoredOverload
    init<S: StringProtocol>(_ message: S, error: Bool = false) {
        self.message = Text(message)
        tone = error ? .warning : .success
    }

    @_disfavoredOverload
    init<S: StringProtocol>(_ message: S, tone: PocketTone) {
        self.message = Text(message)
        self.tone = tone
    }

    var body: some View {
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
    func dismissible(_ action: @escaping () -> Void) -> PocketMessage {
        var copy = self
        copy.dismiss = action
        return copy
    }
}

struct PocketStatusBadge: View {
    let text: Text
    var systemImage: String?
    var tone: PocketTone = .neutral
    /// A colour of its own instead of the tone's, for a badge that names a kind rather than a state.
    var tint: Color?
    /// On a selected table or list row the highlight is the background: the badge turns white like the row's text.
    @Environment(\.backgroundProminence) private var prominence

    init(text: LocalizedStringKey, systemImage: String? = nil, tone: PocketTone = .neutral) {
        self.text = Text(text)
        self.systemImage = systemImage
        self.tone = tone
    }

    init(_ text: Text, systemImage: String? = nil, tint: Color) {
        self.text = text
        self.systemImage = systemImage
        self.tint = tint
    }

    /// A composed text, such as a label with a running timer.
    init(_ text: Text, systemImage: String? = nil, tone: PocketTone = .neutral) {
        self.text = text
        self.systemImage = systemImage
        self.tone = tone
    }

    /// Already-localized or user data text, shown verbatim.
    @_disfavoredOverload
    init<S: StringProtocol>(text: S, systemImage: String? = nil, tone: PocketTone = .neutral) {
        self.text = Text(text)
        self.systemImage = systemImage
        self.tone = tone
    }

    var body: some View {
        let selected = prominence == .increased
        Group {
            if let systemImage {
                Label { text } icon: { Image(systemName: systemImage) }
            } else {
                text
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(selected ? Color.white : tint?.readableOnTintedFill ?? tone.readableTextColor)
        .padding(.horizontal, PocketSpacing.s)
        .padding(.vertical, PocketSpacing.xxs + 1)
        // Selected: no fill, so the white text keeps the row text's own contrast on the highlight; an outline keeps the shape.
        .background((tint ?? tone.color).opacity(selected ? 0 : 0.12), in: Capsule())
        .overlay { if selected { Capsule().strokeBorder(Color.white.opacity(0.7), lineWidth: 1) } }
    }
}

/// The one row every running scan on Disk Yöneticisi shows, whatever the tab: spinner, title, counters, the
/// item being read and a way out. Escape cancels, so the shortcut is the same everywhere.
struct PocketScanStatus: View {
    let title: String
    var counters: String?
    var current: String?
    /// 0...1 when the scan can say how far along it is; nil keeps the indeterminate spinner.
    var fraction: Double?
    let onCancel: () -> Void

    var body: some View {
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
    func announcesScan(running: Bool) -> some View {
        onChange(of: running) { _, isRunning in
            AccessibilityNotification.Announcement(isRunning ? String(localized: "Tarama başladı") : String(localized: "Tarama bitti")).post()
        }
    }
}

/// An empty or not-yet-run state: icon, one-line title, at most one line of detail and one primary action
/// that matches the page's toolbar. Pinned to the top of its space: centring it left a screen of nothing
/// above and below.
struct PocketEmptyState<Actions: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    var detail: LocalizedStringKey?
    @ViewBuilder let actions: Actions

    var body: some View {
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
    init(title: LocalizedStringKey, systemImage: String, detail: LocalizedStringKey? = nil) {
        self.init(title: title, systemImage: systemImage, detail: detail) { EmptyView() }
    }
}

/// Progress row shown while a long operation runs.
struct PocketProgressRow: View {
    let message: Text

    init(message: LocalizedStringKey) { self.message = Text(message) }

    /// Already-localized text, shown verbatim.
    @_disfavoredOverload
    init<S: StringProtocol>(message: S) { self.message = Text(message) }

    var body: some View {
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

// MARK: - Metrics

/// Compact KPI tile with an optional live sparkline.
/// Text parameters are localization keys; pass dynamic values by interpolation (`"\(value)"`).
struct PocketMetricTile: View {
    let title: LocalizedStringKey
    let value: LocalizedStringKey
    let detail: LocalizedStringKey
    var icon: String
    var color: Color
    var history: [Double] = []
    /// Upper bound for the sparkline's y-axis; nil scales to the data.
    var historyCeiling: Double? = 100

    var body: some View {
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
                .foregroundStyle(color)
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

struct PocketSparkline: View {
    let values: [Double]
    let color: Color
    var ceiling: Double? = 100
    var floor: Double = 0

    var body: some View {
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
struct PocketRing: View {
    let fraction: Double
    let color: Color
    var lineWidth: CGFloat = 7

    var body: some View {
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
struct PocketRingMetric: View {
    let title: LocalizedStringKey
    let value: LocalizedStringKey
    let fraction: Double?
    let color: Color
    var size: CGFloat = 76

    var body: some View {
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

// MARK: - Icons

/// `NSWorkspace.icon(forFile:)` hits LaunchServices and decodes an image on every call.
/// Table rows re-render often, so icons are cached by path.
@MainActor
enum PocketIconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 512
        return cache
    }()

    /// Icons are rasterised once at the size they are shown (32, 64 or 128 pt buckets, @2x). Keeping the
    /// workspace NSImage itself retained every representation up to 1024 px and cost ~300 MB for 119 apps.
    static func icon(for url: URL, pointSize: CGFloat = 32) -> NSImage {
        let bucket: CGFloat = pointSize <= 32 ? 32 : pointSize <= 64 ? 64 : 128
        let key = "\(url.path)#\(Int(bucket))" as NSString
        if let image = cache.object(forKey: key) { return image }
        let image = rasterize(NSWorkspace.shared.icon(forFile: url.path), points: bucket)
        cache.setObject(image, forKey: key)
        return image
    }

    /// Type icon keyed by extension, so scanning thousands of files keeps a handful of cache entries.
    /// Folders and packages (which may carry custom icons) still resolve by path.
    static func typeIcon(for url: URL, isDirectory: Bool) -> NSImage {
        if isDirectory { return icon(for: url) }
        let ext = url.pathExtension.lowercased()
        let key = "type:\(ext)" as NSString
        if let image = cache.object(forKey: key) { return image }
        let type = UTType(filenameExtension: ext) ?? .data
        let image = rasterize(NSWorkspace.shared.icon(for: type), points: 32)
        cache.setObject(image, forKey: key)
        return image
    }

    private static func rasterize(_ source: NSImage, points: CGFloat) -> NSImage {
        let pixels = Int(points * 2)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return source }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        source.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        rep.size = NSSize(width: points, height: points)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

struct PocketAppIcon: View {
    let url: URL?
    var size: CGFloat = 24

    var body: some View {
        Group {
            if let url {
                Image(nsImage: PocketIconCache.icon(for: url, pointSize: size)).resizable().interpolation(.high)
            } else {
                Image(systemName: "app.dashed").resizable().foregroundStyle(.secondary)
            }
        }
        .scaledToFit()
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Formatting

/// Formatters follow the language the app is running in (Settings → General → Language),
/// not the system region, so numbers and units match the surrounding copy.
/// The app language with the user's region. When it is `Locale.current` (the app-domain `AppleLocale` is kept
/// aligned, see `AppLanguage.alignLocale`), SwiftUI resolves `Text` literals from the cached string table:
/// ~0.2 µs per literal instead of ~30 µs (Turkish) or ~300 µs (English) for any other environment locale.
let pocketLocale: Locale = {
    let language = Bundle.main.preferredLocalizations.first ?? "tr"
    let current = Locale.current
    if current.language.languageCode?.identifier == language { return current }
    // Not aligned yet (first launch after a change): correct language and region, slower literal lookups.
    var components = Locale.Components(locale: current)
    components.languageComponents.languageCode = Locale.LanguageCode(language)
    return Locale(components: components)
}()

/// A clock time as 24-hour "HH:mm" with a two-digit hour, whatever the system 12/24-hour setting is.
func pocketClockTime(_ date: Date, calendar: Calendar = .current, timeZone: TimeZone = .current) -> String {
    date.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                             locale: Locale(identifier: "en_US_POSIX"), timeZone: timeZone, calendar: calendar))
}

/// The "Boyut birimi" choice (Stats Bar › Genel) for network rates and transferred data on every surface, so the
/// menu bar, Overview and the traffic page print the same number. Disk sizes stay decimal like Finder's.
@MainActor var pocketBinaryUnits: Bool { MenuBarSettingsStore.shared.preferences.binaryUnits }

@MainActor private let pocketByteFormatter: ByteCountFormatter = {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .binary
    formatter.allowsNonnumericFormatting = false
    return formatter
}()

/// Disk and file sizes: macOS (Finder, System Settings) reports them in decimal units. Memory keeps
/// `pocketBytes`.
@MainActor private let pocketDiskByteFormatter: ByteCountFormatter = {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    formatter.allowsNonnumericFormatting = false
    return formatter
}()

@MainActor
func pocketDiskBytes(_ value: UInt64) -> String {
    pocketDiskByteFormatter.string(fromByteCount: Int64(clamping: value))
}

@MainActor
func pocketDiskBytes(_ value: Int64) -> String {
    pocketDiskByteFormatter.string(fromByteCount: max(0, value))
}

@MainActor
func pocketBytes(_ value: UInt64) -> String {
    pocketByteFormatter.string(fromByteCount: Int64(clamping: value))
}

@MainActor
func pocketBytes(_ value: Int64) -> String {
    pocketByteFormatter.string(fromByteCount: max(0, value))
}

func pocketPercent(_ value: Double, decimals: Bool = false) -> String {
    (value / 100).formatted(.percent.precision(.fractionLength(decimals ? 1 : 0)).locale(pocketLocale))
}

/// A process's per-core CPU sample in the scale chosen in Settings → Monitoring.
func pocketProcessCPU(_ perCorePercent: Double) -> String {
    let scale = ProcessCPUScale.load(from: .standard)
    return pocketPercent(scale.value(perCorePercent, logicalCPUCount: ProcessInfo.processInfo.activeProcessorCount), decimals: true)
}

/// Human description of `ProcessInfo.ThermalState` names produced by the core.
func pocketThermalTitle(_ state: String?) -> String {
    switch state {
    case "nominal": String(localized: "Normal")
    case "fair": String(localized: "Hafif yüksek")
    case "serious": String(localized: "Yüksek")
    case "critical": String(localized: "Kritik")
    case nil: "—"
    default: String(localized: "Bilinmiyor")
    }
}

func pocketThermalTone(_ state: String?) -> PocketTone {
    PocketTone(status: StatusScale.thermal(state))
}

extension PocketTone {
    /// A `StatusScale` level as a tone: normal reads as success, an unknown reading as neutral.
    init(status level: MenuBarLevel?, normal: PocketTone = .success) {
        switch level {
        case .critical: self = .critical
        case .warning: self = .warning
        case .normal: self = normal
        case nil: self = .neutral
        }
    }
}

/// What a disk's `StatusScale` level means in words, so colour is never the only signal; nil when normal.
func pocketDiskLevelNote(_ level: MenuBarLevel?) -> String? {
    switch level {
    case .warning: String(localized: "yer azalıyor")
    case .critical: String(localized: "yer çok az")
    case .normal, nil: nil
    }
}

/// A generic level in words for VoiceOver; nil when normal or unknown.
func pocketLevelNote(_ level: MenuBarLevel?) -> String? {
    switch level {
    case .warning: String(localized: "uyarı")
    case .critical: String(localized: "kritik")
    case .normal, nil: nil
    }
}

/// A bar or ring in its own colour until its reading reaches a `StatusScale` warning or critical level.
func pocketStatusColor(_ level: MenuBarLevel?, tint: Color) -> Color {
    PocketTone(status: level, normal: .neutral) == .neutral ? tint : PocketTone(status: level).color
}

/// The kind of link the Mac reaches the network over, as the menu bar and Overview name it.
func pocketLinkTitle(_ link: ConnectivitySnapshot.Link?) -> String {
    switch link ?? ConnectivitySnapshot.Link.none {
    case .wifi: "Wi-Fi"
    case .ethernet: "Ethernet"
    case .other: String(localized: "Diğer")
    case .none: String(localized: "Yok")
    }
}

func pocketPowerSourceTitle(_ source: String?) -> String {
    switch source {
    case "AC Power": String(localized: "Priz")
    case "Battery Power": String(localized: "Pil")
    case "UPS Power": "UPS"
    case nil, "unknown": String(localized: "Bilinmiyor")
    case let value?: value
    }
}

func pocketDuration(_ seconds: Double) -> String {
    let minutes = Int(max(0, seconds) / 60)
    let days = minutes / 1440, hours = (minutes % 1440) / 60, rest = minutes % 60
    if days > 0 { return hours > 0 ? String(localized: "\(days) gün \(hours) sa") : String(localized: "\(days) gün") }
    if hours > 0 { return rest > 0 ? String(localized: "\(hours) sa \(rest) dk") : String(localized: "\(hours) sa") }
    return String(localized: "\(rest) dk")
}

/// Core reports BSD process states in English identifiers.
func pocketProcessStateTitle(_ state: String) -> String {
    switch state {
    case "running": String(localized: "Çalışıyor")
    case "sleeping": String(localized: "Bekliyor")
    case "stopped": String(localized: "Durduruldu")
    case "starting": String(localized: "Başlatılıyor")
    case "zombie": String(localized: "Zombi")
    default: String(localized: "Bilinmiyor")
    }
}

// Note: never apply `.clipShape` to a container holding a Table/List/NSScrollView. It forces the whole
// scrolled content into an offscreen mask (measured: +230 MB GPU memory on the Applications table).
// Use a stroked overlay for the rounded frame instead.

// MARK: - Controls

/// Search field used on every page: fixed 30 pt height, magnifier, clear button, accent focus ring.
/// Pass the page's FocusState binding to keep ⌘F (pocketFind) focusing working.
struct PocketSearchField: View {
    let prompt: LocalizedStringKey
    @Binding var text: String
    var focus: FocusState<Bool>.Binding?
    @FocusState private var ownFocus: Bool

    init(_ prompt: LocalizedStringKey, text: Binding<String>, focus: FocusState<Bool>.Binding? = nil) {
        self.prompt = prompt
        _text = text
        self.focus = focus
    }

    private var isFocused: Bool { focus?.wrappedValue ?? ownFocus }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isFocused ? Color.accentColor : Color.primary)
                .accessibilityHidden(true)
            field
            if !text.isEmpty {
                Button { text = ""; if let focus { focus.wrappedValue = true } else { ownFocus = true } } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Aramayı temizle")
                .accessibilityLabel("Aramayı temizle")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .modifier(PocketSearchFieldSurface())
        .pocketFocusRing(isFocused, in: Capsule())
        .animation(.easeOut(duration: 0.12), value: isFocused)
    }

    @ViewBuilder private var field: some View {
        let textField = TextField(prompt, text: $text)
            .textFieldStyle(.plain)
            .font(.body)
            .accessibilityLabel(Text(prompt))
            .onExitCommand { text = "" }
        if let focus { textField.focused(focus) } else { textField.focused($ownFocus) }
    }
}

extension View {
    /// The system keyboard focus ring around a custom text-field surface. A `.plain` text field draws no ring
    /// of its own, so without this a focused field looked the same as an idle one.
    func pocketFocusRing<S: InsettableShape>(_ isFocused: Bool, in shape: S) -> some View {
        overlay {
            shape.strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3)
                .padding(-3)
                .opacity(isFocused ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// An interactive glass capsule (a quiet fill when the field sits on a glass surface such as a popover).
/// Untinted: the focus ring and the accent magnifier already show focus, and a tint belongs to prominence.
/// Show Borders draws the edge a custom control needs; the system button styles do this themselves.
private struct PocketSearchFieldSurface: ViewModifier {
    @Environment(\.accessibilityShowBorders) private var showBorders

    func body(content: Content) -> some View {
        content
            .contentShape(Capsule())
            .adaptiveGlass(.regular.interactive(), in: .capsule)
            .overlay { if showBorders { Capsule().strokeBorder(.primary.opacity(0.6), lineWidth: 1) } }
    }
}

/// Primary and secondary buttons, applied app-wide as the default button style.
/// The system Liquid Glass styles (`.glassProminent` for the primary action, `.glass` otherwise), which
/// bring their own press, hover and shimmer feedback.
struct PocketButtonStyle: PrimitiveButtonStyle {
    enum Kind { case primary, secondary }
    let kind: Kind

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        switch kind {
        case .primary: Button(configuration).buttonStyle(.adaptiveGlassProminent)
        case .secondary: Button(configuration).buttonStyle(.adaptiveGlass)
        }
    }
}

extension PrimitiveButtonStyle where Self == PocketButtonStyle {
    static var pocketPrimary: PocketButtonStyle { PocketButtonStyle(kind: .primary) }
    static var pocketSecondary: PocketButtonStyle { PocketButtonStyle(kind: .secondary) }
}

// MARK: - Equal-height grid

/// Adaptive grid whose cells in one row share the tallest cell's height (LazyVGrid sizes each cell on its
/// own). Cells that declare `.frame(maxHeight: .infinity)` fill the row; use for short, non-lazy card lists.
/// Places items left to right and wraps to a new line when the width runs out, keeping every item at its
/// ideal size (chips and tags never squeeze their text).
struct PocketFlowLayout: Layout {
    var spacing: CGFloat = PocketSpacing.xs
    var lineSpacing: CGFloat = PocketSpacing.xs

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        for (index, origin) in result.origins.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += lineHeight + lineSpacing; lineHeight = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return (CGSize(width: widest, height: y + lineHeight), origins)
    }
}

struct PocketEqualHeightGrid: Layout {
    var minimumWidth: CGFloat
    var spacing: CGFloat = PocketSpacing.m

    func columnCount(for width: CGFloat) -> Int {
        let columns = ((width + spacing) / (minimumWidth + spacing)).rounded(.down)
        // An unbounded proposal (a parent measuring the largest size) has no column count of its own.
        guard columns.isFinite else { return 1 }
        return max(1, Int(columns))
    }

    private func rowHeights(subviews: Subviews, columns: Int, columnWidth: CGFloat) -> [CGFloat] {
        var heights: [CGFloat] = []
        for start in stride(from: 0, to: subviews.count, by: columns) {
            let row = subviews[start ..< min(start + columns, subviews.count)]
            heights.append(row.map { $0.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height }.max() ?? 0)
        }
        return heights
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let proposed = proposal.width ?? minimumWidth
        let width = proposed.isFinite ? proposed : minimumWidth
        let columns = columnCount(for: width)
        let columnWidth = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        let heights = rowHeights(subviews: subviews, columns: columns, columnWidth: columnWidth)
        let total = heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1))
        return CGSize(width: width, height: total)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = columnCount(for: bounds.width)
        let columnWidth = (bounds.width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        let heights = rowHeights(subviews: subviews, columns: columns, columnWidth: columnWidth)
        var y = bounds.minY
        for (rowIndex, start) in stride(from: 0, to: subviews.count, by: columns).enumerated() {
            for offset in 0 ..< min(columns, subviews.count - start) {
                subviews[start + offset].place(at: CGPoint(x: bounds.minX + CGFloat(offset) * (columnWidth + spacing), y: y),
                                               anchor: .topLeading,
                                               proposal: ProposedViewSize(width: columnWidth, height: heights[rowIndex]))
            }
            y += heights[rowIndex] + spacing
        }
    }
}
