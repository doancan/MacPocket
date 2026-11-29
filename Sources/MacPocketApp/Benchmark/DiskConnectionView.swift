import MacPocketBenchmark
import MacPocketCore
import SwiftUI

extension DiskConnection {
    /// The interface in a few words: "Apple dahili SSD", "Thunderbolt 3", "USB 3.2 Gen 2 (10 Gb/s)".
    var interfaceTitle: String {
        switch bus {
        case .appleFabric: return String(localized: "Apple dahili SSD")
        case .usb: return usbLinkBitsPerSecond.map(Self.usbTitle) ?? "USB"
        case .sata: return "SATA"
        case .other: return isExternal ? String(localized: "Harici disk") : String(localized: "Dahili disk")
        case .pcie:
            if let thunderbolt { return thunderbolt.label }
            return isExternal ? String(localized: "Harici PCIe") : "PCIe"
        }
    }

    static func usbTitle(_ bitsPerSecond: Double) -> String {
        switch bitsPerSecond {
        case ..<1e9: return "USB 2.0 (480 Mb/s)"
        case ..<6e9: return "USB 3.2 Gen 1 (5 Gb/s)"
        case ..<15e9: return "USB 3.2 Gen 2 (10 Gb/s)"
        case ..<30e9: return "USB 3.2 Gen 2×2 (20 Gb/s)"
        default: return "USB4 (\(Int((bitsPerSecond / 1e9).rounded())) Gb/s)"
        }
    }

    var symbol: String {
        switch bus {
        case .appleFabric: "internaldrive.fill"
        case .usb: "cable.connector"
        case .pcie: thunderbolt != nil ? "bolt.horizontal.fill" : "externaldrive.fill"
        case .sata, .other: "externaldrive"
        }
    }

    /// One sentence on what holds the drive back, or nil when nothing below the drive itself does.
    var bottleneckExplanation: String? {
        guard let ceiling else { return nil }
        let limit = BenchmarkConnectionFormat.rate(ceiling.bytesPerSecond)
        switch ceiling.limit {
        case let .pcieLink(running, capable):
            if let slot = slotMaximumLink, slot.bytesPerSecond < capable.bytesPerSecond {
                return String(localized: "Disk \(capable.label) destekliyor, ama bağlı olduğu kutu veya köprü en fazla \(slot.label); bu yüzden \(running.label) hızında çalışıyor. Teorik sınır \(limit) (diskin kendi sınırı \(BenchmarkConnectionFormat.rate(capable.bytesPerSecond))).")
            }
            return String(localized: "Disk \(capable.label) destekliyor ama \(running.label) hızında çalışıyor. Teorik sınır \(limit).")
        case let .thunderboltTunnel(generation):
            return String(localized: "\(generation.label) PCIe tüneli en fazla \(limit) taşır; disk daha hızlı olsa da bu bağlantıyı aşamaz.")
        case let .usb(bitsPerSecond):
            return String(localized: "\(Self.usbTitle(bitsPerSecond)) bağlantı en fazla \(limit) taşır; disk bundan hızlıysa sınır bağlantıdır.")
        }
    }
}

enum BenchmarkConnectionFormat {
    /// In MB/s, like the disk results, so a ceiling and a measurement compare at a glance: "3.938 MB/s".
    static func rate(_ bytesPerSecond: Double) -> String {
        (bytesPerSecond / 1e6).formatted(.number.precision(.fractionLength(0)).grouping(.automatic)) + " MB/s"
    }
}

extension DiskTestProfile {
    /// What the profile stands for in everyday terms.
    var plainTitle: String {
        switch (sequential, queueDepth > 1) {
        case (true, true): String(localized: "Büyük dosya, yoğun")
        case (true, false): String(localized: "Büyük dosya")
        case (false, true): String(localized: "Küçük dosyalar, yoğun")
        case (false, false): String(localized: "Küçük dosyalar")
        }
    }
}

extension DiskConnection {
    /// One line answering "is this drive as fast as its connection allows, and if not, why".
    func verdict(measuredSequentialRead: Double?) -> String? {
        let share = measuredSequentialRead.flatMap { measured in
            // A measurement can't exceed the link; a share over 100 means the ceiling estimate is off, so cap it.
            linkBytesPerSecond.map { min(100, Int((measured * 1e6 / $0 * 100).rounded())) }
        }
        switch (share, ceiling?.limit) {
        case let (share?, .pcieLink(running, _)?):
            return String(localized: "Bağlantı sınırına göre %\(share) · sınır \(running.label)")
        case let (share?, .thunderboltTunnel(generation)?):
            return String(localized: "Bağlantı sınırına göre %\(share) · sınır \(generation.label)")
        case let (share?, .usb(bitsPerSecond)?):
            return String(localized: "Bağlantı sınırına göre %\(share) · sınır \(Self.usbTitle(bitsPerSecond))")
        case let (share?, nil):
            return String(localized: "Bağlantı sınırına göre %\(share) · darboğaz yok")
        case (nil, _):
            return bus == .appleFabric ? String(localized: "Dahili SSD · darboğaz yok") : nil
        }
    }
}

extension DiskConnection {
    /// Everything known about the link, for the info popover.
    func detailText(measuredSequentialRead: Double?) -> String {
        var lines: [String] = []
        if let model = deviceModel {
            lines.append(String(localized: "Disk: \(model)") + (deviceMaximumLink.map { " — \($0.label)" } ?? ""))
        }
        if let link = negotiatedLink {
            lines.append(String(localized: "Bağlantı: \(link.label)") + (slotMaximumLink.map { String(localized: " (port en fazla \($0.label))") } ?? ""))
        }
        if let ceiling = linkBytesPerSecond { lines.append(String(localized: "Teorik üst sınır: \(BenchmarkConnectionFormat.rate(ceiling))")) }
        if let measured = measuredSequentialRead {
            lines.append(String(localized: "Ölçülen sıralı okuma: \(BenchmarkConnectionFormat.rate(measured * 1e6))"))
        }
        if let explanation = bottleneckExplanation { lines += ["", explanation] }
        return lines.joined(separator: "\n")
    }
}

/// One line per drive: interface (and enclosure), a warning when the link holds the drive back, and the full
/// details behind an info button.
struct DiskConnectionSummary: View {
    let connection: DiskConnection
    /// Measured sequential read (MB/s), included in the details.
    var measuredSequentialRead: Double?

    var body: some View {
        HStack(spacing: PocketSpacing.xs) {
            Image(systemName: connection.symbol).foregroundStyle(BenchmarkCategory.disk.tint).font(.caption)
            Text(connection.interfaceTitle + (connection.enclosureName.map { " · \($0)" } ?? ""))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            if connection.bottleneckExplanation != nil {
                Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                    .accessibilityLabel(Text("Bağlantı diski yavaşlatıyor"))
            }
            InfoButton(text: connection.detailText(measuredSequentialRead: measuredSequentialRead)).font(.caption)
        }
        .accessibilityElement(children: .combine)
    }
}

extension DiskConnection {
    /// The connection as a few badges: interface, negotiated link, and whether the link holds the drive back.
    func badges(measuredSequentialRead: Double?) -> [(text: String, symbol: String, tint: Color)] {
        var badges: [(String, String, Color)] = [(interfaceTitle, symbol, BenchmarkCategory.disk.tint)]
        if let link = negotiatedLink { badges.append((link.label, "arrow.left.arrow.right", .secondary)) }
        if let measured = measuredSequentialRead, let link = linkBytesPerSecond, link > 0 {
            let share = min(100, Int((measured * 1e6 / link * 100).rounded()))
            badges.append((String(localized: "Bağlantının %\(share) kadarı"), "gauge.with.dots.needle.67percent", .secondary))
        }
        if let ceiling {
            let limit: String = switch ceiling.limit {
            case let .pcieLink(running, _): running.label
            case let .thunderboltTunnel(generation): generation.label
            case let .usb(bits): Self.usbTitle(bits)
            }
            badges.append((String(localized: "Darboğaz: \(limit)"), "exclamationmark.triangle.fill", .orange))
        } else if bus == .appleFabric || negotiatedLink != nil {
            badges.append((String(localized: "Darboğaz yok"), "checkmark.circle.fill", PocketTone.success.color))
        }
        return badges.map { (text: $0.0, symbol: $0.1, tint: $0.2) }
    }
}
