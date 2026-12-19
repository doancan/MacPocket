import MacPocketBenchmark
import Charts
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Stres Testi: sustained CPU, GPU and memory load with live rates, sensors and a stability verdict.
struct StressTestSection: View {
    let model: PocketModel
    @Bindable var benchmark: BenchmarkModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                // A finished run's verdict comes first; the setup follows for the next run.
                if let summary = benchmark.stressSummary, !benchmark.stressRunning {
                    StressSummaryCard(summary: summary, plan: benchmark.stressRunPlan ?? benchmark.stressPlan,
                                      record: benchmark.stressHistory.first)
                }
                if benchmark.stressRunning || !benchmark.stressSamples.isEmpty {
                    StressLiveTiles(benchmark: benchmark, monitoringPaused: model.paused) { model.paused = false }
                    StressCharts(samples: benchmark.stressSamples, plan: benchmark.stressRunPlan ?? benchmark.stressPlan)
                }
                if !benchmark.stressRunning {
                    StressSetupCard(benchmark: benchmark, memoryPressureLevel: model.system?.memoryPressureLevel)
                    // The run on show in Sonuç is not listed again.
                    let earlier = Array(benchmark.stressHistory.dropFirst(benchmark.stressSummary == nil ? 0 : 1))
                    if !earlier.isEmpty || benchmark.stressHistoryProblem != nil {
                        StressHistoryCard(records: earlier, problem: benchmark.stressHistoryProblem)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct StressSetupCard: View {
    @Bindable var benchmark: BenchmarkModel

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Yük", icon: "flame")
            Toggle(isOn: $benchmark.stressPlan.cpu) {
                workload("İşlemci", detail: "Tüm çekirdeklerde tam yük", symbol: BenchmarkCategory.cpu.symbol, tint: BenchmarkCategory.cpu.tint)
            }
            .pocketSwitchRow()
            Toggle(isOn: $benchmark.stressPlan.gpu) {
                workload("GPU", detail: "Sürekli FP32 hesaplama (Metal)", symbol: BenchmarkCategory.gpu.symbol, tint: BenchmarkCategory.gpu.tint)
            }
            .pocketSwitchRow()
            Toggle(isOn: $benchmark.stressPlan.memory) {
                workload("Bellek", detail: "Desen yazıp geri okur",
                         symbol: BenchmarkCategory.memory.symbol, tint: BenchmarkCategory.memory.tint)
            }
            .pocketSwitchRow()
            if benchmark.stressPlan.memory {
                optionRow("Bellek miktarı") {
                    Picker("Bellek miktarı", selection: $benchmark.stressPlan.memoryBytes) {
                        ForEach(memoryChoices, id: \.self) { bytes in Text(pocketBytes(UInt64(bytes))).tag(bytes) }
                    }
                }
                if !StressAnalysis.memoryWorkloadAllowed(pressureLevel: memoryPressureLevel) {
                    HStack {
                        CompactNotice(summary: String(localized: "Bellek baskısı var; bellek yükü başlamaz"),
                                      detail: String(localized: "macOS şu an bellek baskısı altında; bellek yükü bu durumda takas (swap) kullanımına yol açacağı için başlamaz. Önce bazı uygulamaları kapat ya da bellek yükünü kapat."),
                                      tone: .warning)
                        Button("Belleği Kapat") { benchmark.stressPlan.memory = false }
                    }
                }
            }
            Divider()
            optionRow("Süre") {
                Picker("Süre", selection: $benchmark.stressPlan.durationSeconds) {
                    ForEach(StressTestPlan.durationChoices, id: \.self) { seconds in
                        Text(BenchmarkFormat.spokenDuration(seconds)).tag(seconds)
                    }
                }
            }
            CompactNotice(summary: String(localized: "Tehlikede kendiliğinden durur"),
                          detail: String(localized: "Mac kritik ısıya ulaşırsa, bellek baskısı başlarsa veya pil yüzde 10’un altına inerse test kendiliğinden durur. Bellek kontrolü yalnızca ayrılan bölümü sınar; tam bir bellek testi (memtest) yerine geçmez."))
        }
        .frame(maxWidth: 720, alignment: .leading)
        .pocketCard()
    }

    let memoryPressureLevel: Int?

    private func optionRow<Control: View>(_ title: LocalizedStringKey, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(title)
            Spacer()
            control().labelsHidden().fixedSize()
        }
    }

    /// The default (a quarter of RAM) plus the fixed choices that fit, so the stored value is always offered.
    private var memoryChoices: [Int] {
        Array(Set(StressTestPlan.memoryChoices() + [benchmark.stressPlan.memoryBytes])).sorted()
    }

    private func workload(_ title: LocalizedStringKey, detail: LocalizedStringKey, symbol: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: PocketSpacing.s) {
            PocketIconTile(symbol: symbol, tint: tint, size: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct StressLiveTiles: View {
    let benchmark: BenchmarkModel
    let monitoringPaused: Bool
    /// Resumes MacPocket's monitoring; this page hides the toolbar's pause button.
    let resumeMonitoring: () -> Void
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        let samples = benchmark.stressSamples
        let last = samples.last
        let plan = benchmark.stressRunPlan ?? benchmark.stressPlan
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            if benchmark.stressRunning {
                StressRunHero(benchmark: benchmark).transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
            if monitoringPaused {
                HStack {
                    CompactNotice(summary: String(localized: "İzleme duraklatıldı; sensörler gösterilmiyor"),
                                  detail: String(localized: "Canlı izleme duraklatıldığı için sıcaklık, fan ve güç gösterilmiyor."))
                    Button("Sürdür", action: resumeMonitoring)
                }
            }
            PocketEqualHeightGrid(minimumWidth: 170, spacing: PocketSpacing.m) {
                if plan.cpu {
                    tile("İşlemci", value: percentOfPeak(samples.compactMap(\.workload.cpuRate)), detail: String(localized: "en yüksek hıza göre"),
                         symbol: BenchmarkCategory.cpu.symbol, tint: BenchmarkCategory.cpu.tint, history: samples.compactMap(\.workload.cpuRate))
                }
                if plan.gpu {
                    tile("GPU", value: last?.workload.gpuTeraflops.map { "\(BenchmarkFormat.number($0, unit: .teraflops)) TFLOPS" } ?? "—",
                         detail: "FP32", symbol: BenchmarkCategory.gpu.symbol, tint: BenchmarkCategory.gpu.tint,
                         history: samples.compactMap(\.workload.gpuTeraflops))
                }
                if plan.memory {
                    let errors = last?.workload.memoryErrors ?? 0
                    tile("Bellek", value: last?.workload.memoryGigabytesPerSecond.map { "\(BenchmarkFormat.number($0, unit: .gigabytesPerSecond)) GB/s" } ?? "—",
                         detail: errors == 0 ? String(localized: "Hata yok") : String(localized: "\(errors) hatalı okuma"), symbol: BenchmarkCategory.memory.symbol,
                         tint: errors == 0 ? BenchmarkCategory.memory.tint : .red, history: samples.compactMap(\.workload.memoryGigabytesPerSecond))
                }
                tile("En sıcak sensör", value: last?.hottestCelsius.map { "\(MenuBarFormatter.number($0, fractionDigits: 0)) °C" } ?? "—",
                     detail: [peakTemperature(samples), last.flatMap(\.thermalState).map { String(localized: "Isı: \(BenchmarkFormat.thermal($0))") }]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                     symbol: "thermometer.medium", tint: .orange, history: samples.compactMap(\.hottestCelsius))
                tile("Fan", value: last?.fanRPM.map { "\(MenuBarFormatter.number($0, fractionDigits: 0)) RPM" } ?? "—",
                     detail: last?.fanRPM == nil ? String(localized: "Fan okunamadı") : String(localized: "en hızlı fan"), symbol: "fan", tint: PocketTheme.accent,
                     history: samples.compactMap(\.fanRPM))
                tile("Sistem gücü", value: last?.powerWatts.map { "\(MenuBarFormatter.number($0, fractionDigits: 1)) W" } ?? "—",
                     detail: String(localized: "tüm sistem"),
                     symbol: "bolt.fill", tint: PocketTheme.power, history: samples.compactMap(\.powerWatts))
            }
        }
    }

    private func percentOfPeak(_ rates: [Double]) -> String {
        guard let last = rates.last, let peak = rates.max(), peak > 0 else { return "—" }
        return pocketPercent(last / peak * 100)
    }

    private func peakTemperature(_ samples: [StressLiveSample]) -> String {
        guard let peak = samples.compactMap(\.hottestCelsius).max() else { return "" }
        return String(localized: "en yüksek \(MenuBarFormatter.number(peak, fractionDigits: 0)) °C")
    }

    private func tile(_ title: LocalizedStringKey, value: String, detail: String, symbol: String, tint: Color, history: [Double]) -> some View {
        PocketMetricTile(title: title, value: "\(value)", detail: "\(detail)", icon: symbol, color: tint,
                         history: Array(history.suffix(120)), historyCeiling: nil)
            .frame(maxHeight: .infinity)
            // The reading with its unit goes in the label: a bare title is all some accessibility clients show.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(Text(title)): \(value)"))
            .accessibilityValue(Text(detail))
    }
}

private struct StressCharts: View {
    let samples: [StressLiveSample]
    let plan: StressTestPlan

    private struct Point: Identifiable {
        let id: Int
        let elapsed: Double
        let percent: Double
        let series: String
    }

    /// Points per line. An hour-long run has 3,600 seconds per series; redrawing all of them every second
    /// costs the main thread more each minute, while the stress threads want every core.
    static let maximumPoints = 600

    /// Every n-th sample plus the last, at most `maximumPoints`.
    private var plotted: [StressLiveSample] {
        let step = max(1, (samples.count + Self.maximumPoints - 1) / Self.maximumPoints)
        guard step > 1, let last = samples.last else { return samples }
        var thinned = stride(from: 0, to: samples.count, by: step).map { samples[$0] }
        if thinned.last?.id != last.id { thinned.append(last) }
        return thinned
    }

    /// Each workload as a share of its own best second, so CPU, GPU and memory share one axis.
    private var performance: [Point] {
        let samples = plotted
        var seriesIndex = 0
        func series(_ name: String, _ values: [(Double, Double)]) -> [Point] {
            seriesIndex += 1
            guard let peak = values.map(\.1).max(), peak > 0 else { return [] }
            let base = seriesIndex * 1_000_000
            return values.enumerated().map { index, value in
                Point(id: base + index, elapsed: value.0, percent: value.1 / peak * 100, series: name)
            }
        }
        var points: [Point] = []
        if plan.cpu { points += series(BenchmarkCategory.cpu.title, samples.compactMap { s in s.workload.cpuRate.map { (s.workload.elapsed, $0) } }) }
        if plan.gpu { points += series(BenchmarkCategory.gpu.title, samples.compactMap { s in s.workload.gpuTeraflops.map { (s.workload.elapsed, $0) } }) }
        if plan.memory {
            points += series(BenchmarkCategory.memory.title, samples.compactMap { s in s.workload.memoryGigabytesPerSecond.map { (s.workload.elapsed, $0) } })
        }
        return points
    }

    var body: some View {
        PocketEqualHeightGrid(minimumWidth: 420, spacing: PocketSpacing.l) {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                HStack(spacing: PocketSpacing.xs) {
                    PocketSectionHeader("Performans", icon: "chart.xyaxis.line")
                    InfoButton(text: String(localized: "Her yükün en iyi saniyesine göre yüzdesi; düşüş ısıl kısmayı gösterir."))
                }
                Chart(performance) { point in
                    LineMark(x: .value("Süre", point.elapsed), y: .value("Yüzde", point.percent))
                        .foregroundStyle(by: .value("Yük", point.series))
                        .interpolationMethod(.monotone)
                }
                .chartForegroundStyleScale(domain: seriesDomain, range: seriesColors)
                .chartYScale(domain: 0...105)
                .chartXAxisLabel("saniye")
                .frame(height: 200)
                .accessibilityLabel(Text("Zamana göre performans grafiği"))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .pocketCard()
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                HStack(spacing: PocketSpacing.xs) {
                    PocketSectionHeader("Sıcaklık ve güç", icon: "thermometer.medium")
                    InfoButton(text: String(localized: "En sıcak sensör (°C) ve sistemin çektiği güç (W)."))
                }
                let samples = plotted
                Chart {
                    ForEach(samples.filter { $0.hottestCelsius != nil }) { sample in
                        LineMark(x: .value("Süre", sample.workload.elapsed), y: .value("Değer", sample.hottestCelsius ?? 0))
                            .foregroundStyle(by: .value("Ölçüm", String(localized: "Sıcaklık °C")))
                    }
                    ForEach(samples.filter { $0.powerWatts != nil }) { sample in
                        LineMark(x: .value("Süre", sample.workload.elapsed), y: .value("Değer", sample.powerWatts ?? 0))
                            .foregroundStyle(by: .value("Ölçüm", String(localized: "Güç W")))
                    }
                }
                .chartForegroundStyleScale(domain: [String(localized: "Sıcaklık °C"), String(localized: "Güç W")], range: [Color.red, PocketTheme.power])
                .chartXAxisLabel("saniye")
                .chartYAxisLabel("°C / W")
                .frame(height: 200)
                .accessibilityLabel(Text("Zamana göre sıcaklık ve güç grafiği"))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .pocketCard()
        }
    }

    /// Only the workloads this run used, so the legend doesn't list idle ones.
    private var workloads: [BenchmarkCategory] {
        [(plan.cpu, BenchmarkCategory.cpu), (plan.gpu, .gpu), (plan.memory, .memory)].filter(\.0).map(\.1)
    }

    private var seriesDomain: [String] { workloads.map(\.title) }
    private var seriesColors: [Color] { workloads.map(\.tint) }
}

@MainActor private func copyStressReport(_ record: StressRecord) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(BenchmarkFormat.stressReport(record), forType: .string)
}

/// Earlier runs, newest first, each with its one-line outcome and a copy button.
private struct StressHistoryCard: View {
    let records: [StressRecord]
    let problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Önceki stres testleri", icon: "clock.arrow.circlepath")
            if let problem { PocketMessage(problem, tone: .warning) }
            ForEach(records) { record in
                HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.m) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(pocketLocale)))
                        Text(BenchmarkFormat.stressNotice(record)).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { copyStressReport(record) } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless)
                        .help("Özeti Kopyala")
                        .accessibilityLabel("Özeti Kopyala")
                }
                .accessibilityElement(children: .contain)
                if record.id != records.last?.id { Divider() }
            }
        }
        .frame(maxWidth: 720, alignment: .leading)
        .pocketCard()
    }
}

private struct StressSummaryCard: View {
    let summary: StressSummary
    let plan: StressTestPlan
    let record: StressRecord?

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(spacing: PocketSpacing.xs) {
                PocketSectionHeader("Sonuç", icon: "checkmark.seal")
                InfoButton(text: String(localized: "Kararlılık: en yavaş 10 saniyelik dilimin en hızlıya oranı (3DMark stres testleriyle aynı yaklaşım). Yüzde 95 ve üstü kısma olmadığını gösterir."))
                Spacer()
                if let record {
                    Button { copyStressReport(record) } label: { Label("Özeti Kopyala", systemImage: "doc.on.doc") }
                        .controlSize(.small)
                }
            }
            reason
            if plan.cpu { stabilityRow(BenchmarkCategory.cpu, summary.cpuStability) }
            if plan.gpu { stabilityRow(BenchmarkCategory.gpu, summary.gpuStability) }
            if plan.memory {
                stabilityRow(BenchmarkCategory.memory, summary.memoryStability)
                if summary.memoryErrors > 0 {
                    CompactNotice(summary: String(localized: "\(summary.memoryErrors) hatalı okuma"),
                                  detail: String(localized: "Bellek kontrolünde \(summary.memoryErrors) hatalı okuma bulundu. Testi tekrarla; sürerse Apple Diagnostics ile donanımı denetlet."),
                                  tone: .critical)
                } else if !summary.samples.isEmpty {
                    Label("Bellek kontrolünde hatalı okuma bulunmadı.", systemImage: "checkmark.circle").foregroundStyle(PocketTone.success.readableTextColor)
                }
            }
        }
        .frame(maxWidth: 720, alignment: .leading)
        .pocketCard()
    }

    @ViewBuilder private var reason: some View {
        let duration = BenchmarkFormat.spokenDuration(summary.samples.last?.elapsed ?? 0)
        switch summary.reason {
        case .completed: CompactNotice(summary: String(localized: "Tamamlandı · \(duration)"), tone: .success)
        case .stoppedByUser: CompactNotice(summary: String(localized: "\(duration) sonra durduruldu"))
        case .thermalCritical:
            CompactNotice(summary: String(localized: "Kritik ısı: \(duration) sonra durdu"),
                          detail: String(localized: "Mac kritik ısıya ulaştığı için test \(duration) sonra durduruldu."), tone: .warning)
        case .memoryPressure:
            CompactNotice(summary: String(localized: "Bellek baskısı: \(duration) sonra durdu"),
                          detail: String(localized: "Bellek baskısı başladığı için test \(duration) sonra durduruldu. Daha az bellek seç veya uygulamaları kapat."), tone: .warning)
        case .lowBattery:
            CompactNotice(summary: String(localized: "Pil azaldı: \(duration) sonra durdu"),
                          detail: String(localized: "Pil yüzde 10’un altına indiği için test \(duration) sonra durduruldu."), tone: .warning)
        case .memoryPressureAtStart:
            CompactNotice(summary: String(localized: "Bellek baskısı nedeniyle başlamadı"),
                          detail: String(localized: "macOS zaten bellek baskısı altında olduğu için test başlatılmadı: bellek yükü takas (swap) kullanımına yol açardı. Bazı uygulamaları kapat ya da bellek yükünü kapatıp yalnızca işlemci ve GPU’yu dene."), tone: .warning)
        case let .failed(message):
            CompactNotice(summary: String(localized: "Test başlatılamadı"), detail: message, tone: .warning)
        }
    }

    private func stabilityRow(_ category: BenchmarkCategory, _ stability: Double?) -> some View {
        HStack(spacing: PocketSpacing.m) {
            PocketIconTile(symbol: category.symbol, tint: category.tint, size: 24).accessibilityHidden(true)
            Text(category.title)
            Spacer()
            if let stability {
                Text(pocketPercent(stability * 100, decimals: true)).monospacedDigit().font(.body.weight(.semibold))
                PocketStatusBadge(text: verdict(stability), tone: stability >= 0.95 ? .success : stability >= 0.85 ? .warning : .critical)
            } else {
                Text("Kararlılık için en az \(BenchmarkFormat.spokenDuration(Double(StressAnalysis.minimumSeconds)))").font(.callout).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func verdict(_ stability: Double) -> String {
        stability >= 0.95 ? String(localized: "Kararlı") : stability >= 0.85 ? String(localized: "Hafif yavaşlama") : String(localized: "Belirgin yavaşlama")
    }
}

// MARK: - History

struct BenchmarkHistorySection: View {
    @Bindable var benchmark: BenchmarkModel
    @State private var selection: BenchmarkResult.ID?
    @State private var confirmClear = false
    /// The row "Sil" was asked for, captured then so the dialog deletes that one even if the selection moves.
    @State private var pendingRemoval: BenchmarkResult?

    var body: some View {
        // Scoring walks every measurement; once per result per render, shared by the table cells and the trend.
        let scores = Dictionary(benchmark.history.map { ($0.id, BenchmarkScoring.scores(for: $0)) }, uniquingKeysWith: { first, _ in first })
        let trendPoints = trendPoints(scores)
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            if benchmark.isLoadingHistory, benchmark.history.isEmpty {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
            } else if benchmark.history.isEmpty {
                PocketMessage("Henüz kayıtlı sonuç yok. Her benchmark bu Mac’te saklanır; burada karşılaştırabilir, dışa aktarabilir veya silebilirsin.",
                              tone: .neutral)
            } else {
                if trendPoints.count >= 2 { trend(trendPoints) }
                toolbar
                table(scores)
            }
        }
        .confirmationDialog("Tüm benchmark geçmişi silinsin mi?", isPresented: $confirmClear) {
            Button("Tümünü Sil", role: .destructive) { benchmark.clearHistory() }
        } message: {
            Text("Bu işlem geri alınamaz.")
        }
    }

    private var selected: BenchmarkResult? { benchmark.history.first { $0.id == selection } }

    private var toolbar: some View {
        HStack(spacing: PocketSpacing.s) {
            Button { if let selected { benchmark.show(selected) } } label: { Label("Göster", systemImage: "eye") }
                .disabled(selected == nil)
            Button {
                if let selected { benchmark.baselineID = selected.id; benchmark.section = .benchmark }
            } label: { Label("Karşılaştırmada Kullan", systemImage: "arrow.left.arrow.right") }
                .disabled(selected == nil)
            Button { if let selected { BenchmarkExport.save(selected) } } label: { Label("JSON Olarak Kaydet…", systemImage: "square.and.arrow.down") }
                .disabled(selected == nil)
            Button(role: .destructive) { pendingRemoval = selected } label: { Label("Sil", systemImage: "trash") }
                .disabled(selected == nil)
            Spacer()
            Button(role: .destructive) { confirmClear = true } label: { Label("Tümünü Sil", systemImage: "trash.slash") }
        }
        .controlSize(.small)
    }

    private func table(_ scores: [BenchmarkResult.ID: BenchmarkScores]) -> some View {
        Table(benchmark.history, selection: $selection) {
            TableColumn("Tarih") { result in
                VStack(alignment: .leading, spacing: 0) {
                    Text(result.date.formatted(date: .abbreviated, time: .shortened))
                    Text(result.device.chip).font(.caption).foregroundStyle(.secondary)
                }
            }
            .width(min: 150, ideal: 180)
            TableColumn("MacPocket Puanı") { result in
                Text(BenchmarkFormat.score(scores[result.id]?.overall)).monospacedDigit().fontWeight(.semibold)
            }
            .width(min: 90, ideal: 110)
            TableColumn("Tek Çekirdek") { scoreCell(scores[$0.id], .cpuSingle) }.width(min: 70, ideal: 90)
            TableColumn("Çok Çekirdek") { scoreCell(scores[$0.id], .cpuMulti) }.width(min: 70, ideal: 90)
            TableColumn("GPU") { scoreCell(scores[$0.id], .gpu) }.width(min: 60, ideal: 80)
            TableColumn("Bellek") { scoreCell(scores[$0.id], .memory) }.width(min: 60, ideal: 80)
            TableColumn("Disk") { result in
                VStack(alignment: .leading, spacing: 0) {
                    Text(BenchmarkFormat.score(scores[result.id]?.groups[.disk])).monospacedDigit()
                    if let target = result.diskTarget {
                        let others = result.additionalDisks?.count ?? 0
                        Text(others > 0 ? String(localized: "\(target.volumeName) +\(others) disk") : target.volumeName)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .width(min: 70, ideal: 110)
            TableColumn("Koşullar") { result in
                if result.conditions.mayLowerResults {
                    Label("Sonuçları düşürmüş olabilir", systemImage: "exclamationmark.triangle").foregroundStyle(PocketTone.warning.readableTextColor)
                        .labelStyle(.iconOnly)
                        .help("Pil, Düşük Güç Modu, ısınma veya bellek baskısı sırasında ölçüldü")
                } else {
                    Image(systemName: "checkmark.circle").foregroundStyle(.secondary).accessibilityLabel("Normal")
                }
            }
            .width(min: 60, ideal: 70)
        }
        // On the table, apart from "Tümünü Sil"'s dialog on the section, so each dialog has its own view.
        .confirmationDialog("Bu sonuç silinsin mi?", isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
                            presenting: pendingRemoval) { result in
            Button("Sil", role: .destructive) { benchmark.remove(result) }
        } message: { result in
            Text("\(result.date.formatted(date: .abbreviated, time: .shortened)) tarihli sonuç geçmişten silinir. Bu işlem geri alınamaz.")
        }
        .contextMenu(forSelectionType: BenchmarkResult.ID.self) { ids in
            if let id = ids.first, let result = benchmark.history.first(where: { $0.id == id }) {
                Button("Göster") { benchmark.show(result) }
                Button("Karşılaştırmada Kullan") { benchmark.baselineID = result.id; benchmark.section = .benchmark }
                Button("Özeti Kopyala") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(BenchmarkFormat.summary(result), forType: .string)
                }
                Button("JSON Olarak Kaydet…") { BenchmarkExport.save(result) }
                Divider()
                Button("Sil", role: .destructive) { pendingRemoval = result }
            }
        } primaryAction: { ids in
            if let id = ids.first, let result = benchmark.history.first(where: { $0.id == id }) { benchmark.show(result) }
        }
        .frame(minHeight: 260)
    }

    private func scoreCell(_ scores: BenchmarkScores?, _ group: BenchmarkScoreGroup) -> some View {
        Text(BenchmarkFormat.score(scores?.groups[group])).monospacedDigit()
    }

    private struct TrendPoint: Identifiable {
        let id: BenchmarkResult.ID
        let date: Date
        let score: Int
    }

    /// Overall scores, oldest first, of the runs made with the newest run's test version: a score from another
    /// version of the tests isn't comparable.
    private func trendPoints(_ scores: [BenchmarkResult.ID: BenchmarkScores]) -> [TrendPoint] {
        guard let version = benchmark.history.first?.suiteVersion else { return [] }
        return benchmark.history.reversed().filter { $0.suiteVersion == version }.compactMap { result in
            scores[result.id]?.overall.map { TrendPoint(id: result.id, date: result.date, score: $0) }
        }
    }

    private func trend(_ points: [TrendPoint]) -> some View {
        let values = points.map(\.score)
        let low = Double(values.min() ?? 0), high = Double(values.max() ?? 0)
        // Fitted to the data: from zero, 859 against 996 draws a flat line. The padding keeps points off the edges.
        let padding = max(25, (high - low) * 0.2)
        let dates = points.map(\.date)
        let first = dates.min() ?? .now, last = dates.max() ?? .now
        let span = last.timeIntervalSince(first)
        // Ticks a day apart are labelled by date alone; within one day by time too, so no two labels read the same.
        let dayTicks = span >= 86_400 && span <= 14 * 86_400
        let crossesYears = Calendar.current.component(.year, from: first) != Calendar.current.component(.year, from: last)
        let labelFormat: Date.FormatStyle = span < 86_400 ? .dateTime.day().month(.abbreviated).hour().minute()
            : crossesYears ? .dateTime.day().month(.abbreviated).year() : .dateTime.day().month(.abbreviated)
        return VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("MacPocket Puanı zamanla", icon: "chart.line.uptrend.xyaxis")
            Chart(points) { point in
                LineMark(x: .value("Tarih", point.date), y: .value("Puan", point.score))
                    .foregroundStyle(PocketPage.benchmark.tint)
                PointMark(x: .value("Tarih", point.date), y: .value("Puan", point.score))
                    .foregroundStyle(PocketPage.benchmark.tint)
            }
            .chartYScale(domain: max(0, low - padding)...(high + padding))
            // Day ticks start at the first run's midnight, so its day gets a label too.
            .chartXScale(domain: dayTicks ? Calendar.current.startOfDay(for: first)...last : first...last)
            .chartXAxis {
                AxisMarks(values: dayTicks ? .stride(by: .day) : .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: labelFormat)
                }
            }
            .frame(height: 140)
            .accessibilityLabel(Text("MacPocket Puanının zamana göre grafiği"))
        }
        .pocketCard()
    }
}
