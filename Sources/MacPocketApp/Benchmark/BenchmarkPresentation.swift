import MacPocketBenchmark
import MacPocketCore
import MacPocketUI
import SwiftUI

extension BenchmarkCategory {
    var title: String {
        switch self {
        case .cpu: String(localized: "İşlemci")
        case .gpu: String(localized: "GPU")
        case .memory: String(localized: "Bellek")
        case .disk: String(localized: "Disk")
        }
    }

    var detail: String {
        switch self {
        case .cpu: String(localized: "CoreMark, LZFSE sıkıştırma ve SHA-256; tek çekirdek ve tüm çekirdekler")
        case .gpu: String(localized: "FP32/FP16 hesaplama, bellek bant genişliği ve matris çarpımı (Metal)")
        case .memory: String(localized: "STREAM yöntemiyle bant genişliği ve rastgele erişim gecikmesi")
        case .disk: String(localized: "CrystalDiskMark profilleri: sıralı ve rastgele okuma/yazma")
        }
    }

    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "rectangle.3.group"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        }
    }

    var tint: Color {
        switch self {
        case .cpu: Color(hex: 0x00A6C8)
        case .gpu: Color(hex: 0xFF6B3D)
        case .memory: PocketTheme.memory
        case .disk: PocketTheme.disk
        }
    }
}

extension BenchmarkScoreGroup {
    var title: String {
        switch self {
        case .cpuSingle: String(localized: "Tek Çekirdek")
        case .cpuMulti: String(localized: "Çok Çekirdek")
        case .gpu: String(localized: "GPU")
        case .memory: String(localized: "Bellek")
        case .disk: String(localized: "Disk")
        }
    }

    var tint: Color { category.tint }
    var symbol: String { self == .cpuMulti ? "square.grid.2x2" : category.symbol }
}

extension BenchmarkTestID {
    var title: String {
        if let profile = DiskTestProfile.profile(for: self) {
            return profile.read == self ? String(localized: "\(profile.label) okuma") : String(localized: "\(profile.label) yazma")
        }
        switch self {
        case .coreMarkSingle: return String(localized: "CoreMark · tek çekirdek")
        case .coreMarkMulti: return String(localized: "CoreMark · tüm çekirdekler")
        case .compressionSingle: return String(localized: "LZFSE sıkıştırma · tek çekirdek")
        case .compressionMulti: return String(localized: "LZFSE sıkıştırma · tüm çekirdekler")
        case .hashSingle: return String(localized: "SHA-256 · tek çekirdek")
        case .hashMulti: return String(localized: "SHA-256 · tüm çekirdekler")
        case .gpuFP32: return String(localized: "FP32 hesaplama")
        case .gpuFP16: return String(localized: "FP16 hesaplama")
        case .gpuBandwidth: return String(localized: "GPU bellek bant genişliği")
        case .gpuMatrix: return String(localized: "Matris çarpımı (SGEMM)")
        case .memoryCopy: return String(localized: "STREAM Copy")
        case .memoryScale: return String(localized: "STREAM Scale")
        case .memoryAdd: return String(localized: "STREAM Add")
        case .memoryTriad: return String(localized: "STREAM Triad")
        case .memoryTriadSingle: return String(localized: "Triad · tek çekirdek")
        case .memoryLatency: return String(localized: "Rastgele erişim gecikmesi")
        default: return rawValue
        }
    }

    /// What the number means, for the row's help tag.
    var explanation: String {
        switch self {
        case .coreMarkSingle, .coreMarkMulti:
            String(localized: "EEMBC CoreMark 1.0, değiştirilmemiş kaynak; saniyedeki iterasyon. Dünyada yayımlanan CoreMark sonuçlarıyla doğrudan karşılaştırılabilir.")
        case .compressionSingle, .compressionMulti:
            String(localized: "Metin benzeri veriyi Apple’ın LZFSE algoritmasıyla sıkıştırma hızı (girdi MB/s).")
        case .hashSingle, .hashMulti:
            String(localized: "SHA-256 özet hesaplama hızı; dosya doğrulama ve imzalamadaki yükü temsil eder.")
        case .gpuFP32, .gpuFP16:
            String(localized: "GPU’nun saniyede yaptığı çarp-topla işlemi (TFLOPS); GPU’nun teorik değeriyle (çekirdek × ALU × 2 × saat hızı) karşılaştırılabilir.")
        case .gpuBandwidth: String(localized: "GPU’nun birleşik belleği okuyup yazma hızı (okuma + yazma).")
        case .gpuMatrix: String(localized: "Metal Performance Shaders ile 4096×4096 tek hassasiyetli matris çarpımı; makine öğrenmesi yükünü temsil eder.")
        case .memoryCopy, .memoryScale, .memoryAdd, .memoryTriad:
            String(localized: "John McCalpin’in STREAM yöntemi: önbellekten çok büyük diziler, tüm performans çekirdekleri, en iyi deneme. Yayımlanan STREAM sonuçlarıyla aynı birim.")
        case .memoryTriadSingle: String(localized: "STREAM Triad’in tek çekirdekteki hızı.")
        case .memoryLatency: String(localized: "Önbelleği atlayan rastgele bir okumanın bekleme süresi; düşük olan iyidir.")
        default:
            String(localized: "CrystalDiskMark’ın profil adı ve blok boyutu; kuyruk derinliği eşzamanlı isteklerle taklit edilir. macOS önbelleği atlanır, yazmalar diske işlenir.")
        }
    }
}

extension BenchmarkUnit {
    var symbol: String {
        switch self {
        case .iterationsPerSecond: String(localized: "iter/sn")
        case .megabytesPerSecond: "MB/s"
        case .gigabytesPerSecond: "GB/s"
        case .teraflops: "TFLOPS"
        case .nanoseconds: "ns"
        }
    }
}

@MainActor
enum BenchmarkFormat {
    /// The number alone, with as many decimals as the unit's typical size deserves.
    static func number(_ value: Double, unit: BenchmarkUnit) -> String {
        let digits: Int
        switch unit {
        case .iterationsPerSecond: digits = 0
        case .megabytesPerSecond: digits = value >= 1_000 ? 0 : value >= 100 ? 1 : 2
        case .gigabytesPerSecond, .nanoseconds: digits = value >= 100 ? 0 : 1
        case .teraflops: digits = 2
        }
        return grouped(value, digits: digits)
    }

    /// Locale-aware with thousands separators: "31.069", "5.685", "7,56".
    static func grouped(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).grouping(.automatic).locale(pocketLocale))
    }

    static func value(_ measurement: BenchmarkMeasurement) -> String {
        number(measurement.value, unit: measurement.test.unit) + " " + measurement.test.unit.symbol
    }

    static func score(_ value: Int?) -> String {
        guard let value else { return "—" }
        return value.formatted(.number.grouping(.automatic))
    }

    /// "+%4,2" in Turkish, "+4.2%" in English.
    static func change(_ fraction: Double) -> String {
        let percent = fraction * 100
        let digits = abs(percent) < 10 ? 1 : 0
        let sign = percent >= 0 ? "+" : "−", number = MenuBarFormatter.number(abs(percent), fractionDigits: digits)
        return Locale.current.language.languageCode == .turkish ? sign + "%" + number : sign + number + "%"
    }

    /// Test file sizes are powers of two: "256 MiB", "1 GiB", "4 GiB".
    static func binarySize(_ bytes: Int64) -> String {
        bytes >= 1 << 30 ? MenuBarFormatter.number(Double(bytes) / Double(1 << 30), fractionDigits: 0) + " GiB"
            : MenuBarFormatter.number(Double(bytes) / Double(1 << 20), fractionDigits: 0) + " MiB"
    }

    static func iops(_ value: Double) -> String {
        grouped(value, digits: 0) + " IOPS"
    }

    /// A running clock: "2:05", or "45 sn" under a minute.
    static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return total >= 60 ? String(format: "%d:%02d", total / 60, total % 60) : String(localized: "\(total) sn")
    }

    /// A length inside a sentence: "2 dk 14 sn" (a clock's "2:14" reads as a time of day). Estimates of a
    /// minute or more round up to whole minutes; seconds there would be false precision.
    static func spokenDuration(_ seconds: Double, estimate: Bool = false) -> String {
        var total = max(0, seconds.rounded())
        if estimate, total >= 60 { total = (total / 60).rounded(.up) * 60 }
        return Duration.seconds(total).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
    }

    static func thermal(_ state: String) -> String { pocketThermalTitle(state) }

    static func device(_ device: BenchmarkDevice) -> String {
        var parts = [device.chip, String(localized: "\(device.performanceCores)P + \(device.efficiencyCores)E çekirdek")]
        if let cores = device.gpuCores { parts.append(String(localized: "\(cores) çekirdekli GPU")) }
        parts.append(pocketBytes(device.memoryBytes))
        parts.append("macOS \(device.systemVersion)")
        return parts.joined(separator: " · ")
    }

    private static func diskLines(_ target: BenchmarkDiskTarget) -> [String] {
        var lines = [String(localized: "Disk: \(target.volumeName), \(binarySize(target.fileSizeBytes)) test dosyası")]
        if let connection = target.connection {
            var parts = [connection.interfaceTitle]
            if let enclosure = connection.enclosureName { parts.append(enclosure) }
            if let model = connection.deviceModel { parts.append(model) }
            if let link = connection.negotiatedLink { parts.append(String(localized: "bağlantı \(link.label)")) }
            if let maximum = connection.deviceMaximumLink, maximum != connection.negotiatedLink {
                parts.append(String(localized: "disk \(maximum.label) destekler"))
            }
            lines.append("  " + parts.joined(separator: " · "))
            if let explanation = connection.bottleneckExplanation { lines.append("  " + explanation) }
        }
        return lines
    }

    /// A plain-text report for pasting into a forum post or an issue.
    static func summary(_ result: BenchmarkResult) -> String {
        let scores = BenchmarkScoring.scores(for: result)
        var lines = ["MacPocket Benchmark v\(result.suiteVersion) — \(result.date.formatted(date: .abbreviated, time: .shortened))",
                     device(result.device)]
        if let overall = scores.overall { lines.append(String(localized: "MacPocket Puanı: \(score(overall))")) }
        let groups = BenchmarkScoreGroup.allCases.compactMap { group in scores.groups[group].map { "\(group.title) \(score($0))" } }
        if !groups.isEmpty { lines.append(groups.joined(separator: " · ")) }
        for category in result.categories {
            lines.append("")
            lines.append(category.title)
            for measurement in result.measurements where measurement.test.category == category {
                var line = "  \(measurement.test.title): \(value(measurement))"
                if let operations = measurement.iops { line += " (\(iops(operations)))" }
                lines.append(line)
            }
        }
        if let disk = result.diskTarget { lines += diskLines(disk) }
        for run in result.additionalDisks ?? [] {
            lines.append("")
            lines.append(String(localized: "Disk · \(run.target.volumeName)"))
            for measurement in run.measurements {
                var line = "  \(measurement.test.title): \(value(measurement))"
                if let operations = measurement.iops { line += " (\(iops(operations)))" }
                lines.append(line)
            }
            lines += diskLines(run.target)
        }
        let standard = result.measurements.compactMap(\.standardReport)
        if !standard.isEmpty {
            lines.append("")
            lines += standard
        }
        let notes = conditionNotes(result.conditions)
        if !notes.isEmpty {
            lines.append("")
            lines.append(String(localized: "Not: Bu koşullar sonuçları düşürmüş olabilir: \(notes.joined(separator: ", "))."))
        }
        return lines.joined(separator: "\n")
    }

    /// The notification sent when a run ends while MacPocket is in the background.
    static func completionNotice(for result: BenchmarkResult) -> (title: String, body: String) {
        let scores = BenchmarkScoring.scores(for: result)
        var body = scores.overall.map { String(localized: "MacPocket Puanı: \(score($0))") }
            ?? BenchmarkScoreGroup.allCases.compactMap { group in scores.groups[group].map { "\(group.title) \(score($0))" } }.joined(separator: " · ")
        let notes = conditionNotes(result.conditions)
        if !notes.isEmpty { body += "\n" + String(localized: "Not: Bu koşullar sonuçları düşürmüş olabilir: \(notes.joined(separator: ", "))." ) }
        return (String(localized: "Performans testi bitti"), body)
    }

    /// The notification body for a stress run: how it ended, then the lowest stability among the workloads.
    static func stressNotice(_ summary: StressSummary, plan: StressTestPlan) -> String {
        stressNotice(StressRecord(date: .now, summary: summary, plan: plan, peakCelsius: nil))
    }

    /// How a run ended in one line: "Tamamlandı · 5 dk · kararlılık %97,2 · 2 hatalı okuma".
    static func stressNotice(_ record: StressRecord) -> String {
        let duration = spokenDuration(record.seconds)
        let ending = switch record.reason {
        case .completed: String(localized: "Tamamlandı · \(duration)")
        case .stoppedByUser: String(localized: "\(duration) sonra durduruldu")
        case .thermalCritical: String(localized: "Kritik ısı: \(duration) sonra durdu")
        case .memoryPressure: String(localized: "Bellek baskısı: \(duration) sonra durdu")
        case .lowBattery: String(localized: "Pil azaldı: \(duration) sonra durdu")
        case .memoryPressureAtStart: String(localized: "Bellek baskısı nedeniyle başlamadı")
        case .failed: String(localized: "Test başlatılamadı")
        }
        var parts = [ending]
        if let lowest = record.lowestStability { parts.append(String(localized: "kararlılık \(pocketPercent(lowest * 100, decimals: true))")) }
        if record.memory, record.memoryErrors > 0 { parts.append(String(localized: "\(record.memoryErrors) hatalı okuma")) }
        return parts.joined(separator: " · ")
    }

    /// The copied summary of a stress run: when, what ran, how it ended, each stability, memory errors and the
    /// hottest reading.
    static func stressReport(_ record: StressRecord) -> String {
        let date = record.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(pocketLocale))
        let workloads: [(BenchmarkCategory, Bool, Double?)] = [(.cpu, record.cpu, record.cpuStability),
                                                               (.gpu, record.gpu, record.gpuStability),
                                                               (.memory, record.memory, record.memoryStability)]
        let ran = workloads.filter(\.1)
        var lines = [String(localized: "MacPocket stres testi · \(date)"), stressNotice(record)]
        for (category, _, stability) in ran {
            let value = stability.map { pocketPercent($0 * 100, decimals: true) } ?? "—"
            lines.append(String(localized: "\(category.title) kararlılığı: \(value)"))
        }
        if record.memory { lines.append(String(localized: "Hatalı okuma: \(record.memoryErrors)")) }
        if let peak = record.peakCelsius {
            lines.append(String(localized: "En sıcak sensör: \(MenuBarFormatter.number(peak, fractionDigits: 0)) °C"))
        }
        return lines.joined(separator: "\n")
    }

    /// The conditions present during a run that can lower its results, each as a short phrase.
    static func conditionNotes(_ conditions: BenchmarkConditions) -> [String] {
        var notes: [String] = []
        if conditions.powerSource == .battery { notes.append(String(localized: "pille ölçüldü")) }
        if conditions.lowPowerMode { notes.append(String(localized: "Düşük Güç Modu açıktı")) }
        let hot = ["serious", "critical"]
        if let state = [conditions.thermalStateAtEnd, conditions.thermalStateAtStart].first(where: hot.contains) {
            notes.append(String(localized: "ısı durumu: \(thermal(state))"))
        }
        if conditions.underMemoryPressure { notes.append(String(localized: "bellek baskısı vardı")) }
        return notes
    }
}

extension BenchmarkTestID {
    /// What the test stands for in everyday use, one short line under its name. Disk tests have their
    /// profile's plain title instead.
    var meaning: String? {
        switch self {
        case .coreMarkSingle: String(localized: "Tek işin hızı: uygulama açılışı, arayüzün tepkisi")
        case .coreMarkMulti: String(localized: "Bütün çekirdekler birlikte: derleme, dışa aktarma")
        case .compressionSingle: String(localized: "Arşiv oluşturma ve açma, tek dosya")
        case .compressionMulti: String(localized: "Çok dosyayı aynı anda sıkıştırma")
        case .hashSingle: String(localized: "Dosya doğrulama, indirme kontrolü, imzalama")
        case .hashMulti: String(localized: "Toplu doğrulama, yedek bütünlük kontrolü")
        case .gpuFP32: String(localized: "GPU’nun ham hesap gücü: 3B, efekt, oyun")
        case .gpuFP16: String(localized: "Yarım hassasiyet: fotoğraf filtreleri, yapay zekâ")
        case .gpuBandwidth: String(localized: "Büyük doku ve video karelerini taşıma hızı")
        case .gpuMatrix: String(localized: "Makine öğrenmesinin temel işlemi")
        case .memoryCopy: String(localized: "Büyük veriyi bellekte bir yerden ötekine taşıma")
        case .memoryScale: String(localized: "Taşırken her değeri çarpma")
        case .memoryAdd: String(localized: "İki diziyi toplayıp yazma")
        case .memoryTriad: String(localized: "Bilimsel hesapların tipik bellek yükü")
        case .memoryTriadSingle: String(localized: "Tek çekirdeğin bellekten çekebildiği")
        case .memoryLatency: String(localized: "Dağınık bir veriye ulaşma süresi; düşük olan iyi")
        default: nil
        }
    }
}

extension BenchmarkMeasurement {
    /// The result as a percentage of the reference Mac's, 100 = the same; for latency a lower time gives a
    /// higher percentage, as in the score. Nil for a disk measured with another file size than the reference's:
    /// a small file lands in the drive's cache and would read as a faster drive.
    func percentOfReference(diskFileSize: Int64?) -> Double? {
        if test.category == .disk, let diskFileSize, diskFileSize != DiskBenchmark.defaultFileSize { return nil }
        return BenchmarkScoring.score(self).map { $0 / BenchmarkScoring.referenceScore * 100 }
    }
}

/// The numbers behind "Nasıl hesaplanır?": one test of the shown result scored step by step, its group, and
/// the overall score. Every number comes from `BenchmarkScoring`, so the example can't drift from the score.
struct ScoreExplanation: Equatable {
    struct TestStep: Equatable {
        let test: BenchmarkTestID
        let measured: Double
        let reference: Double
        /// Already turned around for a lower-is-better test.
        let ratio: Double
        let points: Int
    }

    struct GroupStep: Equatable {
        let group: BenchmarkScoreGroup
        let testPoints: [Int]
        let score: Int
    }

    struct Tally: Equatable {
        let group: BenchmarkScoreGroup
        let testCount: Int
        let score: Int?
    }

    let example: TestStep?
    let exampleGroup: GroupStep?
    /// The groups of the overall score, in its order, with how many tests each had in this run.
    let overallGroups: [Tally]
    let overall: Int?
    /// Nil when the run had no disk test; a nil score inside means the disk ran unscored.
    let disk: Tally?

    init(result: BenchmarkResult) {
        let scores = BenchmarkScoring.scores(for: result)
        let scored = { (group: BenchmarkScoreGroup) in
            result.measurements.filter { $0.test.scoreGroup == group }.compactMap { measurement in
                BenchmarkScoring.score(measurement).map { (measurement, $0) }
            }
        }
        let exampleGroup = BenchmarkScoring.overallGroups.first { !scored($0).isEmpty && scores.groups[$0] != nil }
        if let exampleGroup, let groupScore = scores.groups[exampleGroup] {
            let tests = scored(exampleGroup)
            let (measurement, points) = tests[0]
            example = BenchmarkScoring.reference(for: measurement.test).map {
                TestStep(test: measurement.test, measured: measurement.value, reference: $0,
                         ratio: points / BenchmarkScoring.referenceScore, points: Int(points.rounded()))
            }
            self.exampleGroup = GroupStep(group: exampleGroup, testPoints: tests.map { Int($0.1.rounded()) }, score: groupScore)
        } else {
            example = nil
            self.exampleGroup = nil
        }
        overallGroups = BenchmarkScoring.overallGroups.map { group in
            Tally(group: group, testCount: result.measurements.filter { $0.test.scoreGroup == group }.count, score: scores.groups[group])
        }
        overall = scores.overall
        let diskTests = result.measurements.filter { $0.test.category == .disk }.count
        disk = diskTests > 0 ? Tally(group: .disk, testCount: diskTests, score: scores.groups[.disk]) : nil
    }
}

/// "Bu disk ne kaldırır?": whether a drive's single-stream speed keeps up with common ProRes formats.
/// Playback and editing read one stream, so they are held against sequential read at queue depth 1; recording
/// and export write one, held against sequential write.
enum DiskVideoFit {
    struct Format: Equatable {
        let name: String
        let resolution: String
        /// Apple ProRes White Paper (April 2022), "Target Data Rates".
        let megabitsPerSecond: Double
        var megabytesPerSecond: Double { megabitsPerSecond / 8 }
    }

    static let formats = [
        Format(name: "4K ProRes 422 HQ · 30p", resolution: "3840×2160", megabitsPerSecond: 884),
        Format(name: "4K ProRes 422 HQ · 60p", resolution: "3840×2160", megabitsPerSecond: 1_768),
        Format(name: "8K ProRes 422 HQ · 30p", resolution: "8192×4320", megabitsPerSecond: 3_771),
        Format(name: "8K ProRes 422 HQ · 60p", resolution: "8192×4320", megabitsPerSecond: 7_542),
        Format(name: "8K ProRes 4444 XQ · 60p", resolution: "8192×4320", megabitsPerSecond: 16_970),
    ]

    static let playbackTest = BenchmarkTestID.diskSequentialQ1Read
    static let recordingTest = BenchmarkTestID.diskSequentialQ1Write

    /// Headroom asked for before a format counts as comfortable: a drive running at its measured limit
    /// drops frames once anything else touches it.
    static let comfortableRatio = 1.5
    /// Above this the ratio says nothing a "Rahat" doesn't.
    static let ratioShownBelow = 3.0

    enum Verdict: Equatable {
        case comfortable, borderline, insufficient
    }

    struct Fit: Equatable {
        let verdict: Verdict
        /// Measured speed ÷ required speed.
        let ratio: Double
        /// One decimal, rounded down, so 1.49 never shows as "1.5×" beside "Sınırda".
        var shownRatio: Double { (ratio * 10).rounded(.down) / 10 }
    }

    static func fit(measured: Double, required: Double) -> Fit? {
        guard measured.isFinite, measured > 0, required > 0 else { return nil }
        let ratio = measured / required
        let verdict: Verdict = ratio >= comfortableRatio ? .comfortable : ratio >= 1 ? .borderline : .insufficient
        return Fit(verdict: verdict, ratio: ratio)
    }
}
