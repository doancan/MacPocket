import MacPocketCore
import SwiftUI

/// Memory and swap as one card: on the left a donut of Activity Monitor's components and a tank filled to the swap in use; on the right the figures. Nothing moves.
struct MemorySwapCard: View {
    let system: SystemSnapshot?
    let cleaner: MemoryCleaner
    /// Takes a fresh reading (after refreshing the monitor) of the cached and free memory.
    let read: MemoryCleaner.Reading
    /// Opens the Görev Yöneticisi tab sorted by memory.
    let openProcessesByMemory: () -> Void
    @State private var confirmCleaning = false
    /// The card's own width: the donut sits beside the figures from this width up and above them below it.
    @State private var width: CGFloat = 900
    private static let sideBySideWidth: CGFloat = 640

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Bellek ve swap", icon: "memorychip") {
                if let system { Text("\(pocketBytes(system.physicalMemoryBytes)) fiziksel").monospacedDigit() }
            }
            if let system {
                let parts = MemoryBreakdown.parts(of: system)
                if width >= Self.sideBySideWidth {
                    HStack(alignment: .center, spacing: PocketSpacing.xl) {
                        visuals(system, parts)
                        Divider()
                        info(system, parts)
                    }
                } else {
                    VStack(spacing: PocketSpacing.l) { visuals(system, parts); info(system, parts) }
                }
            } else {
                PocketProgressRow(message: "Bellek örneği bekleniyor…")
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .pocketCard()
    }

    // MARK: - Visuals

    private func visuals(_ system: SystemSnapshot, _ parts: [MemoryBreakdown.Part]) -> some View {
        HStack(alignment: .center, spacing: PocketSpacing.xl) {
            MemoryDonut(parts: parts, physical: system.physicalMemoryBytes)
                .frame(width: 168, height: 168)
            if let total = system.swapTotalBytes, total > 0, let used = system.swapUsedBytes {
                SwapTank(used: used, total: total)
                    .frame(width: 76, height: 128)
            }
        }
    }

    // MARK: - Cleaning

    /// Advanced cleaning, kept honest: macOS manages memory itself, so the only thing that can be cleared is the file
    /// cache (`purge`, through the existing Bakım task). The advice follows the kernel's pressure.
    private func cleaning(_ system: SystemSnapshot) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Divider()
            Text("Bellek temizleme").font(.subheadline.weight(.semibold))
            Text(adviceText(MemoryCleaningAdvice(pressureLevel: system.memoryPressureLevel), cached: system.cachedFilesBytes))
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: PocketSpacing.m) {
                Button { confirmCleaning = true } label: { Label("Önbelleği Boşalt…", systemImage: "wind") }
                    .disabled(cleaner.isRunning)
                    .help("Önbellekteki dosyaların tuttuğu belleği serbest bırakır (yönetici parolası ister)")
                Button { openProcessesByMemory() } label: { Label("Belleğe Göre Süreçler", systemImage: "list.number") }
                    .help("Görev Yöneticisi’ni belleğe göre sıralı aç")
                if cleaner.isRunning { ProgressView().controlSize(.small) }
            }
            result
        }
        .confirmationDialog("Önbellek boşaltılsın mı?", isPresented: $confirmCleaning) {
            Button("Boşalt") { Task { await cleaner.clean(read: read) } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Yönetici parolası istenir. Önbellekteki dosyalar gerektiğinde diskten yeniden okunur, bu yüzden uygulamalar bir süre yavaş açılabilir. Uygulama, wired ve sıkıştırılmış belleğe dokunulmaz.")
        }
    }

    private func adviceText(_ advice: MemoryCleaningAdvice, cached: UInt64?) -> LocalizedStringKey {
        switch advice {
        case .notNeeded: "Bellek baskısı normal: macOS belleği kendisi yönetir, temizlemen gerekmez. Önbelleği boşaltmak yalnızca geçici bir rahatlama sağlar."
        case .closeApplications: "Bellek baskısı yükseldi. Önbelleği boşaltmak bunu çözmez, belleği uygulamalar tutuyor: belleğe göre sıralı listeden en çok kullananları kapat."
        case .unknown: "Önbelleği boşaltmak geçicidir; sıkıştırılmış belleği ve swap’ı yalnızca uygulamaları kapatmak azaltır."
        }
    }

    @ViewBuilder private var result: some View {
        switch cleaner.state {
        case .idle, .running: EmptyView()
        case let .finished(report):
            if let report {
                if report.cachedFreedBytes > 0 {
                    PocketMessage("\(pocketBytes(report.cachedFreedBytes)) önbellek boşaltıldı; boş bellek \(pocketBytes(report.freeGainedBytes)) arttı.", tone: .success)
                } else {
                    PocketMessage("Boşaltılacak önemli bir önbellek yoktu.", tone: .neutral)
                }
            } else {
                PocketMessage("Önbellek boşaltıldı; etkisi ölçülemedi.", tone: .neutral)
            }
        case let .notRun(reason): PocketMessage(reason, tone: .neutral)
        case let .failed(message): PocketMessage(message, tone: .warning)
        }
    }

    // MARK: - Figures

    private func info(_ system: SystemSnapshot, _ parts: [MemoryBreakdown.Part]) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            Grid(alignment: .leading, horizontalSpacing: PocketSpacing.l, verticalSpacing: PocketSpacing.s) {
                ForEach(parts, id: \.title) { part in
                    GridRow {
                        Label { Text(part.title) } icon: { Circle().fill(part.color).frame(width: 9, height: 9) }
                        Text(pocketBytes(part.bytes)).monospacedDigit().gridColumnAlignment(.trailing)
                    }
                }
                Divider().gridCellColumns(2)
                if let level = system.memoryPressureLevel {
                    GridRow {
                        Text("Bellek baskısı").foregroundStyle(.secondary)
                        Label(MemoryBreakdown.pressureTitle(level), systemImage: "circle.fill")
                            .labelStyle(PressureLabelStyle(color: MemoryBreakdown.pressureTone(level).color))
                            .gridColumnAlignment(.trailing)
                    }
                }
                if let swap = system.swapUsedBytes {
                    GridRow {
                        Text("Swap kullanımı").foregroundStyle(.secondary)
                        Text(system.swapTotalBytes.map { "\(pocketBytes(swap)) / \(pocketBytes($0))" } ?? pocketBytes(swap))
                            .monospacedDigit().gridColumnAlignment(.trailing)
                    }
                }
            }
            .font(.callout)
            cleaning(system)
            Text("Bellek değerleri Activity Monitor’ün “Kullanılan Bellek” hesabıyla aynı bileşenlerden oluşur.")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The components as a donut.
private struct MemoryDonut: View {
    let parts: [MemoryBreakdown.Part]
    let physical: UInt64

    private static let lineWidth: CGFloat = 22
    private static let gap = 0.006

    var body: some View {
        let total = max(1, Double(parts.reduce(UInt64(0)) { $0 &+ $1.bytes }))
        let slices = Self.slices(parts, total: total)
        ZStack {
            ForEach(slices, id: \.title) { slice in
                DonutSlice(start: slice.start, end: slice.end)
                    .stroke(slice.color, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .butt))
            }
            .padding(Self.lineWidth / 2 + 8)
            VStack(spacing: 0) {
                let used = parts.prefix(3).reduce(UInt64(0)) { $0 &+ $1.bytes }
                Text(pocketBytes(used)).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("kullanılan").font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bellek dağılımı")
        .accessibilityValue(parts.map { "\($0.title) \(pocketBytes($0.bytes))" }.joined(separator: ", "))
    }

    private struct Slice: Equatable { let title: String; let start: Double; let end: Double; let color: Color }

    private static func slices(_ parts: [MemoryBreakdown.Part], total: Double) -> [Slice] {
        var cursor = 0.0
        return parts.map { part in
            let share = Double(part.bytes) / total
            defer { cursor += share }
            return Slice(title: part.title, start: cursor + gap / 2, end: max(cursor + gap / 2, cursor + share - gap / 2), color: part.color)
        }
    }
}

/// An arc between two fractions of the circle, from twelve o'clock.
private struct DonutSlice: Shape {
    var start: Double
    var end: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard end - start > 0.001 else { return path }
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: min(rect.width, rect.height) / 2,
                    startAngle: .degrees(-90 + 360 * start), endAngle: .degrees(-90 + 360 * end), clockwise: false)
        return path
    }
}

/// A glass tank filled to the swap in use. It turns orange, then red, as the swap nears full.
private struct SwapTank: View {
    let used: UInt64
    let total: UInt64
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let level = min(1, max(0, Double(used) / Double(max(1, total))))
        let color: Color = level >= 0.9 ? .red : level >= 0.7 ? .orange : .teal
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(spacing: PocketSpacing.xs) {
            ZStack(alignment: .bottom) {
                shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                GeometryReader { geometry in
                    Rectangle()
                        .fill(LinearGradient(colors: [color.opacity(0.75), color], startPoint: .top, endPoint: .bottom))
                        .frame(height: geometry.size.height * level)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .clipShape(shape)
                shape.strokeBorder(Color.primary.opacity(0.25), lineWidth: 1.5)
            }
            Text("Swap").font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Swap kullanımı")
        .accessibilityValue("\(pocketBytes(used)) / \(pocketBytes(total))")
    }
}

private struct PressureLabelStyle: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: PocketSpacing.s) {
            configuration.icon.font(.system(size: 8)).foregroundStyle(color)
            configuration.title
        }
    }
}

/// Activity Monitor's memory components for one snapshot, and the kernel's pressure levels.
enum MemoryBreakdown {
    struct Part: Equatable { let title: String; let bytes: UInt64; let color: Color }

    /// App, wired and compressed memory, then cached files and free memory. They are clamped so the pieces never
    /// exceed the physical memory, whatever the counters report between two reads.
    static func parts(of system: SystemSnapshot) -> [Part] {
        var parts: [Part] = []
        var remaining = system.physicalMemoryBytes
        /// Takes at most what is left of the physical memory, so the pieces never add up to more than it.
        func take(_ bytes: UInt64) -> UInt64 {
            let taken = min(bytes, remaining)
            remaining -= taken
            return taken
        }
        if let app = system.appMemoryBytes { parts.append(.init(title: String(localized: "Uygulama belleği"), bytes: take(app), color: PocketTheme.memory)) }
        parts.append(.init(title: String(localized: "Wired"), bytes: take(system.wiredMemoryBytes), color: .orange))
        parts.append(.init(title: String(localized: "Sıkıştırılmış"), bytes: take(system.compressedMemoryBytes), color: .pink))
        if let cached = system.cachedFilesBytes {
            parts.append(.init(title: String(localized: "Önbellekteki dosyalar"), bytes: take(cached), color: .teal))
            parts.append(.init(title: String(localized: "Boş"), bytes: remaining, color: Color.secondary.opacity(0.35)))
        } else {
            parts.append(.init(title: String(localized: "Önbellek ve boş"), bytes: remaining, color: Color.secondary.opacity(0.35)))
        }
        return parts
    }

    /// `kern.memorystatus_vm_pressure_level`: 1 normal, 2 warning, 4 critical.
    static func pressureTone(_ level: Int) -> PocketTone {
        switch level {
        case ...1: .success
        case 2: .warning
        default: .critical
        }
    }

    static func pressureTitle(_ level: Int) -> String {
        switch level {
        case ...1: String(localized: "Normal")
        case 2: String(localized: "Uyarı")
        default: String(localized: "Kritik")
        }
    }
}
