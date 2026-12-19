import MacPocketBenchmark
import MacPocketCore
import MacPocketUI
import SwiftUI

/// The "Nasıl hesaplanır?" popover: what 1000 means, one test of the shown run scored step by step, how the
/// groups add up, and why disk stands apart.
struct ScoreExplanationView: View {
    let explanation: ScoreExplanation

    private let quiet = PocketTone.neutral.readableTextColor

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            Text("MacPocket Puanı nasıl hesaplanır?").font(.headline)
            Text("Her test, referans Mac’teki aynı testle karşılaştırılır. Referans: \(BenchmarkScoring.referenceDevice).")
                .font(.callout)
            Text("Test puanı = ölçülen ÷ referans × 1.000. Gecikmede düşük değer iyi olduğu için oran ters çevrilir: referans ÷ ölçülen.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            scale
            steps
            flow
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                question("Neden geometrik ortalama?",
                         answer: String(localized: "Tek bir testteki uç sonuç ötekileri örtmesin diye. Her testte \(pocketPercent(10)) hızlanma puanı da \(pocketPercent(10)) artırır."))
                question("Disk neden ayrı?",
                         answer: String(localized: "Sonuç seçilen diske bağlı; yavaş bir harici disk Mac’in puanını düşürmesin. Yalnız 1 GiB dosyayla puanlanır, küçük dosya diskin önbelleğine sığar."))
                question("Rozetler",
                         answer: String(localized: "“Bellek baskısı altında” veya “Pilde ölçüldü” gibi rozetler ideal koşul olmadığını söyler. Puan gerçek hızdan düşük olabilir; prize takıp uygulamaları kapatarak tekrar dene."))
            }
        }
        .frame(width: 440, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(PocketSpacing.l)
    }

    /// 500, 1000 and 2000 on one line, so "1000" reads as a point on a scale rather than a grade.
    private var scale: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack(spacing: 0) {
                Rectangle().fill(quiet.opacity(0.35)).frame(height: 1)
                Rectangle().fill(.primary).frame(width: 1, height: 7)
                Rectangle().fill(PocketPage.benchmark.tint).frame(height: 2)
            }
            .accessibilityHidden(true)
            // Centred on the tick whatever the side labels' widths.
            ZStack {
                Text("500 = yarı hız").frame(maxWidth: .infinity, alignment: .leading)
                Text("1.000 = referans Mac").foregroundStyle(.primary)
                Text("2.000 = iki kat hızlı").frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.caption).foregroundStyle(quiet)
            Text("Çubuklardaki ince dikey çizgi referans Mac’i gösterir.").font(.caption).foregroundStyle(quiet)
        }
    }

    @ViewBuilder private var steps: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            if let example = explanation.example {
                step(1, testStep(example))
            }
            if let group = explanation.exampleGroup {
                let points = group.testPoints.map { BenchmarkFormat.score($0) }.formatted(.list(type: .and, width: .narrow))
                step(2, Text("\(group.group.title) grubu: \(points) değerlerinin geometrik ortalaması → \(Text(BenchmarkFormat.score(group.score)).fontWeight(.semibold))"))
            }
            if let overall = explanation.overall {
                let groups = explanation.overallGroups.compactMap(\.score).map { BenchmarkFormat.score($0) }.joined(separator: ", ")
                step(3, Text("Puan: dört grubun geometrik ortalaması (\(groups)) → \(Text(BenchmarkFormat.score(overall)).fontWeight(.semibold))"))
            } else {
                let missing = explanation.overallGroups.filter { $0.score == nil }.map(\.group.title).formatted(.list(type: .and))
                step(3, Text("Genel puan dört grubun geometrik ortalamasıdır; bu ölçümde \(missing) yok, bu yüzden genel puan çıkmadı."))
            }
        }
    }

    private func testStep(_ step: ScoreExplanation.TestStep) -> Text {
        let unit = step.test.unit
        let measured = BenchmarkFormat.number(step.measured, unit: unit), reference = BenchmarkFormat.number(step.reference, unit: unit)
        // Three decimals, so ratio × 1000 is the points shown.
        let ratio = BenchmarkFormat.grouped(step.ratio, digits: 3)
        let points = Text(BenchmarkFormat.score(step.points)).fontWeight(.semibold)
        return step.test.higherIsBetter
            ? Text("\(step.test.title): \(measured) ÷ \(reference) = \(ratio) → \(points)")
            : Text("\(step.test.title): \(reference) ÷ \(measured) = \(ratio) → \(points) (düşük değer iyi, oran ters çevrilir)")
    }

    private func step(_ number: Int, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
            Text(verbatim: "\(number)").font(.caption.weight(.semibold)).monospacedDigit()
                .frame(width: 18, height: 18)
                .background(quiet.opacity(0.14), in: Circle())
                .accessibilityHidden(true)
            text.font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// Tests → groups → score, with disk set aside.
    private var flow: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(spacing: PocketSpacing.s) {
                VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                    ForEach(explanation.overallGroups, id: \.group) { tally in chip(testCountTitle(tally), tint: tally.group.tint) }
                }
                arrow
                VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                    ForEach(explanation.overallGroups, id: \.group) { tally in
                        chip("\(tally.group.title) \(BenchmarkFormat.score(tally.score))", tint: nil)
                    }
                }
                arrow
                VStack(spacing: 0) {
                    Text(BenchmarkFormat.score(explanation.overall))
                        .font(.title.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(explanation.overall == nil ? AnyShapeStyle(quiet) : AnyShapeStyle(PocketPage.benchmark.tint))
                    Text("Puan").font(.caption).foregroundStyle(quiet)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, PocketSpacing.s)
                .background(PocketTheme.panel, in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
            }
            if let disk = explanation.disk {
                Divider()
                HStack(spacing: PocketSpacing.xs) {
                    Circle().fill(BenchmarkScoreGroup.disk.tint).frame(width: 6, height: 6).accessibilityHidden(true)
                    Text(disk.score.map { String(localized: "\(disk.testCount) disk testi → Disk \(BenchmarkFormat.score($0)), ayrı tutulur") }
                         ?? String(localized: "\(disk.testCount) disk testi; bu ölçümde 1 GiB dışında bir dosya kullanıldığı için puanlanmadı"))
                }
                .font(.caption).foregroundStyle(quiet)
            }
        }
        .padding(PocketSpacing.m)
        .background(quiet.opacity(0.08), in: RoundedRectangle(cornerRadius: PocketRadius.medium + 2, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Puanın bileşimi")
    }

    private var arrow: some View {
        Image(systemName: "arrow.right").font(.caption).foregroundStyle(quiet).accessibilityHidden(true)
    }

    private func testCountTitle(_ tally: ScoreExplanation.Tally) -> String {
        switch tally.group {
        case .cpuSingle: String(localized: "\(tally.testCount) tek çekirdek testi")
        case .cpuMulti: String(localized: "\(tally.testCount) çok çekirdek testi")
        case .gpu: String(localized: "\(tally.testCount) GPU testi")
        case .memory: String(localized: "\(tally.testCount) bellek testi")
        case .disk: String(localized: "\(tally.testCount) disk testi")
        }
    }

    private func chip(_ text: String, tint: Color?) -> some View {
        HStack(spacing: PocketSpacing.xs) {
            if let tint { RoundedRectangle(cornerRadius: 1.5).fill(tint).frame(width: 6, height: 6).accessibilityHidden(true) }
            Text(text).lineLimit(1).fixedSize()
        }
        .font(.caption)
        .padding(.horizontal, PocketSpacing.s)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PocketTheme.panel, in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
    }

    private func question(_ title: LocalizedStringKey, answer: String) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            Text(title).font(.callout.weight(.semibold))
            Text(answer).font(.callout).foregroundStyle(quiet).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
