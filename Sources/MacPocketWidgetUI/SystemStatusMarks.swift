import MacPocketShared
import SwiftUI
import WidgetKit

/// The widget's colours for one rendering. Colour never carries a meaning alone: a warning also has a symbol and a
/// spoken word. Outside full colour the system tints the widget, so everything is drawn in the primary ink.
struct SystemStatusInk: Equatable {
    let accent: SystemStatusAccent
    let fullColor: Bool
    let dimmed: Bool

    static let primary = Color.primary
    /// `.secondary` measures below 4.5:1 on a light widget; this step stays above it in both appearances.
    static let secondary = Color.primary.opacity(0.8)
    static let track = Color.primary.opacity(0.14)

    var value: Color { dimmed ? Self.secondary : Self.primary }

    func mark(_ level: SystemStatusLevel) -> Color {
        if dimmed { return .primary.opacity(0.45) }
        guard fullColor else { return .primary }
        switch level {
        case .critical: return .red
        case .warning: return .orange
        case .normal: break
        }
        switch accent {
        case .automatic: return .accentColor
        case .blue: return .blue
        case .teal: return .teal
        case .purple: return .purple
        case .pink: return .pink
        case .graphite: return .gray
        }
    }
}

/// The symbol next to a reading that needs attention. The system's orange is too light for a small symbol on a light
/// widget, so both levels have a step per appearance that measures at least 4.5:1.
struct SystemStatusWarningMark: View {
    @Environment(\.colorScheme) private var colorScheme
    let level: SystemStatusLevel
    let ink: SystemStatusInk

    var body: some View {
        if level != .normal {
            Image(systemName: level == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                .imageScale(.small).foregroundStyle(ink.fullColor && !ink.dimmed ? Self.color(level, dark: colorScheme == .dark) : ink.value)
        }
    }

    static func color(_ level: SystemStatusLevel, dark: Bool) -> Color {
        switch (level, dark) {
        case (.critical, false): Color(red: 0.78, green: 0, blue: 0.08)
        case (.critical, true): Color(red: 1, green: 0.45, blue: 0.42)
        case (_, false): Color(red: 0.64, green: 0.30, blue: 0)
        case (_, true): Color(red: 1, green: 0.66, blue: 0.18)
        }
    }
}

struct SystemStatusRing<Center: View>: View {
    let fraction: Double?
    let color: Color
    let lineWidth: CGFloat
    @ViewBuilder let center: Center

    var body: some View {
        ZStack {
            if let fraction {
                Circle().stroke(SystemStatusInk.track, lineWidth: lineWidth)
                Circle().trim(from: 0, to: fraction)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .widgetAccentable()
            } else {
                // Not a share of anything: a plain disc, since an empty ring would read as zero.
                Circle().fill(SystemStatusInk.track).padding(-lineWidth / 2)
            }
            center
        }
        .padding(lineWidth / 2)
    }
}

struct SystemStatusBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(SystemStatusInk.track)
                Capsule().fill(color).frame(width: fraction > 0 ? max(height, proxy.size.width * fraction) : 0).widgetAccentable()
            }
        }
        .frame(height: height)
    }
}

/// A line over a light fill. Hours without readings (the Mac slept, MacPocket was closed) stay a gap.
struct SystemStatusTrendChart: View {
    let trend: SystemStatusItem.Trend
    let color: Color
    nonisolated static let longestStep: TimeInterval = 15 * 60

    var body: some View {
        ZStack {
            TrendShape(trend: trend, closed: true).fill(color.opacity(0.18))
            TrendShape(trend: trend, closed: false).stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .overlay(alignment: .bottom) { Rectangle().fill(SystemStatusInk.track).frame(height: 1) }
        .widgetAccentable()
    }

    nonisolated static func runs(_ points: [SystemStatusItem.Point]) -> [[SystemStatusItem.Point]] {
        points.reduce(into: []) { runs, point in
            if let last = runs.last?.last, point.date.timeIntervalSince(last.date) <= longestStep {
                runs[runs.count - 1].append(point)
            } else {
                runs.append([point])
            }
        }
    }

    private struct TrendShape: Shape {
        let trend: SystemStatusItem.Trend
        let closed: Bool

        func path(in rect: CGRect) -> Path {
            guard let first = trend.points.first?.date, let last = trend.points.last?.date, last > first else { return Path() }
            // Half the line's width stays inside at the top, the bottom and the ends.
            let area = rect.insetBy(dx: 1, dy: 1)
            let span = trend.range.upperBound - trend.range.lowerBound
            func position(_ point: SystemStatusItem.Point) -> CGPoint {
                let height = min(1, max(0, (point.value - trend.range.lowerBound) / span))
                return CGPoint(x: area.minX + area.width * point.date.timeIntervalSince(first) / last.timeIntervalSince(first),
                               y: area.maxY - area.height * height)
            }
            var path = Path()
            for run in SystemStatusTrendChart.runs(trend.points) where run.count > 1 {
                let line = run.map(position)
                if closed, let start = line.first, let end = line.last {
                    path.move(to: CGPoint(x: start.x, y: area.maxY))
                    line.forEach { path.addLine(to: $0) }
                    path.addLine(to: CGPoint(x: end.x, y: area.maxY))
                    path.closeSubpath()
                } else {
                    path.addLines(line)
                }
            }
            return path
        }
    }
}
