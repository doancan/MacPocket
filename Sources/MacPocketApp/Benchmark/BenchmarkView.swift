import MacPocketBenchmark
import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI
import UniformTypeIdentifiers

/// Performans Testi: benchmarks in standard units with MacPocket's score on top, a stress test, and
/// history.
struct BenchmarkView: View {
    let model: PocketModel
    /// Always `shared` in the app; render tests pass a model over a copy of a history file.
    @Bindable var benchmark: BenchmarkModel = .shared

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
                    .help(benchmark.stressRunning ? String(localized: "Stres testi sürerken benchmark başlatılamaz.")
                          : benchmark.startBlockedReason ?? String(localized: "Seçili testleri başlat"))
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
        // A run's outcome belongs to Testler; above Stres Testi or Geçmiş it reads as news about that section.
        if benchmark.section == .benchmark { runNotices }
        if benchmark.section != .stress, let problem = benchmark.historyProblem {
            CompactNotice(summary: problem.summary, detail: problem.detail, tone: .warning)
        }
        if benchmark.section == .history, let backup = benchmark.recoveredHistoryBackup {
            // The history restarted because its file couldn't be read; say so once, and where the old file went.
            CompactNotice(summary: String(localized: "Geçmiş dosyası okunamadı; yeni bir geçmiş başlatıldı"),
                          detail: String(localized: "Eski dosya şuraya taşındı: \(backup.path)"), tone: .warning)
                .overlay(alignment: .trailing) {
                    HStack(spacing: PocketSpacing.xs) {
                        Button("Finder’da Göster") { NSWorkspace.shared.activateFileViewerSelecting([backup]) }
                            .buttonStyle(.link)
                        Button { benchmark.dismissRecoveredHistoryNotice() } label: {
                            Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                .frame(width: 20, height: 20).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Kapat")
                        .accessibilityLabel("Bildirimi kapat")
                    }
                    .padding(.trailing, PocketSpacing.s)
                }
        }
    }

    @ViewBuilder private var runNotices: some View {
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
            // Closed by hand rather than on leaving the section: the person stopped the run on purpose, and a
            // notice that vanishes on its own could go before it is read.
            CompactNotice(summary: String(localized: "Test durduruldu; sonuç kaydedilmedi."))
                .overlay(alignment: .trailing) {
                    Button { benchmark.dismissStoppedNotice() } label: {
                        Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .frame(width: 20, height: 20).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, PocketSpacing.s)
                    .help("Kapat")
                    .accessibilityLabel("Bildirimi kapat")
                }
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
                    // Each column is its own accessibility container: VoiceOver otherwise reads the two columns
                    // row by row, mixing setup switches into the score. Results first, as on screen.
                    HStack(alignment: .top, spacing: PocketSpacing.l) {
                        VStack(alignment: .leading, spacing: PocketSpacing.l) {
                            BenchmarkScoreCard(benchmark: benchmark)
                            details
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .contain)
                        side.frame(width: 340).accessibilityElement(children: .contain)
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
struct BenchmarkScoreCard: View {
    let benchmark: BenchmarkModel
    @State private var explanationShown = false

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
        .accessibilityElement(children: .contain)
        .accessibilityLabel("MacPocket Puanı")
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
        let scale = ScoreBar.scale(for: scores)
        VStack(spacing: PocketSpacing.s) {
            ForEach(BenchmarkScoreGroup.allCases) { group in
                if let value = scores.groups[group] { ScoreBar(group: group, score: value, change: nil, scale: scale) }
            }
        }
    }

    @ViewBuilder private func content(_ result: BenchmarkResult) -> some View {
        let scores = BenchmarkScoring.scores(for: result)
        let baselineScores = benchmark.baseline.map(BenchmarkScoring.scores(for:))
        HStack(alignment: .firstTextBaseline) {
            PocketSectionHeader("MacPocket Puanı", icon: "gauge.with.dots.needle.67percent")
            if result.id != benchmark.history.first?.id { olderResultNotice }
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
                Text(result.date.dayAndTime(date: .abbreviated, time: .shortened) + " · " + BenchmarkFormat.spokenDuration(result.durationSeconds))
                    .font(.callout).foregroundStyle(.secondary)
            }
            explanationButton(result)
        }
        let scale = ScoreBar.scale(for: scores)
        VStack(spacing: PocketSpacing.s) {
            ForEach(BenchmarkScoreGroup.allCases) { group in
                if let value = scores.groups[group] {
                    ScoreBar(group: group, score: value,
                             change: group == .disk && !sameScoredDisk(result, benchmark.baseline) ? nil : change(value, baselineScores?.groups[group]),
                             scale: scale)
                }
            }
        }
        Divider()
        PocketFlowLayout(spacing: PocketSpacing.xs, lineSpacing: PocketSpacing.xs) {
            MiniBadge(text: result.device.chip, systemImage: "cpu", tint: BenchmarkCategory.cpu.tint).spokenAsText()
            MiniBadge(text: "\(result.device.performanceCores)P + \(result.device.efficiencyCores)E", systemImage: "square.grid.2x2").spokenAsText()
            if let cores = result.device.gpuCores {
                MiniBadge(text: String(localized: "\(cores) çekirdekli GPU"), systemImage: "square.stack.3d.up", tint: BenchmarkCategory.gpu.tint)
                    .spokenAsText()
            }
            MiniBadge(text: pocketBytes(result.device.memoryBytes), systemImage: "memorychip", tint: BenchmarkCategory.memory.tint).spokenAsText()
            MiniBadge(text: "macOS \(result.device.systemVersion)", systemImage: "apple.logo").spokenAsText()
        }
        conditions(result)
        baselinePicker(result).frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// Beside the score it explains, worked through with this run's own numbers.
    private func explanationButton(_ result: BenchmarkResult) -> some View {
        Button { explanationShown.toggle() } label: {
            Label("Nasıl hesaplanır?", systemImage: "info.circle").font(.callout).lineLimit(1).fixedSize()
                // An explicit color: a borderless label turns grey in an inactive window and loses AA.
                .foregroundStyle(PocketTone.accent.readableTextColor)
                .padding(.horizontal, PocketSpacing.s)
                .padding(.vertical, PocketSpacing.xxs + 1)
                .background(PocketTone.accent.color.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("MacPocket Puanı’nın bu sonuçtan nasıl hesaplandığını göster")
        .accessibilityLabel("MacPocket Puanı nasıl hesaplanır?")
        .popover(isPresented: $explanationShown, arrowEdge: .bottom) {
            ScoreExplanationView(explanation: ScoreExplanation(result: result)).onGlassSurface()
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

    /// Shown when Geçmiş's "Göster" picked an older run, so it isn't taken for the latest.
    private var olderResultNotice: some View {
        HStack(spacing: PocketSpacing.s) {
            PocketStatusBadge(text: "Eski bir sonuç gösteriliyor", systemImage: "clock.arrow.circlepath", tone: .accent)
            Button("En Yeniyi Göster") { benchmark.displayedResultID = nil }
                .controlSize(.small)
        }
    }

    @ViewBuilder private func baselinePicker(_ result: BenchmarkResult) -> some View {
        let candidates = Array(benchmark.history.filter { $0.id != result.id }.prefix(20))
        if !candidates.isEmpty {
            // An inline picker gives the menu its checkmark. Choosing the shown result itself means "the run
            // before", so the mark sits on that row then.
            let selection = Binding<BenchmarkResult.ID?>(get: { benchmark.baseline?.id == benchmark.baselineID ? benchmark.baselineID : nil },
                                                        set: { benchmark.baselineID = $0 })
            Menu {
                Picker("Karşılaştır", selection: selection) {
                    Text("Önceki çalıştırma").tag(BenchmarkResult.ID?.none)
                    Divider()
                    ForEach(candidates) { candidate in
                        Text(BaselineChoice.title(candidate, among: candidates)).tag(Optional(candidate.id))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Label(baselineLabel, systemImage: "arrow.left.arrow.right")
            }
            .fixedSize()
            .help("Bu sonucu hangi ölçümle karşılaştıracağını seç")
        }
    }

    private var baselineLabel: String {
        guard let baseline = benchmark.baseline else { return String(localized: "Karşılaştır") }
        let date = baseline.date.dayAndTime(date: .abbreviated, time: .shortened)
        return baseline.id == benchmark.baselineID ? String(localized: "Karşılaştır: \(date)") : String(localized: "Karşılaştır: önceki (\(date))")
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

/// One row of the "Karşılaştır" menu, told apart from its neighbours: partial runs name what they measured, and
/// runs within the same minute show seconds.
enum BaselineChoice {
    @MainActor
    static func title(_ result: BenchmarkResult, among candidates: [BenchmarkResult]) -> String {
        let minute = { (date: Date) in Int(date.timeIntervalSince1970 / 60) }
        let sharesMinute = candidates.contains { $0.id != result.id && minute($0.date) == minute(result.date) }
        let date = sharesMinute ? result.date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().second().locale(AppLocale.twentyFourHour))
                                : result.date.dayAndTime(date: .abbreviated, time: .shortened)
        return [date, measured(result)].joined(separator: " · ")
    }

    @MainActor
    private static func measured(_ result: BenchmarkResult) -> String {
        let scores = BenchmarkScoring.scores(for: result)
        if let overall = scores.overall { return String(localized: "Puan \(BenchmarkFormat.score(overall))") }
        let groups = BenchmarkScoreGroup.allCases.compactMap { group in
            scores.groups[group].map { "\(group.title) \(BenchmarkFormat.score($0))" }
        }
        if !groups.isEmpty { return groups.joined(separator: ", ") }
        // A disk run with an unscored file size has no score to show; its drive and file say which run it was.
        if let disk = result.diskTarget { return "\(disk.volumeName), \(BenchmarkFormat.binarySize(disk.fileSizeBytes))" }
        return result.categories.map(\.title).joined(separator: ", ")
    }
}

struct ScoreBar: View {
    let group: BenchmarkScoreGroup
    let score: Int
    let change: Double?
    /// The score at the bar's full width; see `scale(for:)`.
    let scale: Double

    /// Twice the reference, so the reference sits mid-bar; on a Mac faster than that, the best group rounded up
    /// to the next 500, so its bars don't all end at the edge.
    static func scale(for scores: BenchmarkScores) -> Double {
        let best = Double(scores.groups.values.max() ?? 0)
        return max(2 * BenchmarkScoring.referenceScore, (best / 500).rounded(.up) * 500)
    }

    private var fraction: Double { min(1, Double(score) / scale) }

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            PocketIconTile(symbol: group.symbol, tint: group.tint, size: 24).accessibilityHidden(true)
            Text(group.title).frame(width: 110, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(group.tint.opacity(0.12))
                    Capsule().fill(group.tint.gradient).frame(width: max(6, proxy.size.width * fraction))
                    Rectangle().fill(.secondary.opacity(0.5)).frame(width: 1)
                        .offset(x: proxy.size.width * BenchmarkScoring.referenceScore / scale)
                }
            }
            .frame(height: 10)
            Text(BenchmarkFormat.score(score)).monospacedDigit().font(.body.weight(.semibold)).frame(width: 64, alignment: .trailing)
            Group {
                if let change { ChangeBadge(fraction: change) } else { Color.clear.frame(height: 1) }
            }
            .frame(width: 64, alignment: .trailing)
        }
        // The score is part of the label: a bare group name is all some accessibility clients show.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(group.title): \(BenchmarkFormat.score(score))"))
        .accessibilityValue(Text(change.map(ChangeBadge.spoken) ?? ""))
    }
}

/// "+4,2%" in green, "−3,0%" in orange; changes under 1 % are noise and shown neutral. The sign says better or
/// worse, not up or down: a latency that drops shows as +.
struct ChangeBadge: View {
    let fraction: Double

    var body: some View {
        let tone: PocketTone = abs(fraction) < 0.01 ? .neutral : fraction > 0 ? .success : .warning
        Text(BenchmarkFormat.change(fraction))
            .font(.caption.weight(.semibold)).monospacedDigit()
            // The plain tone colors measure 2.3 to 4.0:1 on the light card; small text needs 4.5:1.
            .foregroundStyle(tone.readableTextColor)
            .help("Karşılaştırılan ölçüme göre değişim; + daha iyi, − daha kötü demek (gecikmede düşüş de + gösterir)")
            .accessibilityLabel(Text(Self.spoken(fraction)))
    }

    static func spoken(_ fraction: Double) -> String {
        let change = BenchmarkFormat.change(fraction)
        if abs(fraction) < 0.01 { return String(localized: "\(change), belirgin fark yok") }
        return fraction > 0 ? String(localized: "\(change), daha iyi") : String(localized: "\(change), daha kötü")
    }
}

// MARK: Setup

struct BenchmarkSetupCard: View {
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
                // "Testi Başlat" is off for a reason only this card can show; an estimate would mislead then.
                if let reason = benchmark.startBlockedReason {
                    // Primary text: the secondary label measures 3.95:1 on the light card, under AA for this size.
                    Label {
                        Text(reason)
                    } icon: {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(PocketTone.warning.readableTextColor)
                    }
                    .font(.callout)
                } else {
                    Label(String(localized: "Yaklaşık \(BenchmarkFormat.spokenDuration(benchmark.estimatedSeconds, estimate: true)) sürer"), systemImage: "timer")
                        .font(.callout).foregroundStyle(.secondary)
                    InfoButton(text: String(localized: "Test sırasında MacPocket’in canlı izlemesi duraklar. Diğer uygulamaları kapatmak sonuçları daha tutarlı yapar."))
                }
            }
        }
        .pocketCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Testler")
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
                                                               : String(localized: "\(BenchmarkFormat.binarySize(size)) (puansız)")).tag(size)
                }
            }
            // The pop-up's visible title is a separate text on macOS; without this it is announced by its value alone.
            .accessibilityLabel("Test dosyası")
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
        let selected = Binding(get: { benchmark.selectedVolumes.contains(volume) }, set: { on in
            benchmark.diskVolumePaths = DiskBenchmarkVolume.choice(afterSetting: volume, to: on, chosen: benchmark.diskVolumePaths,
                                                                    in: benchmark.volumes)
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
                Label("Yer yetersiz", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
                    .help(String(localized: "En az \(pocketDiskBytes(disk.requiredFreeBytes)) boş alan gerekir."))
                    .padding(.leading, 20)
            }
        }
    }
}

extension BenchmarkModel {
    /// Why "Testi Başlat" is off when no run explains it; nil when it can start, or while the drive list is still
    /// loading (the card shows that itself).
    var startBlockedReason: String? {
        if selectedCategories.isEmpty { return String(localized: "Başlatmak için en az bir test seç") }
        if selectedCategories.contains(.disk), !volumes.isEmpty, selectedVolumes.isEmpty {
            return String(localized: "Disk testi için en az bir disk seç")
        }
        return nil
    }
}

private extension MiniBadge {
    /// The badge's symbol only decorates its text; VoiceOver otherwise reads symbol names ("Cpu Çipi").
    func spokenAsText() -> some View { accessibilityElement(children: .ignore).accessibilityLabel(Text(text)) }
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
                            Label("Atlandı", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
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

/// What the result rows measure against: the reference Mac, or the run picked in "Karşılaştır". One at a time,
/// so two percentages that mean different things never sit side by side.
enum ResultYardstick: Hashable {
    case reference, baseline
}

private struct BenchmarkDetailGrid: View {
    let result: BenchmarkResult
    let baseline: BenchmarkResult?
    @State private var yardstick = ResultYardstick.reference

    /// Without a compared run there is only the reference.
    private var shown: ResultYardstick { baseline == nil ? .reference : yardstick }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            if let baseline { yardstickPicker(baseline) }
            // Wide enough that "CoreMark · tek çekirdek" fits beside its value and percentage.
            PocketEqualHeightGrid(minimumWidth: 420, spacing: PocketSpacing.l) {
                ForEach(result.categories.filter { $0 != .disk }) { category in
                    CategoryResultCard(category: category, result: result, baseline: baseline, yardstick: shown)
                }
            }
            if !diskEntries.isEmpty {
                // Each drive in its own card; cards in a row share one height so drives compare at a glance,
                // and the category cards' width so the two grids line up.
                PocketEqualHeightGrid(minimumWidth: 420, spacing: PocketSpacing.l) {
                    ForEach(diskEntries) { entry in DiskResultCard(entry: entry, yardstick: shown) }
                }
            }
        }
    }

    private func yardstickPicker(_ baseline: BenchmarkResult) -> some View {
        HStack(spacing: PocketSpacing.s) {
            Text("Sonuç yüzdeleri").font(.callout).foregroundStyle(PocketTone.neutral.readableTextColor)
            Picker("Sonuç yüzdeleri", selection: $yardstick) {
                Text("Referansa göre").tag(ResultYardstick.reference)
                Text("Karşılaştırmaya göre").tag(ResultYardstick.baseline)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help(String(localized: "Karşılaştırılan ölçüm: \(baseline.date.dayAndTime(date: .abbreviated, time: .shortened))"))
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

/// One category as a table: what each test stands for, its result, and how it stands against the yardstick.
struct CategoryResultCard: View {
    let category: BenchmarkCategory
    let result: BenchmarkResult
    let baseline: BenchmarkResult?
    let yardstick: ResultYardstick

    private let quiet = PocketTone.neutral.readableTextColor

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(spacing: PocketSpacing.s) {
                PocketIconTile(symbol: category.symbol, tint: category.tint, size: 28).accessibilityHidden(true)
                Text(category.title).font(.headline)
                Spacer(minLength: PocketSpacing.s)
                groupScores
            }
            Grid(alignment: .leading, horizontalSpacing: PocketSpacing.m, verticalSpacing: PocketSpacing.s) {
                GridRow {
                    Text("Test")
                    Text("Sonuç").gridColumnAlignment(.trailing)
                    Text(yardstick == .reference ? "Referansa göre" : "Karşılaştırmaya göre").gridColumnAlignment(.trailing)
                }
                .font(.caption.weight(.medium)).foregroundStyle(quiet)
                .accessibilityHidden(true)
                ForEach(result.measurements.filter { $0.test.category == category }) { measurement in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    row(measurement)
                }
            }
            footnote
        }
        // Inside the card, so the card itself (not an invisible frame around it) takes the row's height.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pocketCard()
    }

    /// The groups this card feeds, as on the score card: "Tek 919 · Çok 727", or "Grup 891".
    @ViewBuilder private var groupScores: some View {
        let scores = BenchmarkScoring.scores(for: result)
        let groups = BenchmarkScoreGroup.allCases.filter { $0.category == category }
        HStack(spacing: PocketSpacing.s) {
            ForEach(groups) { group in
                if let score = scores.groups[group] {
                    HStack(spacing: 3) {
                        Text(groups.count > 1 ? group.shortTitle : String(localized: "Grup")).foregroundStyle(quiet)
                        Text(BenchmarkFormat.score(score)).fontWeight(.semibold).monospacedDigit()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "\(group.title): \(BenchmarkFormat.score(score))"))
                }
            }
        }
        .font(.callout)
    }

    private func row(_ measurement: BenchmarkMeasurement) -> some View {
        let test = measurement.test
        return GridRow {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: PocketSpacing.xs) {
                    Text(test.title).lineLimit(1)
                    InfoButton(text: test.explanation).font(.caption)
                }
                if let meaning = test.meaning {
                    Text(meaning).font(.caption).foregroundStyle(quiet).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text(test.meaning ?? ""))
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(BenchmarkFormat.number(measurement.value, unit: test.unit)).monospacedDigit().font(.body.weight(.semibold))
                Text(test.unit.symbol).font(.caption).foregroundStyle(quiet)
            }
            .fixedSize()
            .accessibilityElement(children: .combine)
            ResultRelation(measurement: measurement, baseline: baseline?.measurement(test), yardstick: yardstick,
                           diskFileSize: nil, tint: category.tint)
        }
    }

    @ViewBuilder private var footnote: some View {
        if category == .cpu {
            let lines = [BenchmarkTestID.coreMarkSingle, .coreMarkMulti].compactMap { result.measurement($0)?.standardReport }
            if !lines.isEmpty {
                // The standard CoreMark line, for comparing with published results; kept out of the way.
                DisclosureGroup("Ham çıktı") {
                    Text(lines.joined(separator: "\n")).font(.caption2.monospaced()).foregroundStyle(quiet).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, PocketSpacing.xs)
                }
                .font(.caption)
            }
        }
        if category == .memory, let latency = result.measurement(.memoryLatency), yardstick == .reference,
           let reference = BenchmarkScoring.reference(for: .memoryLatency) {
            let unit = BenchmarkTestID.memoryLatency.unit
            Text("Gecikmede düşük değer iyi; yüzde buna göre ters çevrilir (\(BenchmarkFormat.number(reference, unit: unit)) ÷ \(BenchmarkFormat.number(latency.value, unit: unit))).")
                .font(.caption).foregroundStyle(quiet).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private extension BenchmarkScoreGroup {
    /// Beside the score in a category card, where the category already says "İşlemci".
    var shortTitle: String {
        switch self {
        case .cpuSingle: String(localized: "Tek")
        case .cpuMulti: String(localized: "Çok")
        default: title
        }
    }
}

/// The trailing cell of a result: a meter and percentage against the reference Mac, or the change against the
/// compared run.
private struct ResultRelation: View {
    let measurement: BenchmarkMeasurement
    let baseline: BenchmarkMeasurement?
    let yardstick: ResultYardstick
    let diskFileSize: Int64?
    let tint: Color

    var body: some View {
        switch yardstick {
        case .reference:
            if let percent = measurement.percentOfReference(diskFileSize: diskFileSize) {
                HStack(spacing: PocketSpacing.s) {
                    ReferenceMeter(percent: percent, tint: tint).frame(width: 52, height: 10)
                    Text(pocketPercent(percent)).font(.callout.weight(.semibold)).monospacedDigit()
                        .frame(minWidth: 44, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Referansa göre")
                .accessibilityValue(Text(pocketPercent(percent)))
            } else {
                missing
            }
        case .baseline:
            if let baseline, let change = BenchmarkScoring.improvement(measurement.test, value: measurement.value, baseline: baseline.value) {
                ChangeBadge(fraction: change).font(.callout)
            } else {
                missing
            }
        }
    }

    private var missing: some View {
        Text(verbatim: "—").foregroundStyle(PocketTone.neutral.readableTextColor).accessibilityLabel("Karşılaştırma yok")
    }
}

/// A short bar of the result against the reference, which sits at the tick; past 130 % the bar is full.
private struct ReferenceMeter: View {
    let percent: Double
    let tint: Color

    private static let fullScale = 130.0

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(tint.opacity(0.16)).frame(height: 5)
                Capsule().fill(tint).frame(width: max(4, width * min(1, percent / Self.fullScale)), height: 5)
                Rectangle().fill(.primary.opacity(0.55)).frame(width: 1.5, height: proxy.size.height)
                    .offset(x: width * 100 / Self.fullScale)
            }
            .frame(maxHeight: .infinity)
        }
        .accessibilityHidden(true)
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

/// One drive: name and connection badges, the four everyday figures, what video it keeps up with, and
/// CrystalDiskMark's full grid one click away.
struct DiskResultCard: View {
    let entry: DiskEntry
    var yardstick: ResultYardstick = .reference

    private let quiet = PocketTone.neutral.readableTextColor

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(spacing: PocketSpacing.s) {
                PocketIconTile(symbol: BenchmarkCategory.disk.symbol, tint: BenchmarkCategory.disk.tint, size: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.target?.volumeName ?? BenchmarkCategory.disk.title).font(.headline).lineLimit(1)
                    if let model = entry.target?.connection?.deviceModel {
                        Text(model).font(.caption).foregroundStyle(quiet).lineLimit(1)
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
                        MiniBadge(text: badge.text, systemImage: badge.symbol, tint: badge.tint).spokenAsText()
                    }
                }
                if let target = entry.target {
                    MiniBadge(text: BenchmarkFormat.binarySize(target.fileSizeBytes), systemImage: "doc").spokenAsText()
                    if target.fileSizeBytes != DiskBenchmark.defaultFileSize {
                        MiniBadge(text: String(localized: "Puansız"), systemImage: "minus.circle").spokenAsText()
                    }
                }
            }
            // Pushes the figures to the bottom, so two drives' rows line up whatever their badges wrap to.
            Spacer(minLength: 0)
            keyFigures
            if showsVideoFit {
                Divider()
                DiskVideoFitTable(entry: entry)
            }
            DisclosureGroup {
                allTests.padding(.top, PocketSpacing.s)
            } label: {
                Text("Tüm disk testleri (\(entry.measurements.count))").font(.callout)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pocketCard()
    }

    private var read: Double? { entry.measurement(.diskSequentialQ8Read)?.value }

    /// A small test file reads partly from the drive's cache; formats would look easier than they are.
    private var showsVideoFit: Bool {
        (entry.target.map { $0.fileSizeBytes >= DiskBenchmark.defaultFileSize } ?? true)
            && (entry.measurement(DiskVideoFit.playbackTest) != nil || entry.measurement(DiskVideoFit.recordingTest) != nil)
    }

    /// The single-stream figures: what one copy, one video or one app launch sees.
    private var keyFigures: some View {
        let figures: [(BenchmarkTestID, String)] = [
            (.diskSequentialQ1Read, String(localized: "Sıralı okuma, tek akış")),
            (.diskSequentialQ1Write, String(localized: "Sıralı yazma, tek akış")),
            (.diskRandomQ1Read, String(localized: "Küçük dosya okuma")),
            (.diskRandomQ1Write, String(localized: "Küçük dosya yazma")),
        ]
        // One row of four, or two by two; never three and an orphan.
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: PocketSpacing.m) {
                ForEach(figures, id: \.0) { test, title in keyFigure(test, title: title) }
            }
            Grid(alignment: .topLeading, horizontalSpacing: PocketSpacing.m, verticalSpacing: PocketSpacing.m) {
                GridRow { ForEach(figures.prefix(2), id: \.0) { test, title in keyFigure(test, title: title) } }
                GridRow { ForEach(figures.suffix(2), id: \.0) { test, title in keyFigure(test, title: title) } }
            }
        }
    }

    private func keyFigure(_ test: BenchmarkTestID, title: String) -> some View {
        let measurement = entry.measurement(test)
        return VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            Text(title).font(.caption).foregroundStyle(quiet).lineLimit(1).fixedSize()
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(measurement.map { BenchmarkFormat.number($0.value, unit: .megabytesPerSecond) } ?? "—")
                    .font(.title3.weight(.semibold)).monospacedDigit()
                if measurement != nil { Text(verbatim: "MB/s").font(.caption).foregroundStyle(quiet) }
            }
            if let measurement { relation(measurement).font(.caption) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func relation(_ measurement: BenchmarkMeasurement) -> some View {
        switch yardstick {
        case .reference:
            if let percent = measurement.percentOfReference(diskFileSize: entry.target?.fileSizeBytes) {
                Text("referansa göre \(pocketPercent(percent))").foregroundStyle(quiet).monospacedDigit()
            }
        case .baseline:
            if let change = change(measurement) {
                HStack(spacing: 3) {
                    ChangeBadge(fraction: change)
                    Text("karşılaştırmaya göre").foregroundStyle(quiet)
                }
            }
        }
    }

    private func change(_ measurement: BenchmarkMeasurement) -> Double? {
        entry.baseline?.first(where: { $0.test == measurement.test })
            .flatMap { BenchmarkScoring.improvement(measurement.test, value: measurement.value, baseline: $0.value) }
    }

    /// CrystalDiskMark's grid of read and write, for comparing with its results.
    private var allTests: some View {
        Grid(alignment: .trailing, horizontalSpacing: PocketSpacing.m, verticalSpacing: PocketSpacing.s) {
            GridRow {
                Text("").gridColumnAlignment(.leading)
                Label("Okuma", systemImage: "arrow.up.doc").font(.caption.weight(.semibold)).foregroundStyle(quiet)
                Label("Yazma", systemImage: "arrow.down.doc").font(.caption.weight(.semibold)).foregroundStyle(quiet)
            }
            ForEach(DiskTestProfile.all, id: \.read) { profile in
                GridRow {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(profile.plainTitle).font(.callout)
                        Text(profile.label).font(.caption2.monospaced()).foregroundStyle(quiet)
                    }
                    .gridColumnAlignment(.leading)
                    cell(profile.read, profile: profile)
                    cell(profile.write, profile: profile)
                }
            }
        }
    }

    @ViewBuilder private func cell(_ test: BenchmarkTestID, profile: DiskTestProfile) -> some View {
        if let measurement = entry.measurement(test) {
            let change = yardstick == .baseline ? change(measurement) : nil
            VStack(alignment: .trailing, spacing: 0) {
                HStack(spacing: PocketSpacing.xs) {
                    Text(BenchmarkFormat.number(measurement.value, unit: .megabytesPerSecond)).monospacedDigit().font(.body.weight(.semibold))
                    if let change { ChangeBadge(fraction: change) }
                }
                if let iops = measurement.iops {
                    Text(BenchmarkFormat.iops(iops)).font(.caption2).monospacedDigit().foregroundStyle(quiet)
                }
            }
            .help(test.explanation)
            // Named by row and column, so the cell doesn't read as the long help text.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(profile.plainTitle), \(test.title): \(BenchmarkFormat.value(measurement))"))
            .accessibilityValue(Text([measurement.iops.map(BenchmarkFormat.iops), change.map(ChangeBadge.spoken)].compactMap { $0 }.joined(separator: ", ")))
        } else {
            Text("—").foregroundStyle(quiet)
                .accessibilityLabel(Text(verbatim: "\(profile.plainTitle), \(test.title)"))
                .accessibilityValue(Text("Ölçülmedi"))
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
