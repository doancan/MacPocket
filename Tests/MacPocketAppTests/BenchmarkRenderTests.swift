import AppKit
@testable import MacPocketBenchmark
import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of every Performans section with a copy of this Mac's development-build benchmark history, for
/// review, and measures the page's text colors. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class BenchmarkRenderTests: XCTestCase {
    private static let variants = [
        PageRenderHarness.Variant(name: "narrow", width: 760, height: 1_900, dark: false),
        PageRenderHarness.Variant(name: "narrow-dark", width: 760, height: 1_900, dark: true),
        PageRenderHarness.Variant(name: "wide", width: 1_440, height: 1_400, dark: false),
        PageRenderHarness.Variant(name: "wide-dark", width: 1_440, height: 1_400, dark: true),
    ]

    func testEverySectionRenders() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let benchmark = try await Self.modelOverHistoryCopy()
        let model = PocketModel(startMonitoring: false)
        let savedCategories = benchmark.selectedCategories, savedPaths = benchmark.diskVolumePaths
        defer {
            benchmark.selectedCategories = savedCategories
            benchmark.diskVolumePaths = savedPaths
        }

        for section in BenchmarkModel.Section.allCases {
            benchmark.section = section
            let files = try PageRenderHarness.render(BenchmarkView(model: model, benchmark: benchmark),
                                                     name: "benchmark-\(section.rawValue)", into: directory, variants: Self.variants)
            XCTAssertEqual(files.count, Self.variants.count)
        }

        // An older result shown from Geçmiş, compared with an explicitly chosen run.
        benchmark.section = .benchmark
        benchmark.displayedResultID = benchmark.history.dropFirst().first?.id
        benchmark.baselineID = benchmark.history.last?.id
        try PageRenderHarness.render(BenchmarkView(model: model, benchmark: benchmark), name: "benchmark-older",
                                     into: directory, variants: Self.variants)
        benchmark.displayedResultID = nil
        benchmark.baselineID = nil

        // Why "Testi Başlat" is off. The setup card alone: the page's onAppear re-ticks the startup disk.
        let card = { BenchmarkSetupCard(benchmark: benchmark).frame(width: 340).padding(24) }
        let cardVariants = [PageRenderHarness.Variant(name: "light", width: 400, height: 700, dark: false),
                            PageRenderHarness.Variant(name: "dark", width: 400, height: 700, dark: true)]
        benchmark.selectedCategories = []
        try PageRenderHarness.render(card(), name: "setup-no-test", into: directory, variants: cardVariants)
        XCTAssertEqual(benchmark.startBlockedReason, "Başlatmak için en az bir test seç")
        benchmark.selectedCategories = [.cpu, .disk]
        benchmark.diskVolumePaths = []
        try PageRenderHarness.render(card(), name: "setup-no-disk", into: directory, variants: cardVariants)
        XCTAssertEqual(benchmark.startBlockedReason, "Disk testi için en az bir disk seç")
    }

    /// "Nasıl hesaplanır?" beside the score card it explains, and each drive's card with "Bu disk ne kaldırır?":
    /// the popover's content is drawn on its own (a popover does not draw into an offscreen bitmap), and the cards
    /// on their own so the table isn't below the fold.
    func testExplanationAndDiskCards() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let benchmark = try await Self.modelOverHistoryCopy()
        let result = try XCTUnwrap(benchmark.displayedResult)
        let sizes: [(name: String, width: CGFloat)] = [("narrow", 760), ("wide", 1_440)]
        let variants = { (height: CGFloat) in
            sizes.flatMap { size in [false, true].map { dark in
                PageRenderHarness.Variant(name: size.name + (dark ? "-dark" : ""), width: size.width, height: height, dark: dark)
            } }
        }

        let explanation = {
            ScoreExplanationView(explanation: ScoreExplanation(result: result))
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        }
        // Side by side where the window is wide enough, the popover under the card otherwise.
        let scoreWithExplanation = ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) { BenchmarkScoreCard(benchmark: benchmark).frame(width: 680); explanation() }
            VStack(alignment: .leading, spacing: 24) { BenchmarkScoreCard(benchmark: benchmark); explanation() }
        }
        .padding(24)
        try PageRenderHarness.render(scoreWithExplanation, name: "explanation", into: directory, variants: variants(1_300))

        // The real drives, then a slow one missing its write test: every verdict and the "—" cell.
        var entries = result.measurements.contains { $0.test.category == .disk }
            ? [DiskEntry(target: result.diskTarget, measurements: result.measurements.filter { $0.test.category == .disk }, baseline: nil)] : []
        entries += (result.additionalDisks ?? []).map { DiskEntry(target: $0.target, measurements: $0.measurements, baseline: nil) }
        XCTAssertFalse(entries.isEmpty, "the shown run has no disk")
        entries.append(DiskEntry(target: BenchmarkDiskTarget(volumeName: "USB Bellek", volumePath: "/Volumes/USB", fileSizeBytes: DiskBenchmark.defaultFileSize),
                                 measurements: [BenchmarkMeasurement(test: .diskSequentialQ1Read, value: 300),
                                                BenchmarkMeasurement(test: .diskRandomQ1Read, value: 9.4),
                                                BenchmarkMeasurement(test: .diskRandomQ1Write, value: 2.1)],
                                 baseline: nil))
        let cards = ScrollView {
            PocketEqualHeightGrid(minimumWidth: 420, spacing: 16) {
                ForEach(entries) { entry in DiskResultCard(entry: entry) }
            }
            .padding(24)
        }
        try PageRenderHarness.render(cards, name: "disk-fit", into: directory, variants: variants(1_500))

        // "Karşılaştırmaya göre" on a category card: one column of changes, no reference percentages.
        let baselineResult = try XCTUnwrap(benchmark.baseline)
        try PageRenderHarness.render(CategoryResultCard(category: .memory, result: result, baseline: baselineResult, yardstick: .baseline)
                                        .fixedSize(horizontal: false, vertical: true).padding(24),
                                     name: "category-compared", into: directory, variants: variants(700))

        // "Karşılaştırmaya göre": the figures show the change instead of the reference percentage.
        let first = entries[0]
        let compared = DiskEntry(target: first.target, measurements: first.measurements,
                                 baseline: first.measurements.map { BenchmarkMeasurement(test: $0.test, value: $0.value * 1.04) })
        try PageRenderHarness.render(DiskResultCard(entry: compared, yardstick: .baseline).fixedSize(horizontal: false, vertical: true).padding(24), name: "disk-fit-compared",
                                     into: directory, variants: variants(900))
    }

    /// Score bars on a Mac faster than twice the reference: the scale grows and the reference tick moves left.
    func testScoreBarsBeyondTwiceTheReference() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        let scores = BenchmarkScores(groups: [.cpuSingle: 2_340, .cpuMulti: 1_000, .gpu: 3_100, .memory: 500], overall: nil)
        let scale = ScoreBar.scale(for: scores)
        XCTAssertEqual(scale, 3_500)
        let bars = VStack(spacing: PocketSpacing.s) {
            ForEach(BenchmarkScoreGroup.allCases) { group in
                if let value = scores.groups[group] { ScoreBar(group: group, score: value, change: 0.03, scale: scale) }
            }
        }
        .padding(24)
        try PageRenderHarness.render(bars, name: "score-bars-fast-mac", into: directory,
                                     variants: [PageRenderHarness.Variant(name: "light", width: 760, height: 220, dark: false),
                                                PageRenderHarness.Variant(name: "dark", width: 760, height: 220, dark: true)])
    }

    /// WCAG contrast of the page's small text, two ways. Pixels: each foreground drawn as a full-block glyph
    /// over its real background (the card surface, or a badge's 12 % tint on it), rendered into an sRGB bitmap and
    /// read back. Resolved: the same colors from `Color.resolve(in:)`, composited by hand.
    func testTextContrast() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        let panel = PocketTheme.panel
        let pairs: [(name: String, text: Color, fill: Color?, over: Color)] = [
            ("ChangeBadge success, plain tone", PocketTone.success.color, nil, panel),
            ("ChangeBadge warning, plain tone", PocketTone.warning.color, nil, panel),
            ("ChangeBadge neutral, plain tone", PocketTone.neutral.color, nil, panel),
            ("ChangeBadge success, readable", PocketTone.success.readableTextColor, nil, panel),
            ("ChangeBadge warning, readable", PocketTone.warning.readableTextColor, nil, panel),
            ("ChangeBadge neutral, readable", PocketTone.neutral.readableTextColor, nil, panel),
            ("StatusBadge warning", PocketTone.warning.readableTextColor, PocketTone.warning.color.opacity(0.12), panel),
            ("StatusBadge success", PocketTone.success.readableTextColor, PocketTone.success.color.opacity(0.12), panel),
            ("StatusBadge accent", PocketTone.accent.readableTextColor, PocketTone.accent.color.opacity(0.12), panel),
            ("StatusBadge neutral", PocketTone.neutral.readableTextColor, PocketTone.neutral.color.opacity(0.12), panel),
            ("Secondary caption on card", .secondary, nil, panel),
            ("Secondary caption on page", .secondary, nil, PocketTheme.background),
            ("Orange caption on card", .orange, nil, panel),
            // Large text (22 pt semibold and up): 3:1 is enough.
            ("Large: score in page tint", PocketPage.benchmark.tint, nil, panel),
            ("Large: stress tile CPU", BenchmarkCategory.cpu.tint, nil, panel),
            ("Large: stress tile GPU", BenchmarkCategory.gpu.tint, nil, panel),
            ("Large: stress tile memory", BenchmarkCategory.memory.tint, nil, panel),
            ("Large: stress tile temperature", .orange, nil, panel),
            ("Large: stress tile power", PocketTheme.power, nil, panel),
            // Result tables, disk figures and the score explanation.
            ("Quiet caption on card", PocketTone.neutral.readableTextColor, nil, panel),
            ("Quiet caption on page", PocketTone.neutral.readableTextColor, nil, PocketTheme.background),
            ("Quiet caption on explanation flow", PocketTone.neutral.readableTextColor, PocketTone.neutral.readableTextColor.opacity(0.08), panel),
            ("Nasıl hesaplanır? button", PocketTone.accent.readableTextColor, PocketTone.accent.color.opacity(0.12), panel),
            ("Verdict Yetmez badge", PocketTone.critical.readableTextColor, PocketTone.critical.color.opacity(0.12), panel),
            ("UI: reference tick", Color.primary.opacity(0.55), nil, panel),
            ("UI: meter memory fill", BenchmarkCategory.memory.tint, nil, panel),
            ("UI: meter disk fill", BenchmarkCategory.disk.tint, nil, panel),
            ("Reference: disk green #22A55B", PocketTheme.disk, nil, panel),
        ]
        let swatch: CGFloat = 24
        let sheet = VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                let background = ZStack { Rectangle().fill(pair.over); Rectangle().fill(pair.fill ?? .clear) }
                HStack(spacing: 0) {
                    background.frame(width: swatch, height: swatch)
                    Text(verbatim: "\u{2588}").font(.system(size: 72)).foregroundStyle(pair.text)
                        .frame(width: swatch, height: swatch).clipped().background(background)
                }
            }
        }
        var lines = ["pair | light pixels | light resolved | dark pixels | dark resolved"]
        var results = Array(repeating: [Double](), count: pairs.count)
        for dark in [false, true] {
            let bitmap = try Self.renderSRGB(sheet, width: swatch * 2, height: swatch * CGFloat(pairs.count), dark: dark)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: directory.appendingPathComponent("contrast-swatches-\(dark ? "dark" : "light").png"))
            var environment = EnvironmentValues()
            environment.colorScheme = dark ? .dark : .light
            for (index, pair) in pairs.enumerated() {
                let y = Int(CGFloat(index) * swatch + swatch / 2)
                let pixelRatio = Self.contrast(Self.pixel(bitmap, x: Int(swatch * 1.5), y: y), Self.pixel(bitmap, x: Int(swatch / 2), y: y))
                let surface = Self.resolved(pair.over, environment)
                let behind = pair.fill.map { Self.over(Self.resolved($0, environment), surface) } ?? surface
                let resolvedRatio = Self.contrast(Self.over(Self.resolved(pair.text, environment), behind), behind)
                results[index] += [pixelRatio, resolvedRatio]
            }
        }
        for (index, pair) in pairs.enumerated() {
            lines.append("\(pair.name) | " + results[index].map { String(format: "%.2f", $0) }.joined(separator: " | "))
        }
        // The bitmap really is sRGB: a known sRGB color reads back as its hex value.
        let reference = Self.pixel(try Self.renderSRGB(sheet, width: swatch * 2, height: swatch * CGFloat(pairs.count), dark: false),
                                   x: Int(swatch * 1.5), y: Int(CGFloat(pairs.count - 1) * swatch + swatch / 2))
        XCTAssertEqual(reference.0, 0x22 / 255, accuracy: 0.01)
        XCTAssertEqual(reference.1, 0xA5 / 255, accuracy: 0.01)
        let text = lines.joined(separator: "\n")
        try text.write(to: directory.appendingPathComponent("contrast.txt"), atomically: true, encoding: .utf8)
        print(text)
    }

    // MARK: Helpers

    /// A model over a scratch copy of the development build's history: the test process counts as the release
    /// app, whose folder has none, and the real file must never be written.
    private static func modelOverHistoryCopy() async throws -> BenchmarkModel {
        let source = URL.applicationSupportDirectory.appending(path: "MacPocket Dev/benchmark-history.json")
        guard FileManager.default.fileExists(atPath: source.path) else { throw XCTSkip("No development-build benchmark history to show.") }
        let copy = FileManager.default.temporaryDirectory.appending(path: "benchmark-history-\(UUID().uuidString).json")
        try FileManager.default.copyItem(at: source, to: copy)
        let benchmark = BenchmarkModel(store: BenchmarkHistoryStore(url: copy))
        benchmark.appear()
        let deadline = Date().addingTimeInterval(15)
        while benchmark.history.isEmpty || benchmark.volumes.isEmpty, Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(benchmark.history.isEmpty, "history did not load")
        return benchmark
    }

    /// Draws `content` in a window of the given appearance into a bitmap tagged sRGB, so pixel values are sRGB
    /// values whatever the display's profile (the harness's PNGs carry the display's).
    private static func renderSRGB<Content: View>(_ content: Content, width: CGFloat, height: CGFloat, dark: Bool) throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: content.frame(width: width, height: height, alignment: .topLeading))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(height), bitsPerSample: 8,
                                                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB,
                                                    bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }

    private static func pixel(_ bitmap: NSBitmapImageRep, x: Int, y: Int) -> (Double, Double, Double) {
        let color = bitmap.colorAt(x: x, y: y) ?? .black
        return (Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent))
    }

    private static func resolved(_ color: Color, _ environment: EnvironmentValues) -> (Double, Double, Double, Double) {
        let value = color.resolve(in: environment)
        return (Double(value.red), Double(value.green), Double(value.blue), Double(value.opacity))
    }

    /// `top` composited over an opaque `bottom`, in sRGB as the window server does.
    private static func over(_ top: (Double, Double, Double, Double), _ bottom: (Double, Double, Double, Double)) -> (Double, Double, Double, Double) {
        let a = top.3
        return (top.0 * a + bottom.0 * (1 - a), top.1 * a + bottom.1 * (1 - a), top.2 * a + bottom.2 * (1 - a), 1)
    }

    private static func contrast(_ a: (Double, Double, Double, Double), _ b: (Double, Double, Double, Double)) -> Double {
        contrast((a.0, a.1, a.2), (b.0, b.1, b.2))
    }

    static func luminance(_ rgb: (Double, Double, Double)) -> Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(rgb.0) + 0.7152 * linear(rgb.1) + 0.0722 * linear(rgb.2)
    }

    static func contrast(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}
