import MacPocketBenchmark
import MacPocketCore
import MacPocketUI
import SwiftUI

/// "Bu disk ne kaldırır?": each ProRes format's data rate against this drive's single-stream read (playback)
/// and write (recording), Blackmagic-style, with the ratio kept beside a close call.
struct DiskVideoFitTable: View {
    let entry: DiskEntry

    private let quiet = PocketTone.neutral.readableTextColor

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text("Bu disk ne kaldırır?").font(.subheadline.weight(.semibold))
                Text("Video biçiminin gerektirdiği hız, bu diskin tek akış sıralı okuma ve yazmasıyla karşılaştırıldı")
                    .font(.caption).foregroundStyle(quiet).fixedSize(horizontal: false, vertical: true)
            }
            // The required rate moves under the format's name before the table gives up its columns.
            ViewThatFits(in: .horizontal) {
                table(requiredColumn: true)
                table(requiredColumn: false)
                stacked
            }
            Text("Yaklaşık değerler. Bit hızları: Apple ProRes White Paper, Nisan 2022, “Target Data Rates” (MB/s = Mb/s ÷ 8). Oynatma tek akış sıralı okumayla, kayıt tek akış sıralı yazmayla karşılaştırılır. Ölçülen hız gerekenin en az 1,5 katıysa rahat, 1–1,5 katıysa sınırda, altındaysa yetmez.")
                .font(.caption).foregroundStyle(quiet).fixedSize(horizontal: false, vertical: true)
                .padding(.top, PocketSpacing.xs)
        }
        // On a full-width card the verdicts would drift far from the format they belong to.
        .frame(maxWidth: 680, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Bu disk ne kaldırır?")
    }

    private var playback: Double? { entry.measurement(DiskVideoFit.playbackTest)?.value }
    private var recording: Double? { entry.measurement(DiskVideoFit.recordingTest)?.value }

    private func table(requiredColumn: Bool) -> some View {
        Grid(alignment: .leading, horizontalSpacing: PocketSpacing.m, verticalSpacing: PocketSpacing.s) {
            GridRow {
                Text("Biçim")
                if requiredColumn { Text("Gerekli") }
                Text("Oynatma, düzenleme")
                Text("Kayıt, dışa aktarma")
            }
            .font(.caption.weight(.medium)).foregroundStyle(quiet)
            .accessibilityHidden(true)
            ForEach(DiskVideoFit.formats, id: \.name) { format in
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    formatName(format, withRequired: !requiredColumn)
                    if requiredColumn {
                        Text(required(format)).font(.callout).monospacedDigit().foregroundStyle(quiet).fixedSize().accessibilityHidden(true)
                    }
                    verdict(format, measured: playback, column: String(localized: "oynatma ve düzenleme"))
                    verdict(format, measured: recording, column: String(localized: "kayıt ve dışa aktarma"))
                }
            }
        }
    }

    /// A narrow card: each format on its own lines, the two verdicts side by side under it.
    private var stacked: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            ForEach(DiskVideoFit.formats, id: \.name) { format in
                Divider()
                VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: format.name).font(.callout)
                        Text("\(format.resolution) · gerekli \(required(format))").font(.caption).foregroundStyle(quiet)
                    }
                    .accessibilityElement(children: .combine)
                    HStack(alignment: .top, spacing: PocketSpacing.l) {
                        labeled("Oynatma") { verdict(format, measured: playback, column: String(localized: "oynatma ve düzenleme")) }
                        labeled(LocalizedStringResource("Benchmark.diskVideoFit.recording", defaultValue: "Kayıt")) { verdict(format, measured: recording, column: String(localized: "kayıt ve dışa aktarma")) }
                    }
                }
            }
        }
    }

    private func labeled(_ title: LocalizedStringResource, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            Text(title).font(.caption).foregroundStyle(quiet).accessibilityHidden(true)
            content()
        }
    }

    private func formatName(_ format: DiskVideoFit.Format, withRequired: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: format.name).font(.callout).lineLimit(1).fixedSize()
            Text(withRequired ? String(localized: "\(format.resolution) · gerekli \(required(format))") : format.resolution)
                .font(.caption).foregroundStyle(quiet).fixedSize()
        }
        // The name column takes the slack, so the table spans the card.
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: format.name))
        .accessibilityValue(Text("gerekli \(required(format))"))
    }

    private func required(_ format: DiskVideoFit.Format) -> String {
        "≈" + BenchmarkFormat.grouped(format.megabytesPerSecond.rounded(), digits: 0) + " MB/s"
    }

    @ViewBuilder private func verdict(_ format: DiskVideoFit.Format, measured: Double?, column: String) -> some View {
        if let measured, let fit = DiskVideoFit.fit(measured: measured, required: format.megabytesPerSecond) {
            let ratio = BenchmarkFormat.grouped(fit.shownRatio, digits: 1)
            HStack(spacing: PocketSpacing.xs) {
                MiniBadge(text: fit.verdict.title, systemImage: fit.verdict.symbol, tint: fit.verdict.tone.color)
                if fit.ratio < DiskVideoFit.ratioShownBelow {
                    Text(verbatim: "\(ratio)×").font(.caption).monospacedDigit().foregroundStyle(quiet)
                }
            }
            // The verdict in words, with the ratio, so the cell never rests on its color.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(format.name), \(column)"))
            .accessibilityValue(Text("\(fit.verdict.title), ölçülen hız gerekenin \(ratio) katı"))
        } else {
            Text(verbatim: "—").foregroundStyle(quiet)
                .accessibilityLabel(Text(verbatim: "\(format.name), \(column)"))
                .accessibilityValue(Text("Ölçülmedi"))
        }
    }
}

extension DiskVideoFit.Verdict {
    var title: String {
        switch self {
        case .comfortable: String(localized: "Rahat")
        case .borderline: String(localized: "Sınırda")
        case .insufficient: String(localized: "Yetmez")
        }
    }

    var symbol: String {
        switch self {
        case .comfortable: "checkmark"
        case .borderline: "minus"
        case .insufficient: "xmark"
        }
    }

    var tone: PocketTone {
        switch self {
        case .comfortable: .success
        case .borderline: .warning
        case .insufficient: .critical
        }
    }
}
