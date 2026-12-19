import MacPocketCore
import MacPocketUI
import SwiftUI

/// The İşlem Gücü tab: the processor and GPU history, the load of every core, the GPU at a glance and, next to it,
/// the Metal figures graphics developers look for. All of it is already in the system snapshot and the sample ring;
/// nothing here samples anything.
struct PerformanceCPUTab: View {
    let model: PocketModel
    @Environment(\.pocketTint) private var tint
    /// The width of the tab, measured: the two GPU cards sit side by side from this width up. (`ViewThatFits`
    /// measures the one-line width of the notes and never found room.)
    @State private var width: CGFloat = 1_000
    private static let sideBySideWidth: CGFloat = 860

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            historyCard
            coresCard
            if let gpu = model.system?.gpu {
                if width >= Self.sideBySideWidth {
                    HStack(alignment: .top, spacing: PocketSpacing.l) { gpuCard(gpu); metalCard(gpu) }
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: PocketSpacing.l) { gpuCard(gpu); metalCard(gpu) }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    // MARK: - History

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("İşlemci ve GPU kullanımı", icon: "cpu") {
                if let system = model.system, let user = system.cpuUserPercent, let kernel = system.cpuSystemPercent {
                    let gpu = system.gpu.map { " · GPU \(pocketPercent($0.utilizationPercent, decimals: true))" } ?? ""
                    Text("Kullanıcı \(pocketPercent(user, decimals: true)) · Sistem \(pocketPercent(kernel, decimals: true))\(gpu)")
                        .monospacedDigit()
                }
            }
            if model.samples.count < 2 {
                ContentUnavailableView("Örnekler toplanıyor", systemImage: "chart.xyaxis.line",
                                       description: Text("İlk ölçüm aralığından sonra grafik oluşur."))
                    .frame(minHeight: 220)
            } else {
                ProcessorHistoryChart(samples: model.samples, interval: model.refreshSeconds)
                    .frame(height: 220)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("İşlemci ve GPU kullanım grafiği")
                    .accessibilityValue(model.cpuLabel)
                legend
            }
        }
        .pocketCard()
    }

    private var legend: some View {
        HStack(spacing: PocketSpacing.l) {
            legendItem("Kullanıcı", color: tint)
            legendItem("Sistem", color: PocketTheme.brandSecondary)
            if model.samples.contains(where: { $0.gpu != nil }) { legendItem("GPU", color: .green) }
            Spacer(minLength: PocketSpacing.s)
            Text("Son \(Int(ProcessorHistoryChart.windowSeconds)) sn").foregroundStyle(.secondary)
        }
        .font(.caption)
    }

    private func legendItem(_ title: LocalizedStringKey, color: Color) -> some View {
        Label { Text(title) } icon: { Circle().fill(color).frame(width: 8, height: 8) }
    }

    // MARK: - Cores

    private var coresCard: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Çekirdek başına yük", icon: "square.grid.3x3") {
                if let averages = model.system?.loadAverages, averages.count == 3 {
                    Text("Yük ortalaması \(averages.map { $0.formatted(.number.precision(.fractionLength(2))) }.joined(separator: " · "))")
                        .monospacedDigit()
                        .help("Son 1, 5 ve 15 dakikada çalışmayı bekleyen süreç sayısının ortalaması. Mantıksal çekirdek sayısının üstü yoğunluk anlamına gelir.")
                }
            }
            if let cores = model.system?.cpuCorePercents, !cores.isEmpty {
                CoreLoadChart(percents: cores, topology: .current, tint: tint)
            } else {
                PocketProgressRow(message: "Çekirdek örneği bekleniyor…")
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .pocketCard()
    }

    // MARK: - GPU and Metal

    private func gpuCard(_ gpu: GPUSnapshot) -> some View {
        GPUOverviewCard(gpu: gpu, physicalMemory: model.system?.physicalMemoryBytes ?? 0)
    }

    private func metalCard(_ gpu: GPUSnapshot) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Metal bellek ve sahne", icon: "square.stack.3d.up")
            Grid(alignment: .leading, horizontalSpacing: PocketSpacing.l, verticalSpacing: PocketSpacing.s) {
                if let value = gpu.memoryInUseBytes { row("Kullanımdaki bellek", pocketBytes(value)) }
                if let value = gpu.allocatedMemoryBytes { row("Ayrılan bellek", pocketBytes(value)) }
                if let value = gpu.parameterBufferBytes { row("Parametre tamponu", pocketBytes(value)) }
                if let value = gpu.tiledSceneBytes { row("Sahnenin tamponu", pocketBytes(value)) }
                if let value = gpu.splitSceneCount {
                    row("Bölünen sahne", splitSceneText(total: value))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .font(.callout)
            Text("Sahne, parametre tamponuna sığmazsa GPU onu parçalara böler ve kare süresi uzar. Sayı pencere içinde artıyorsa katman, yarı saydam alan veya render hedefi sayısını azalt.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pocketCard()
    }

    private func splitSceneText(total: UInt64) -> String {
        Self.splitSceneText(total: total, samples: model.samples, window: ProcessorHistoryChart.windowSeconds)
    }

    /// The total since boot, and how much it grew over the window the chart shows (the seconds before the newest
    /// sample), not over the whole sample history, which is several times longer.
    static func splitSceneText(total: UInt64, samples: [PocketSample], window: TimeInterval) -> String {
        guard let newest = samples.last?.date, samples.count >= 2,
              let first = samples.first(where: { newest.timeIntervalSince($0.date) <= window && $0.gpuSplitScenes != nil })?.gpuSplitScenes,
              total >= first else { return total.formatted() }
        let grown = total - first
        return grown == 0 ? total.formatted() : "\(total.formatted()) · +\(grown.formatted())"
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}
