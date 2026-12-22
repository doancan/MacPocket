import MacPocketUI
import SwiftUI
import MacPocketCore

struct ResourceStrip: View {
    var model: PocketModel
    var body: some View {
        let system = model.system
        let volume = system?.volumes.first
        let usedMemory = system?.usedMemoryBytes
        ViewThatFits(in: .horizontal) {
            HStack(spacing: PocketSpacing.m) { tiles(system, volume, usedMemory) }
            Grid(horizontalSpacing: PocketSpacing.m, verticalSpacing: PocketSpacing.m) {
                let views = Array(0..<4)
                GridRow { tile(views[0], system, volume, usedMemory); tile(views[1], system, volume, usedMemory) }
                GridRow { tile(views[2], system, volume, usedMemory); tile(views[3], system, volume, usedMemory) }
            }
        }
    }

    @ViewBuilder private func tiles(_ system: SystemSnapshot?, _ volume: VolumeSnapshot?, _ usedMemory: UInt64?) -> some View {
        ForEach(0..<4, id: \.self) { tile($0, system, volume, usedMemory) }
    }

    @ViewBuilder private func tile(_ index: Int, _ system: SystemSnapshot?, _ volume: VolumeSnapshot?, _ usedMemory: UInt64?) -> some View {
        switch index {
        case 0:
            PocketMetricTile(title: "CPU", value: "\(system?.cpuTotalPercent.map { pocketPercent($0, decimals: true) } ?? "—")",
                             detail: system.map { "\($0.logicalCPUCount) mantıksal çekirdek" } ?? "Örnek bekleniyor",
                             icon: "cpu", color: PocketTheme.accent, history: model.samples.map(\.cpuTotal))
        case 1:
            PocketMetricTile(title: "Bellek", value: "\(usedMemory.map(pocketBytes) ?? "—")",
                             detail: system.map { "\(pocketBytes($0.physicalMemoryBytes)) fiziksel · Sıkıştırılmış \(pocketBytes($0.compressedMemoryBytes))" } ?? "Örnek bekleniyor",
                             icon: "memorychip", color: PocketTheme.memory,
                             history: model.samples.compactMap(\.memoryUsedFraction).map { $0 * 100 })
        case 2:
            let diskLevel = volume.map { SystemHealth.diskLevel(availableBytes: $0.availableBytes, totalBytes: $0.totalBytes) }
            PocketMetricTile(title: "Disk · Boş", value: "\(volume.map { pocketDiskBytes($0.availableBytes) } ?? "—")",
                             detail: "\(volume.map { volume in [String(localized: "\(volume.name) · \(pocketDiskBytes(volume.totalBytes)) toplam"), pocketDiskLevelNote(diskLevel)].compactMap { $0 }.joined(separator: " · ") } ?? "—")",
                             icon: "internaldrive", color: pocketStatusColor(diskLevel, tint: PocketTheme.disk))
        default:
            PocketMetricTile(title: "Termal durum", value: "\(pocketThermalTitle(system?.thermalState))",
                             detail: "Güç: \(pocketPowerSourceTitle(system?.power.source))",
                             icon: "thermometer.medium", color: pocketThermalTone(system?.thermalState).color)
        }
    }
}
