import MacPocketUI
import SwiftUI

/// A smooth curve through points, built so that it never changes behind its newest point.
///
/// Each segment's tangents come from the slopes of that segment and the one before it, never from the next one, so
/// adding a sample only adds a segment: what is already on screen keeps its shape. A tangent is flattened where the
/// direction turns and limited elsewhere, so the curve does not overshoot the values it joins (a percentage never
/// draws past 0 or 100).
struct HistoryCurve: Sendable, Equatable {
    struct Segment: Sendable, Equatable {
        let start: CGPoint, control1: CGPoint, control2: CGPoint, end: CGPoint
    }

    let segments: [Segment]

    init(points: [CGPoint]) {
        var segments: [Segment] = []
        for index in points.indices.dropFirst() {
            let from = points[index - 1], to = points[index]
            let width = to.x - from.x
            guard width > 0 else { continue }
            let slope = (to.y - from.y) / width
            let before = index >= 2 ? (from.y - points[index - 2].y) / max(from.x - points[index - 2].x, .leastNonzeroMagnitude) : slope
            // Leaving `from`: follow the incoming slope unless the direction turns, and never steeper than 3x this one.
            let leaving: CGFloat
            if before * slope <= 0 { leaving = 0 } else { leaving = (before < 0 ? -1 : 1) * min(abs(before), 3 * abs(slope)) }
            segments.append(Segment(start: from,
                                    control1: CGPoint(x: from.x + width / 3, y: from.y + leaving * width / 3),
                                    control2: CGPoint(x: to.x - width / 3, y: to.y - slope * width / 3),
                                    end: to))
        }
        self.segments = segments
    }

    func forward(into path: inout Path, moveToStart: Bool) {
        guard let first = segments.first else { return }
        if moveToStart { path.move(to: first.start) } else { path.addLine(to: first.start) }
        for segment in segments { path.addCurve(to: segment.end, control1: segment.control1, control2: segment.control2) }
    }

    /// The same curve walked from its end back to its start, to close a band.
    func backward(into path: inout Path) {
        guard let last = segments.last else { return }
        path.addLine(to: last.end)
        for segment in segments.reversed() { path.addCurve(to: segment.start, control1: segment.control2, control2: segment.control1) }
    }
}

/// The geometry of the processor (user over system) and GPU history, built once per sample.
///
/// The newest sample sits at the right edge (`size.width`); older ones to the left at a fixed scale of
/// `pixelsPerSecond`. Because it is a plain value of paths, it is `Sendable`, needs no main actor, and can be
/// tested without a view.
struct HistoryLayers: Sendable, Equatable {
    var systemArea = Path()
    var userArea = Path()
    var userEdge = Path()
    var gpuLine = Path()
    var pixelsPerSecond: CGFloat = 0

    init() {}

    /// - Parameter window: the seconds the full width shows. Older samples are left out, except those within `margin`
    ///   before it: the picture is shifted right by up to one interval, so the left edge needs that much more.
    init(samples: [PocketSample], window: TimeInterval, margin: TimeInterval? = nil, size: CGSize) {
        guard let last = samples.last, samples.count >= 2, size.width > 0, size.height > 0, window > 0 else { return }
        pixelsPerSecond = size.width / CGFloat(window)
        let oldest = last.date.addingTimeInterval(-(window + (margin ?? window * 0.1)))
        let visible = samples.filter { $0.date >= oldest }
        guard visible.count >= 2 else { return }
        func x(_ sample: PocketSample) -> CGFloat { size.width - CGFloat(last.date.timeIntervalSince(sample.date)) * pixelsPerSecond }
        func y(_ percent: Double) -> CGFloat { size.height * (1 - CGFloat(min(100, max(0, percent)) / 100)) }

        let floorCurve = HistoryCurve(points: visible.map { CGPoint(x: x($0), y: y(0)) })
        let systemCurve = HistoryCurve(points: visible.map { CGPoint(x: x($0), y: y($0.cpuSystem)) })
        let totalCurve = HistoryCurve(points: visible.map { CGPoint(x: x($0), y: y($0.cpuSystem + $0.cpuUser)) })
        systemArea = Self.band(top: systemCurve, bottom: floorCurve)
        userArea = Self.band(top: totalCurve, bottom: systemCurve)
        totalCurve.forward(into: &userEdge, moveToStart: true)

        // A run of GPU readings is one smooth subpath; a sample without one breaks the line instead of drawing a zero.
        var run: [CGPoint] = []
        func flush() {
            HistoryCurve(points: run).forward(into: &gpuLine, moveToStart: true)
            run = []
        }
        for sample in visible {
            if let gpu = sample.gpu { run.append(CGPoint(x: x(sample), y: y(gpu))) } else { flush() }
        }
        flush()
    }

    private static func band(top: HistoryCurve, bottom: HistoryCurve) -> Path {
        var path = Path()
        top.forward(into: &path, moveToStart: true)
        bottom.backward(into: &path)
        path.closeSubpath()
        return path
    }
}

/// The processor (user over system) and GPU history over the last minute, as smooth curves.
///
/// Swift Charts rebuilt every mark each sample and stepped its time axis. Here the paths are built once per sample (see
/// `HistoryLayers`) and a `Canvas` draws them; nothing moves between samples, so nothing is redrawn between them.
struct ProcessorHistoryChart: View {
    let samples: [PocketSample]
    /// Seconds between samples.
    let interval: TimeInterval
    @Environment(\.pocketTint) private var tint
    @Environment(\.colorScheme) private var colorScheme

    /// The seconds the width shows.
    static let windowSeconds: TimeInterval = 60
    private static let gridValues: [Double] = [0, 25, 50, 75, 100]
    private static let labelWidth: CGFloat = 40

    var body: some View {
        HStack(alignment: .top, spacing: PocketSpacing.s) {
            GeometryReader { geometry in
                plot(size: geometry.size)
            }
            labels
        }
        .accessibilityElement(children: .ignore)
    }

    private func plot(size: CGSize) -> some View {
        let layers = HistoryLayers(samples: samples, window: Self.windowSeconds, margin: interval * 2, size: size)
        return Canvas { context, size in
            drawGrid(&context, size: size)
            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            let system = PocketTheme.brandSecondary
            let gradientEnd = CGPoint(x: 0, y: size.height)
            context.fill(layers.systemArea, with: .linearGradient(Gradient(colors: [system.opacity(0.9), system.opacity(0.35)]),
                                                                 startPoint: .zero, endPoint: gradientEnd))
            context.fill(layers.userArea, with: .linearGradient(Gradient(colors: [tint.opacity(0.85), tint.opacity(0.25)]),
                                                               startPoint: .zero, endPoint: gradientEnd))
            context.stroke(layers.userEdge, with: .color(tint), style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
            context.stroke(layers.gpuLine, with: .color(.green), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }

    private func drawGrid(_ context: inout GraphicsContext, size: CGSize) {
        let color = Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08)
        for value in Self.gridValues {
            var line = Path()
            let y = size.height * (1 - value / 100)
            line.move(to: CGPoint(x: 0, y: y))
            line.addLine(to: CGPoint(x: size.width, y: y))
            context.stroke(line, with: .color(color), lineWidth: 0.5)
        }
    }

    /// The percent labels, aligned with the grid lines.
    private var labels: some View {
        GeometryReader { geometry in
            ForEach(Self.gridValues, id: \.self) { value in
                Text(verbatim: pocketPercent(value))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .position(x: Self.labelWidth / 2, y: geometry.size.height * (1 - value / 100))
            }
        }
        .frame(width: Self.labelWidth)
        .accessibilityHidden(true)
    }
}
