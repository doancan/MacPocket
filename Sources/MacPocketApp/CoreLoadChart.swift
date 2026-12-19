import MacPocketCore
import MacPocketUI
import SwiftUI

/// Efficiency cores are green, performance cores take the page's colour. The kinds come from the system
/// (`CPUTopology`), so every Apple silicon generation is covered, and an Intel Mac simply has one colour.
func pocketCoreColor(_ kind: CPUTopology.CoreKind, performance: Color) -> Color {
    kind == .efficiency ? .green : performance
}

func pocketCoreKindTitle(_ kind: CPUTopology.CoreKind) -> String {
    kind == .efficiency ? String(localized: "Verimlilik çekirdeği") : String(localized: "Performans çekirdeği")
}

/// Where the column of every core sits in a plot of a given size.
///
/// Every core gets an equal slot across the whole width and a slim column in the middle of it, so four cores and
/// thirty-two both fill the card. Edges land on whole points: on a 1x display a fractional edge is a blurred one.
struct CoreColumnLayout: Equatable {
    /// What fits above a column.
    enum ValueLabel: Equatable {
        case percent
        /// The figure without its percent sign, for slots too narrow for the sign.
        case number
        case hidden
    }

    static let columnWidthRange: ClosedRange<CGFloat> = 4...28
    /// The share of its slot a column takes before the limits apply.
    static let columnShare: CGFloat = 0.42
    static let minimumFillHeight: CGFloat = 2
    static let percentLabelSlot: CGFloat = 34
    static let numberLabelSlot: CGFloat = 21
    static let coreNumberSlot: CGFloat = 15

    let columns: [CGRect]
    let slotWidth: CGFloat

    init(count: Int, size: CGSize) {
        guard count > 0, size.width > 0, size.height > 0 else {
            columns = []
            slotWidth = 0
            return
        }
        let slot = size.width / CGFloat(count)
        // Whatever the limits say, a column leaves a point of its slot free: neighbours never touch.
        let width = min(max((slot * Self.columnShare).rounded(), Self.columnWidthRange.lowerBound),
                        Self.columnWidthRange.upperBound, max(1, (slot - 1).rounded(.down)))
        slotWidth = slot
        columns = (0..<count).map { index in
            let middle = (CGFloat(index) + 0.5) * slot
            return CGRect(x: (middle - width / 2).rounded(), y: 0, width: width, height: size.height)
        }
    }

    var cornerRadius: CGFloat { min(4, (columns.first?.width ?? 0) / 3) }

    var valueLabel: ValueLabel {
        if slotWidth >= Self.percentLabelSlot { return .percent }
        return slotWidth >= Self.numberLabelSlot ? .number : .hidden
    }

    /// Below this the numbers would touch, so only every other core is numbered.
    var numbersEveryCore: Bool { slotWidth >= Self.coreNumberSlot }

    /// The filled part of a column for a load between 0 and 1. An idle core keeps a sliver, so its column reads as
    /// a column and not as an empty track.
    func fill(at index: Int, level: Double) -> CGRect {
        guard columns.indices.contains(index) else { return .zero }
        let column = columns[index]
        let clamped = level.isFinite ? min(1, max(0, level)) : 0
        let height = max(Self.minimumFillHeight, column.height * clamped)
        return CGRect(x: column.minX, y: column.maxY - height, width: column.width, height: height)
    }
}

/// The filled parts of the columns, as Core Animation layers.
///
/// A SwiftUI animation of the fills (an animatable `Shape`, 0.4 s every 2 s) took the tab from about 0.1% of a
/// core to several percent in two measured runs. Layers glide in the render server instead: the app sets the new
/// frames once per sample and does nothing until the next one.
struct CoreColumnFills: NSViewRepresentable {
    struct Gradients: Equatable {
        let performance: [Color]
        let efficiency: [Color]
    }

    let percents: [Double]
    let topology: CPUTopology
    let gradients: Gradients
    let glides: Bool

    func makeNSView(context: Context) -> CoreColumnFillsView { CoreColumnFillsView() }

    func updateNSView(_ view: CoreColumnFillsView, context: Context) {
        view.show(CoreColumnFillsView.Content(percents: percents, topology: topology, gradients: gradients), glides: glides)
    }
}

final class CoreColumnFillsView: NSView {
    struct Content: Equatable {
        var percents: [Double] = []
        var topology = CPUTopology(kinds: [])
        var gradients = CoreColumnFills.Gradients(performance: [], efficiency: [])
    }

    private static let glideSeconds: CFTimeInterval = 0.4

    private var content = Content()
    private var laidOutSize = CGSize.zero
    /// One gradient per kind over the whole plot, so the colour of a column also says how high it is. Each is cut
    /// to its columns by a mask of one layer per core.
    private let performanceGradient = CAGradientLayer()
    private let efficiencyGradient = CAGradientLayer()
    private var columnLayers: [CALayer] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for gradient in [performanceGradient, efficiencyGradient] {
            gradient.mask = CALayer()
            layer?.addSublayer(gradient)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    func show(_ newContent: Content, glides: Bool) {
        guard newContent != content else { return }
        let sameColumns = newContent.percents.count == content.percents.count && newContent.topology == content.topology
        content = newContent
        // New columns appear where they belong; only a new reading of the same columns glides.
        apply(glides: glides && sameColumns && laidOutSize == bounds.size)
    }

    override func layout() {
        super.layout()
        if laidOutSize != bounds.size { apply(glides: false) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        apply(glides: false)
    }

    private func apply(glides: Bool) {
        laidOutSize = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(!glides)
        CATransaction.setAnimationDuration(Self.glideSeconds)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        rebuildColumnLayersIfNeeded()
        let layout = CoreColumnLayout(count: content.percents.count, size: bounds.size)
        for (index, column) in columnLayers.enumerated() {
            let fill = layout.fill(at: index, level: content.percents[index] / 100)
            column.frame = fill
            // A fill shorter than its corners would bulge; the corners shrink with it.
            column.cornerRadius = min(layout.cornerRadius, fill.height / 2)
        }
        CATransaction.commit()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            style(performanceGradient, colors: content.gradients.performance)
            style(efficiencyGradient, colors: content.gradients.efficiency)
        }
        CATransaction.commit()
    }

    private func style(_ gradient: CAGradientLayer, colors: [Color]) {
        gradient.frame = bounds
        gradient.mask?.frame = bounds
        gradient.colors = colors.map { NSColor($0).cgColor }
        // The view is flipped: the first colour is at the bottom.
        gradient.startPoint = CGPoint(x: 0.5, y: 1)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
    }

    private func rebuildColumnLayersIfNeeded() {
        let kinds = content.percents.indices.map { content.topology.kind(at: $0) }
        guard columnLayers.count != kinds.count || zip(columnLayers, kinds).contains(where: { $0.superlayer !== mask(for: $1) }) else { return }
        columnLayers.forEach { $0.removeFromSuperlayer() }
        columnLayers = kinds.map { kind in
            let column = CALayer()
            column.backgroundColor = .black
            column.cornerCurve = .continuous
            mask(for: kind)?.addSublayer(column)
            return column
        }
    }

    private func mask(for kind: CPUTopology.CoreKind) -> CALayer? {
        (kind == .efficiency ? efficiencyGradient : performanceGradient).mask
    }
}

/// One slim vertical column per logical core, like the menu bar's processor popover: a track, the load as a
/// gradient fill, the figure above and the core's number below.
///
/// The tracks and the text are one `Canvas` drawn once per sample. Only the fills move, and only for a moment when
/// a sample arrives: nothing here runs between samples.
struct CoreLoadChart: View {
    let percents: [Double]
    let topology: CPUTopology
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private static let plotHeight: CGFloat = 104
    private static let valueBand: CGFloat = 18
    private static let numberBand: CGFloat = 18

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            chart
            if topology.hasEfficiencyCores { legend }
        }
    }

    private var chart: some View {
        Canvas { context, size in
            drawStaticParts(&context, size: size)
        }
        .overlay {
            CoreColumnFills(percents: percents, topology: topology,
                            gradients: .init(performance: [tint, PocketTheme.brandSecondary], efficiency: [.green, .mint]),
                            glides: !reduceMotion)
                .padding(.top, Self.valueBand)
                .padding(.bottom, Self.numberBand)
        }
        .frame(height: Self.valueBand + Self.plotHeight + Self.numberBand)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Çekirdek kullanımı")
        .accessibilityChildren {
            ForEach(Array(percents.enumerated()), id: \.offset) { index, percent in
                Text(verbatim: "\(pocketCoreKindTitle(topology.kind(at: index))) \(index + 1)")
                    .accessibilityValue(pocketPercent(Self.clamped(percent)))
            }
        }
    }

    private func drawStaticParts(_ context: inout GraphicsContext, size: CGSize) {
        let plot = CGRect(x: 0, y: Self.valueBand, width: size.width, height: Self.plotHeight)
        let layout = CoreColumnLayout(count: percents.count, size: plot.size)
        let radius = CGSize(width: layout.cornerRadius, height: layout.cornerRadius)
        var tracks = Path()
        for column in layout.columns {
            tracks.addRoundedRect(in: column.offsetBy(dx: 0, dy: plot.minY), cornerSize: radius, style: .continuous)
        }
        context.fill(tracks, with: .color(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08)))

        for (index, column) in layout.columns.enumerated() {
            let percent = Self.clamped(percents[index])
            if let value = valueText(percent, label: layout.valueLabel) {
                context.draw(value.font(.caption).monospacedDigit().foregroundStyle(.primary),
                             at: CGPoint(x: column.midX, y: Self.valueBand / 2 - 1))
            }
            if layout.numbersEveryCore || index.isMultiple(of: 2) {
                context.draw(Text(verbatim: "\(index + 1)").font(.caption2).monospacedDigit().foregroundStyle(.secondary),
                             at: CGPoint(x: column.midX, y: plot.maxY + Self.numberBand / 2 + 1))
            }
        }
    }

    private func valueText(_ percent: Double, label: CoreColumnLayout.ValueLabel) -> Text? {
        switch label {
        case .percent: Text(verbatim: pocketPercent(percent))
        case .number: Text(verbatim: Int(percent.rounded()).formatted())
        case .hidden: nil
        }
    }

    private static func clamped(_ percent: Double) -> Double {
        percent.isFinite ? min(100, max(0, percent)) : 0
    }

    private var legend: some View {
        HStack(spacing: PocketSpacing.l) {
            legendItem("Performans \(topology.performanceCount)", color: pocketCoreColor(.performance, performance: tint))
            legendItem("Verimlilik \(topology.efficiencyCount)", color: pocketCoreColor(.efficiency, performance: tint))
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func legendItem(_ title: LocalizedStringKey, color: Color) -> some View {
        Label { Text(title) } icon: { Circle().fill(color).frame(width: 8, height: 8) }
    }
}
