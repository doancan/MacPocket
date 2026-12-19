import MacPocketCore
import MacPocketUI
import SwiftUI

/// The GPU at a glance: three rings (the device, the fragment work and the geometry work) that glide to each new
/// reading, with the figures beside them.
struct GPUOverviewCard: View {
    let gpu: GPUSnapshot
    let physicalMemory: UInt64
    /// The card's own width: the rings sit beside the figures from this width up and above them below it.
    @State private var width: CGFloat = 600
    private static let ringsBesideWidth: CGFloat = 430

    private static let deviceColor = Color.green
    private static let rendererColor = Color.cyan
    private static let tilerColor = Color.orange

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("GPU", icon: "display") {
                if let model = gpu.model { Text(verbatim: model) }
            }
            if width >= Self.ringsBesideWidth {
                HStack(alignment: .center, spacing: PocketSpacing.xl) { rings; details }
            } else {
                VStack(spacing: PocketSpacing.l) { rings; details }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .pocketCard()
    }

    private var rings: some View {
        GPURings(values: GPURings.Values(device: gpu.utilizationPercent, renderer: gpu.rendererPercent ?? 0, tiler: gpu.tilerPercent ?? 0),
                 showsRenderer: gpu.rendererPercent != nil, showsTiler: gpu.tilerPercent != nil,
                 colors: (Self.deviceColor, Self.rendererColor, Self.tilerColor))
            .frame(width: 168, height: 168)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            legendRow("Kullanım", gpu.utilizationPercent, color: Self.deviceColor, help: "GPU’nun meşgul olduğu sürenin payı")
            if let renderer = gpu.rendererPercent {
                legendRow("Görüntü işleme", renderer, color: Self.rendererColor, help: "Piksel (fragment) işi")
            }
            if let tiler = gpu.tilerPercent {
                legendRow("Geometri", tiler, color: Self.tilerColor, help: "Köşe noktası ve karolama (tiler) işi")
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: PocketSpacing.l, verticalSpacing: PocketSpacing.xs) {
                if let count = gpu.coreCount { facts("GPU çekirdeği", "\(count)") }
                if let memory = gpu.memoryInUseBytes, physicalMemory > 0 {
                    facts("Kullandığı bellek", "\(pocketBytes(memory)) · \(pocketPercent(Double(memory) / Double(physicalMemory) * 100, decimals: true))")
                }
            }
            .font(.callout)
            Text("Apple silikonda GPU, ayrı bir video belleği değil sistemin birleşik belleğini kullanır.")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minWidth: 180, maxWidth: 420, alignment: .leading)
    }

    private func legendRow(_ title: LocalizedStringKey, _ percent: Double, color: Color, help: LocalizedStringKey) -> some View {
        HStack(spacing: PocketSpacing.s) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(title)
            Spacer(minLength: PocketSpacing.m)
            Text(pocketPercent(percent, decimals: true)).monospacedDigit().fontWeight(.medium)
        }
        .help(help)
        .accessibilityElement(children: .combine)
    }

    private func facts(_ title: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

/// Three concentric rings, one per measure. Nothing moves: each ring shows its latest reading.
struct GPURings: View {
    struct Values: Equatable {
        var device: Double
        var renderer: Double
        var tiler: Double
    }

    let values: Values
    let showsRenderer: Bool
    let showsTiler: Bool
    let colors: (device: Color, renderer: Color, tiler: Color)

    private static let lineWidth: CGFloat = 15
    private static let gap: CGFloat = 5

    var body: some View {
        ZStack {
            ring(values.device, color: colors.device, inset: 0)
            if showsRenderer { ring(values.renderer, color: colors.renderer, inset: Self.lineWidth + Self.gap) }
            if showsTiler { ring(values.tiler, color: colors.tiler, inset: 2 * (Self.lineWidth + Self.gap)) }
            VStack(spacing: 0) {
                Text(pocketPercent(values.device)).font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("GPU").font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("GPU kullanımı")
        .accessibilityValue(pocketPercent(values.device))
    }

    private func ring(_ percent: Double, color: Color, inset: CGFloat) -> some View {
        ZStack {
            Circle().stroke(color.opacity(0.16), lineWidth: Self.lineWidth)
            RingArc(fraction: min(1, max(0, percent / 100)))
                .stroke(LinearGradient(colors: [color.opacity(0.65), color], startPoint: .top, endPoint: .bottom),
                        style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
        }
        .padding(inset + Self.lineWidth / 2)
    }
}

/// An arc from twelve o'clock, clockwise.
struct RingArc: Shape {
    var fraction: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        // A zero-length round cap would still draw a dot; below a sliver the ring is simply empty.
        guard fraction > 0.004 else { return path }
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: min(rect.width, rect.height) / 2,
                    startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
        return path
    }
}
