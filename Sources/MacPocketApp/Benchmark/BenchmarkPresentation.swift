import MacPocketBenchmark
import MacPocketCore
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
        value.formatted(.number.precision(.fractionLength(digits)).grouping(.automatic))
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
        let duration = spokenDuration(summary.samples.last?.elapsed ?? 0)
        let ending = switch summary.reason {
        case .completed: String(localized: "Tamamlandı · \(duration)")
        case .stoppedByUser: String(localized: "\(duration) sonra durduruldu")
        case .thermalCritical: String(localized: "Kritik ısı: \(duration) sonra durdu")
        case .memoryPressure: String(localized: "Bellek baskısı: \(duration) sonra durdu")
        case .lowBattery: String(localized: "Pil azaldı: \(duration) sonra durdu")
        case .memoryPressureAtStart: String(localized: "Bellek baskısı nedeniyle başlamadı")
        case .failed: String(localized: "Test başlatılamadı")
        }
        var parts = [ending]
        let stabilities = [(plan.cpu, summary.cpuStability), (plan.gpu, summary.gpuStability), (plan.memory, summary.memoryStability)]
            .compactMap { used, value in used ? value : nil }
        if let lowest = stabilities.min() { parts.append(String(localized: "kararlılık \(pocketPercent(lowest * 100, decimals: true))")) }
        if plan.memory, summary.memoryErrors > 0 { parts.append(String(localized: "\(summary.memoryErrors) hatalı okuma")) }
        return parts.joined(separator: " · ")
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
