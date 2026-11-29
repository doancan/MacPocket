import MacPocketBenchmark
import AppKit
import MacPocketCore
import SwiftUI
import UniformTypeIdentifiers

/// Performans Testi: benchmarks in standard units with MacPocket's score on top, a stress test, and
/// history.
struct BenchmarkView: View {
    let model: PocketModel
    @Bindable private var benchmark = BenchmarkModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "\(PocketPage.benchmark.localizedTitle)",
                              subtitle: "İşlemci, GPU, bellek ve disk ölçümü; uzun süreli yük testi.",
                              icon: PocketPage.benchmark.icon) {
                accessory
            } summary: {
                messages
            }
            .pocketPageSections([GlassTab(id: BenchmarkModel.Section.benchmark, title: "Testler", symbol: "gauge.with.dots.needle.67percent"),
                                 GlassTab(id: BenchmarkModel.Section.stress, title: "Stres Testi", symbol: "flame"),
                                 GlassTab(id: BenchmarkModel.Section.history, title: "Geçmiş", symbol: "clock.arrow.circlepath")],
                                selection: $benchmark.section, label: "Bölüm")
            switch benchmark.section {
            case .benchmark: BenchmarkSection(model: model, benchmark: benchmark)
            case .stress: StressTestSection(model: model, benchmark: benchmark)
            case .history: BenchmarkHistorySection(benchmark: benchmark)
            }
        }
        .pocketPage()
        .onAppear { benchmark.appear() }
        // A drive plugged in or pulled out while the page is open shows up (or goes) at once.
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in benchmark.refreshVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in benchmark.refreshVolumes() }
    }

    @ViewBuilder private var accessory: some View {
        switch benchmark.section {
        case .benchmark:
            if benchmark.isRunning {
                Button(role: .cancel) { benchmark.stopBenchmark() } label: {
                    Label(benchmark.isStopping ? "Durduruluyor…" : "Durdur", systemImage: "stop.fill")
                }
                .disabled(benchmark.isStopping)
            } else {
                Button { benchmark.startBenchmark(monitoring: model) } label: { Label("Testi Başlat", systemImage: "play.fill") }
                    .buttonStyle(.pocketPrimary)
                    .disabled(!benchmark.canStart)
                    .help(benchmark.stressRunning ? "Stres testi sürerken benchmark başlatılamaz." : "Seçili testleri başlat")
            }
        case .stress:
            if benchmark.stressRunning {
                Button(role: .cancel) { benchmark.stopStress() } label: {
                    Label(benchmark.stressStopping ? "Durduruluyor…" : "Durdur", systemImage: "stop.fill")
                }
                .disabled(benchmark.stressStopping)
            } else {
                Button { benchmark.startStress(monitoring: model) } label: { Label("Stres Testini Başlat", systemImage: "flame.fill") }
                    .buttonStyle(.pocketPrimary)
                    .disabled(benchmark.isRunning || !benchmark.stressPlan.hasWorkload
                              || (benchmark.stressPlan.memory && !StressAnalysis.memoryWorkloadAllowed(pressureLevel: model.system?.memoryPressureLevel)))
                    .help(benchmark.isRunning ? "Benchmark sürerken stres testi başlatılamaz." : "Seçili yükleri başlat")
            }
        case .history:
            EmptyView()
        }
    }

    @ViewBuilder private var messages: some View {
        if let error = benchmark.runError {
            CompactNotice(summary: String(localized: "Test tamamlanamadı"), detail: error, tone: .warning)
        } else if !benchmark.isRunning, !benchmark.categoryErrors.isEmpty {
            // The progress card that listed them is gone once the run ends; the saved result just lacks them.
            CompactNotice(summary: String(localized: "Bazı testler atlandı"),
                          detail: benchmark.categoryErrors.sorted { $0.key.rawValue < $1.key.rawValue }
                              .map { "\($0.key.title): \($0.value)" }.joined(separator: "\n"),
                          tone: .warning)
        }
        if benchmark.runWasStopped, !benchmark.isRunning {
            CompactNotice(summary: String(localized: "Test durduruldu; sonuç kaydedilmedi."))
        }
        if let error = benchmark.historyError {
            CompactNotice(summary: String(localized: "Geçmiş kaydedilemedi"), detail: error, tone: .warning)
        }
    }
}

// MARK: - Benchmark section

private struct BenchmarkSection: View {
    let model: PocketModel
    let benchmark: BenchmarkModel
    @State private var width: CGFloat = 1_000
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                // Results take the wide column, test choices or progress the narrow one, so the details sit
                // right under the score instead of below the taller side card.
                // The run hero spans the page: beside the side card its ring, animation and step chips would
                // be squeezed into a sliver at common window widths.
                if benchmark.isRunning { BenchmarkRunHero(benchmark: benchmark).transition(heroTransition) }
                if width >= 900 {
                    HStack(alignment: .top, spacing: PocketSpacing.l) {
                        VStack(alignment: .leading, spacing: PocketSpacing.l) {
                            BenchmarkScoreCard(benchmark: benchmark)
                            details
                        }
                        .frame(maxWidth: .infinity)
                        side.frame(width: 340)
                    }
                } else {
                    BenchmarkScoreCard(benchmark: benchmark)
                    side.frame(maxWidth: 560, alignment: .leading)
                    details
                }
                BenchmarkFootnote()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.smooth(duration: 0.45), value: benchmark.isRunning)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .scrollIndicators(.automatic)
    }

    private var heroTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)
    }

    @ViewBuilder private var details: some View {
        if let result = benchmark.liveResult ?? benchmark.displayedResult {
            BenchmarkDetailGrid(result: result, baseline: benchmark.liveResult == nil ? benchmark.baseline : nil)
        }
    }

    /// Test choices before a run, live progress during one.
    @ViewBuilder private var side: some View {
        if benchmark.isRunning {
            BenchmarkProgressCard(benchmark: benchmark)
        } else {
            BenchmarkSetupCard(benchmark: benchmark)
        }
    }
}

/// The headline: MacPocket score, the group scores against the reference, and how the run compares.
private struct BenchmarkScoreCard: View {
    let benchmark: BenchmarkModel

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            if let live = benchmark.liveResult {
                liveContent(live)
            } else if let result = benchmark.displayedResult {
                content(result)
            } else {
                empty
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("MacPocket Puanı", icon: "gauge.with.dots.needle.67percent")
            CompactNotice(summary: String(localized: "Henüz ölçüm yok"),
                          detail: String(localized: "Testleri seçip yukarıdaki “Testi Başlat”a bas. Sonuçlar standart birimlerle (MB/s, GB/s, TFLOPS, CoreMark) ve MacPocket Puanı olarak burada görünür. En doğru sonuç için Mac’i prize tak ve diğer uygulamaları kapat."))
        }
    }

    /// During a run: the groups measured so far, without comparison or actions.
    @ViewBuilder private func liveContent(_ result: BenchmarkResult) -> some View {
        let scores = BenchmarkScoring.scores(for: result)
        HStack(alignment: .firstTextBaseline) {
            PocketSectionHeader("MacPocket Puanı", icon: "gauge.with.dots.needle.67percent")
            Spacer()
            PocketStatusBadge(text: "Ölçülüyor", systemImage: "waveform", tone: .accent)
        }
        Text(BenchmarkFormat.score(scores.overall))
            .font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit()
            .foregroundStyle(PocketPage.benchmark.tint.opacity(scores.overall == nil ? 0.35 : 1))
        Text("Sonuçlar geldikçe görünür.").font(.callout).foregroundStyle(.secondary)
        VStack(spacing: PocketSpacing.s) {
            ForEach(BenchmarkScoreGroup.allCases) { group in
                if let value = scores.groups[group] { ScoreBar(group: group, score: value, change: nil) }
            }
        }
    }

    @ViewBuilder private func content(_ result: BenchmarkResult) -> some View {
        let scores = BenchmarkScoring.scores(for: result)
        let baselineScores = benchmark.baseline.map(BenchmarkScoring.scores(for:))
        HStack(alignment: .firstTextBaseline) {
            PocketSectionHeader("MacPocket Puanı", icon: "gauge.with.dots.needle.67percent")
            Spacer()
            actions(result)
        }
        HStack(alignment: .lastTextBaseline, spacing: PocketSpacing.m) {
            Text(BenchmarkFormat.score(scores.overall))
                .font(.system(size: 52, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(scores.overall == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(PocketPage.benchmark.tint))
                .accessibilityLabel(Text("MacPocket Puanı \(BenchmarkFormat.score(scores.overall))"))
            VStack(alignment: .leading, spacing: 2) {
                if let overall = scores.overall {
                    HStack(spacing: PocketSpacing.s) {
                        Text("Referans Mac’e göre %\(Int((Double(overall) / BenchmarkScoring.referenceScore * 100).rounded()))")
                            .font(.callout.weight(.medium))
                        if let change = change(scores.overall, baselineScores?.overall) { ChangeBadge(fraction: change) }
                    }
                } else {
                    Text("Genel puan için işlemci, GPU ve bellek testlerinin hepsi gerekir.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Text(result.date.formatted(date: .abbreviated, time: .shortened) + " · " + BenchmarkFormat.spokenDuration(result.durationSeconds))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        VStack(spacing: PocketSpacing.s) {
            ForEach(BenchmarkScoreGroup.allCases) { group in
                if let value = scores.groups[group] {
                    ScoreBar(group: group, score: value,
                             change: group == .disk && !sameScoredDisk(result, benchmark.baseline) ? nil : change(value, baselineScores?.groups[group]))
                }
            }
        }
        Divider()
        PocketFlowLayout(spacing: PocketSpacing.xs, lineSpacing: PocketSpacing.xs) {
            MiniBadge(text: result.device.chip, systemImage: "cpu", tint: BenchmarkCategory.cpu.tint)
            MiniBadge(text: "\(result.device.performanceCores)P + \(result.device.efficiencyCores)E", systemImage: "square.grid.2x2")
            if let cores = result.device.gpuCores {
                MiniBadge(text: String(localized: "\(cores) çekirdekli GPU"), systemImage: "square.stack.3d.up", tint: BenchmarkCategory.gpu.tint)
            }
            MiniBadge(text: pocketBytes(result.device.memoryBytes), systemImage: "memorychip", tint: BenchmarkCategory.memory.tint)
            MiniBadge(text: "macOS \(result.device.systemVersion)", systemImage: "apple.logo")
        }
        conditions(result)
        HStack(spacing: PocketSpacing.xs) {
            Text("1.000 = referans Mac").font(.caption).foregroundStyle(.secondary)
            InfoButton(text: String(localized: "Referans: \(BenchmarkScoring.referenceDevice). Çubuklardaki dikey çizgi bu Mac’i gösterir; 2.000 iki kat hızlı demektir. Disk puanı genel puana katılmaz, çünkü seçilen diske ve dosya boyutuna bağlıdır."))
            Spacer(minLength: PocketSpacing.s)
            baselinePicker(result)
        }
    }

    /// A disk score compares only with the same drive measured with the same file; another drive or file
    /// size would show a large "change" that says nothing about this drive.
    private func sameScoredDisk(_ result: BenchmarkResult, _ baseline: BenchmarkResult?) -> Bool {
        guard let target = result.diskTarget, let other = baseline?.diskTarget else { return false }
        return target.volumePath == other.volumePath && target.fileSizeBytes == other.fileSizeBytes
    }

    private func change(_ value: Int?, _ baseline: Int?) -> Double? {
        guard let value, let baseline, baseline > 0 else { return nil }
        return Double(value) / Double(baseline) - 1
    }

    @ViewBuilder private func conditions(_ result: BenchmarkResult) -> some View {
        let conditions = result.conditions
        if conditions.mayLowerResults || result.suiteVersion != BenchmarkSuite.version {
            PocketFlowLayout(spacing: PocketSpacing.xs, lineSpacing: PocketSpacing.xs) {
                if conditions.powerSource == .battery {
                    PocketStatusBadge(text: "Pilde ölçüldü", systemImage: "battery.50", tone: .warning)
                }
                if conditions.lowPowerMode {
                    PocketStatusBadge(text: "Düşük Güç Modu", systemImage: "leaf", tone: .warning)
                }
                if ["serious", "critical"].contains(conditions.thermalStateAtEnd) || ["serious", "critical"].contains(conditions.thermalStateAtStart) {
                    PocketStatusBadge(text: String(localized: "Isı: \(BenchmarkFormat.thermal(conditions.thermalStateAtEnd))"),
                                      systemImage: "thermometer.high", tone: .warning)
                }
                if conditions.underMemoryPressure {
                    PocketStatusBadge(text: "Bellek baskısı altında", systemImage: "memorychip", tone: .warning)
                        .help("macOS ölçüm sırasında belleği sıkıştırıyor veya takas kullanıyordu; sonuçlar, özellikle bellek, düşük çıkmış olabilir.")
                }
                if result.suiteVersion != BenchmarkSuite.version {
                    PocketStatusBadge(text: String(localized: "Eski test sürümü (v\(result.suiteVersion))"), systemImage: "clock", tone: .neutral)
                }
            }
        }
    }

    @ViewBuilder private func baselinePicker(_ result: BenchmarkResult) -> some View {
        let candidates = benchmark.history.filter { $0.id != result.id }
        if !candidates.isEmpty {
            Menu {
                Button("Önceki çalıştırma") { benchmark.baselineID = nil }
                Divider()
                ForEach(candidates.prefix(20)) { candidate in
                    Button(candidate.date.formatted(date: .abbreviated, time: .shortened) + " · "
                           + BenchmarkFormat.score(BenchmarkScoring.scores(for: candidate).overall)) {
                        benchmark.baselineID = candidate.id
                    }
                }
            } label: {
                Label(benchmark.baseline.map { String(localized: "Karşılaştır: \($0.date.formatted(date: .abbreviated, time: .shortened))") }
                      ?? String(localized: "Karşılaştır"), systemImage: "arrow.left.arrow.right")
            }
            .fixedSize()
            .help("Bu sonucu hangi ölçümle karşılaştıracağını seç")
        }
    }

    private func actions(_ result: BenchmarkResult) -> some View {
        Menu {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(BenchmarkFormat.summary(result), forType: .string)
            } label: { Label("Özeti Kopyala", systemImage: "doc.on.doc") }
            Button { BenchmarkExport.save(result) } label: { Label("JSON Olarak Kaydet…", systemImage: "square.and.arrow.down") }
        } label: {
            Label("Dışa Aktar", systemImage: "square.and.arrow.up")
        }
        .fixedSize()
        .controlSize(.small)
        .help("Sonuçları metin olarak kopyala veya cihaz ve koşul bilgisiyle JSON dosyasına kaydet")
    }
}

private struct ScoreBar: View {
    let group: BenchmarkScoreGroup
    let score: Int
    let change: Double?

    /// Bars are drawn on a 0…2000 scale: the reference sits in the middle.
    private var fraction: Double { min(1, Double(score) / 2 / BenchmarkScoring.referenceScore) }

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            PocketIconTile(symbol: group.symbol, tint: group.tint, size: 24).accessibilityHidden(true)
            Text(group.title).frame(width: 110, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(group.tint.opacity(0.12))
                    Capsule().fill(group.tint.gradient).frame(width: max(6, proxy.size.width * fraction))
                    Rectangle().fill(.secondary.opacity(0.5)).frame(width: 1).offset(x: proxy.size.width / 2)
                }
            }
            .frame(height: 10)
            Text(BenchmarkFormat.score(score)).monospacedDigit().font(.body.weight(.semibold)).frame(width: 64, alignment: .trailing)
            Group {
                if let change { ChangeBadge(fraction: change) } else { Color.clear.frame(height: 1) }
            }
            .frame(width: 64, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(group.title))
        .accessibilityValue(Text(change.map { "\(BenchmarkFormat.score(score)), \(BenchmarkFormat.change($0))" } ?? BenchmarkFormat.score(score)))
    }
}

/// "+4,2%" in green, "−3,0%" in orange; changes under 1 % are noise and shown neutral.
struct ChangeBadge: View {
    let fraction: Double

    var body: some View {
        let tone: PocketTone = abs(fraction) < 0.01 ? .neutral : fraction > 0 ? .success : .warning
        Text(BenchmarkFormat.change(fraction))
            .font(.caption.weight(.semibold)).monospacedDigit()
            .foregroundStyle(tone.color)
            .help("Karşılaştırılan ölçüme göre değişim")
    }
}

// MARK: Setup

private struct BenchmarkSetupCard: View {
    @Bindable var benchmark: BenchmarkModel

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Testler", icon: "checklist")
            ForEach(BenchmarkCategory.allCases) { category in
                Toggle(isOn: Binding(get: { benchmark.selectedCategories.contains(category) }, set: { selected in
                    if selected { benchmark.selectedCategories.insert(category) } else { benchmark.selectedCategories.remove(category) }
                })) {
                    HStack(spacing: PocketSpacing.s) {
                        PocketIconTile(symbol: category.symbol, tint: category.tint, size: 22).accessibilityHidden(true)
                        Text(category.title)
                        InfoButton(text: category.detail)
                    }
                }
                .pocketSwitchRow()
            }
            if benchmark.selectedCategories.contains(.disk) { diskOptions }
            Divider()
            HStack(spacing: PocketSpacing.xs) {
                Label(String(localized: "Yaklaşık \(BenchmarkFormat.spokenDuration(benchmark.estimatedSeconds, estimate: true)) sürer"), systemImage: "timer")
                    .font(.callout).foregroundStyle(.secondary)
                InfoButton(text: String(localized: "Test sırasında MacPocket’in canlı izlemesi duraklar. Diğer uygulamaları kapatmak sonuçları daha tutarlı yapar."))
            }
        }
        .pocketCard()
    }

    @ViewBuilder private var diskOptions: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            if benchmark.volumes.isEmpty {
                PocketProgressRow(message: "Birimler okunuyor…")
            } else {
                Text("Diskler").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(benchmark.volumes) { volume in volumeRow(volume) }
            }
            Picker("Test dosyası", selection: $benchmark.diskFileSize) {
                ForEach(DiskBenchmark.fileSizeChoices, id: \.self) { size in
                    // Only the default size is scored; saying so here beats finding "Puansız" afterwards.
                    Text(size == DiskBenchmark.defaultFileSize ? String(localized: "\(BenchmarkFormat.binarySize(size)) (puanlı)")
                                                               : BenchmarkFormat.binarySize(size)).tag(size)
                }
            }
            if let first = benchmark.selectedVolumes.first {
                let disk = DiskBenchmark(volume: first, fileSizeBytes: benchmark.diskFileSize)
                HStack(spacing: PocketSpacing.xs) {
                    Text("Disk başına en fazla \(BenchmarkFormat.binarySize(disk.maximumBytesWritten)) yazar").font(.caption).foregroundStyle(.secondary)
                    InfoButton(text: String(localized: "Her disk için en fazla \(BenchmarkFormat.binarySize(disk.maximumBytesWritten)) yazılır; test dosyası bitince silinir. Puana ilk seçili disk girer. Harici diskte macOS ilk seferde erişim izni sorar."))
                }
            }
        }
        .padding(.leading, 32)
    }

    private func volumeRow(_ volume: DiskBenchmarkVolume) -> some View {
        let selected = Binding(get: { benchmark.diskVolumePaths.contains(volume.path) }, set: { on in
            if on { benchmark.diskVolumePaths.insert(volume.path) } else { benchmark.diskVolumePaths.remove(volume.path) }
        })
        let disk = DiskBenchmark(volume: volume, fileSizeBytes: benchmark.diskFileSize)
        let fits = volume.availableBytes >= disk.requiredFreeBytes
        return VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            Toggle(isOn: selected) {
                HStack(spacing: PocketSpacing.xs) {
                    Text(volume.name).lineLimit(1)
                    Text("· \(pocketDiskBytes(volume.availableBytes)) boş").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .toggleStyle(.checkbox)
            .disabled(!fits && !selected.wrappedValue)
            if let connection = volume.connection {
                DiskConnectionSummary(connection: connection).padding(.leading, 20)
            }
            if !fits {
                Label("Yer yetersiz", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                    .help(String(localized: "En az \(pocketDiskBytes(disk.requiredFreeBytes)) boş alan gerekir."))
                    .padding(.leading, 20)
            }
        }
    }
}

// MARK: Progress

private struct BenchmarkProgressCard: View {
    let benchmark: BenchmarkModel

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            // The run hero above carries the overall progress and clock; this card lists the tests.
            PocketSectionHeader(benchmark.isStopping ? "Durduruluyor" : "Testler", icon: "checklist")
            if let start = benchmark.runStartedAt {
                TimelineView(.periodic(from: start, by: 5)) { context in
                    let elapsed = context.date.timeIntervalSince(start), estimate = benchmark.estimatedSeconds
                    if elapsed > estimate * 1.5 {
                        HStack(spacing: PocketSpacing.xs) {
                            Text("Beklenenden uzun sürüyor").font(.caption).foregroundStyle(.secondary)
                            InfoButton(text: String(localized: "Yavaş bir disk ölçülüyor ya da macOS bir izin bekliyor olabilir."))
                        }
                    } else {
                        Text("Kalan yaklaşık \(BenchmarkFormat.spokenDuration(max(5, estimate - elapsed), estimate: true))")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            if let since = benchmark.diskAwaitingSince {
                TimelineView(.periodic(from: since, by: 1)) { context in
                    if context.date.timeIntervalSince(since) > 3 {
                        CompactNotice(summary: String(localized: "macOS izin istiyor olabilir"),
                                      detail: String(localized: "macOS bu diske erişim izni istiyorsa açılan pencerede “İzin Ver”i seç; test yanıt verene kadar bekler."))
                    }
                }
            }
            if let preparation = benchmark.diskPreparation {
                ProgressView(value: preparation) { Text("Disk test dosyası hazırlanıyor").font(.caption) }
                    .tint(BenchmarkCategory.disk.tint)
            }
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                ForEach(BenchmarkCategory.allCases.filter { category in benchmark.plannedTests.contains { $0.category == category } }) { category in
                    Text(category == .disk ? benchmark.currentDisk.map { "\(category.title) · \($0)" } ?? category.title : category.title)
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if let error = benchmark.categoryErrors[category] {
                        HStack(spacing: PocketSpacing.xs) {
                            Label("Atlandı", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                            InfoButton(text: error)
                        }
                    }
                    ForEach(benchmark.plannedTests.filter { $0.category == category }) { test in
                        ProgressRow(test: test, status: benchmark.testStatus[test] ?? .waiting)
                    }
                }
            }
            if benchmark.isStopping, benchmark.plannedTests.contains(where: { $0 == .coreMarkSingle || $0 == .coreMarkMulti }) {
                HStack(spacing: PocketSpacing.xs) {
                    Text("CoreMark bitince durur").font(.caption).foregroundStyle(.secondary)
                    InfoButton(text: String(localized: "Çalışan bir CoreMark ölçümü yarıda kesilemez; bitince test durur."))
                }
            }
        }
        .pocketCard()
    }
}

private struct ProgressRow: View {
    let test: BenchmarkTestID
    let status: BenchmarkModel.TestStatus

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            Group {
                switch status {
                case .waiting: Image(systemName: "circle").foregroundStyle(.tertiary)
                case .running: ProgressView().controlSize(.mini)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(PocketTone.success.color)
                case .skipped: Image(systemName: "minus.circle").foregroundStyle(.secondary)
                }
            }
            .frame(width: 16)
            Text(test.title).font(.callout).lineLimit(1)
            Spacer(minLength: PocketSpacing.s)
            if case let .done(measurement) = status {
                Text(BenchmarkFormat.value(measurement)).font(.callout.weight(.medium)).monospacedDigit()
            } else if case let .running(since) = status {
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Text(BenchmarkFormat.duration(context.date.timeIntervalSince(since))).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Details

private struct BenchmarkDetailGrid: View {
    let result: BenchmarkResult
    let baseline: BenchmarkResult?

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            // Wide enough that "CoreMark · tek çekirdek" fits beside its value, unit and change.
            PocketEqualHeightGrid(minimumWidth: 420, spacing: PocketSpacing.l) {
                ForEach(result.categories.filter { $0 != .disk }) { category in
                    CategoryResultCard(category: category, result: result, baseline: baseline)
                }
            }
            if !diskEntries.isEmpty {
                // Each drive in its own card; cards in a row share one height so drives compare at a glance,
                // and the category cards' width so the two grids line up.
                PocketEqualHeightGrid(minimumWidth: 420, spacing: PocketSpacing.l) {
                    ForEach(diskEntries) { entry in DiskResultCard(entry: entry) }
                }
            }
        }
    }

    /// Every disk of the run, the scored one first, each with the same volume's measurements from the compared run.
    private var diskEntries: [DiskEntry] {
        var entries: [DiskEntry] = []
        let scored = result.measurements.filter { $0.test.category == .disk }
        if !scored.isEmpty {
            entries.append(DiskEntry(target: result.diskTarget, measurements: scored,
                                     baseline: baseline.flatMap { diskBaseline(in: $0, like: result.diskTarget) }))
        }
        for run in result.additionalDisks ?? [] {
            entries.append(DiskEntry(target: run.target, measurements: run.measurements,
                                     baseline: baseline.flatMap { diskBaseline(in: $0, like: run.target) }))
        }
        return entries
    }
}

private struct CategoryResultCard: View {
    let category: BenchmarkCategory
    let result: BenchmarkResult
    let baseline: BenchmarkResult?

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(spacing: PocketSpacing.s) {
                PocketIconTile(symbol: category.symbol, tint: category.tint, size: 28).accessibilityHidden(true)
                Text(category.title).font(.headline)
                Spacer()
            }
            ForEach(result.measurements.filter { $0.test.category == category }) { measurement in
                MeasurementRow(measurement: measurement, baseline: baseline?.measurement(measurement.test))
            }
            if category == .cpu, let standard = result.measurement(.coreMarkSingle)?.standardReport {
                Text(standard).font(.caption2.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // Inside the card, so the card itself (not an invisible frame around it) takes the row's height.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pocketCard()
    }
}

private struct MeasurementRow: View {
    let measurement: BenchmarkMeasurement
    let baseline: BenchmarkMeasurement?

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            Text(measurement.test.title).lineLimit(1)
            InfoButton(text: measurement.test.explanation).font(.caption)
            Spacer(minLength: PocketSpacing.s)
            Text(BenchmarkFormat.number(measurement.value, unit: measurement.test.unit)).monospacedDigit().font(.body.weight(.semibold))
            Text(measurement.test.unit.symbol).font(.caption).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
            Group {
                if let baseline, let change = BenchmarkScoring.improvement(measurement.test, value: measurement.value, baseline: baseline.value) {
                    ChangeBadge(fraction: change)
                } else {
                    Color.clear.frame(height: 1)
                }
            }
            .frame(width: 56, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .help(measurement.test.explanation)
    }
}

extension BenchmarkDetailGrid {
    /// The same volume's disk measurements in the compared run, wherever it sat in that run — only when that
    /// run used the same file size: a small file lands in the drive's cache and would read as a speed change.
    func diskBaseline(in other: BenchmarkResult, like target: BenchmarkDiskTarget?) -> [BenchmarkMeasurement]? {
        guard let target else { return nil }
        let sameDisk = { (candidate: BenchmarkDiskTarget) in
            candidate.volumePath == target.volumePath && candidate.fileSizeBytes == target.fileSizeBytes
        }
        if let scored = other.diskTarget, sameDisk(scored) { return other.measurements.filter { $0.test.category == .disk } }
        return other.additionalDisks?.first { sameDisk($0.target) }?.measurements
    }
}

struct DiskEntry: Identifiable {
    var id: String { target?.volumePath ?? "disk" }
    let target: BenchmarkDiskTarget?
    let measurements: [BenchmarkMeasurement]
    let baseline: [BenchmarkMeasurement]?

    func measurement(_ test: BenchmarkTestID) -> BenchmarkMeasurement? { measurements.first { $0.test == test } }
}

/// One drive: name and connection badges, then CrystalDiskMark's grid of read and write.
private struct DiskResultCard: View {
    let entry: DiskEntry

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(spacing: PocketSpacing.s) {
                PocketIconTile(symbol: BenchmarkCategory.disk.symbol, tint: BenchmarkCategory.disk.tint, size: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.target?.volumeName ?? BenchmarkCategory.disk.title).font(.headline).lineLimit(1)
                    if let model = entry.target?.connection?.deviceModel {
                        Text(model).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: PocketSpacing.s)
                if let connection = entry.target?.connection {
                    InfoButton(text: connection.detailText(measuredSequentialRead: read))
                }
            }
            PocketFlowLayout(spacing: PocketSpacing.xs, lineSpacing: PocketSpacing.xs) {
                if let connection = entry.target?.connection {
                    ForEach(Array(connection.badges(measuredSequentialRead: read).enumerated()), id: \.offset) { _, badge in
                        MiniBadge(text: badge.text, systemImage: badge.symbol, tint: badge.tint)
                    }
                }
                if let target = entry.target {
                    MiniBadge(text: BenchmarkFormat.binarySize(target.fileSizeBytes), systemImage: "doc")
                    if target.fileSizeBytes != DiskBenchmark.defaultFileSize {
                        MiniBadge(text: String(localized: "Puansız"), systemImage: "minus.circle")
                    }
                }
            }
            // Pushes the tables to the bottom, so two drives' rows line up whatever their badges wrap to.
            Spacer(minLength: 0)
            Grid(alignment: .trailing, horizontalSpacing: PocketSpacing.m, verticalSpacing: PocketSpacing.s) {
                GridRow {
                    Text("").gridColumnAlignment(.leading)
                    Label("Okuma", systemImage: "arrow.up.doc").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Label("Yazma", systemImage: "arrow.down.doc").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                ForEach(DiskTestProfile.all, id: \.read) { profile in
                    GridRow {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(profile.plainTitle).font(.callout)
                            Text(profile.label).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                        .gridColumnAlignment(.leading)
                        cell(profile.read)
                        cell(profile.write)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pocketCard()
    }

    private var read: Double? { entry.measurement(.diskSequentialQ8Read)?.value }

    @ViewBuilder private func cell(_ test: BenchmarkTestID) -> some View {
        if let measurement = entry.measurement(test) {
            VStack(alignment: .trailing, spacing: 0) {
                HStack(spacing: PocketSpacing.xs) {
                    Text(BenchmarkFormat.number(measurement.value, unit: .megabytesPerSecond)).monospacedDigit().font(.body.weight(.semibold))
                    if let previous = entry.baseline?.first(where: { $0.test == test }),
                       let change = BenchmarkScoring.improvement(test, value: measurement.value, baseline: previous.value) {
                        ChangeBadge(fraction: change)
                    }
                }
                if let iops = measurement.iops {
                    Text(BenchmarkFormat.iops(iops)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .help(test.explanation)
            .transition(.scale(scale: 0.9).combined(with: .opacity))
        } else {
            Text("—").foregroundStyle(.tertiary)
        }
    }
}

private struct BenchmarkFootnote: View {
    var body: some View {
        HStack(spacing: PocketSpacing.xs) {
            Text("Nasıl ölçülür?").font(.caption).foregroundStyle(.secondary)
            InfoButton(text: String(localized: "Nasıl ölçülür: CoreMark değiştirilmemiş EEMBC kaynağıyla en az 10 saniye çalışır ve kendi CRC doğrulamasını yapar. Bellek STREAM yöntemini izler ve STREAM gibi sonuçları denetler. GPU süreleri GPU’nun kendi zaman damgalarıyla ölçülür ve çıktılar CPU’da hesaplanan bir referansla karşılaştırılır. Disk, CrystalDiskMark’ın profil adlarını ve blok boyutlarını kullanır; kuyruk derinliği eşzamanlı isteklerle taklit edilir, macOS önbelleği atlanır ve yazmalar diske işlenir."))
            Text("· CoreMark®, Embedded Microprocessor Benchmark Consortium’un (EEMBC) tescilli markasıdır.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

enum BenchmarkExport {
    @MainActor
    static func save(_ result: BenchmarkResult) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "MacPocket-Benchmark-\(result.date.formatted(.iso8601.year().month().day())).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try result.exportJSON().write(to: url, options: .atomic)
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }
}
