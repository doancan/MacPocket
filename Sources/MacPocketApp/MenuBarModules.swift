import AppKit
import Charts
import MacPocketCore
import MacPocketProcesses
import MacPocketUI
import SwiftUI

// MARK: - Building blocks

/// Dense inset surface used inside popovers (lighter than `pocketCard`, no shadow).
struct MenuBarSection: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(PocketSpacing.s + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Grouped like System Settings: a card on the window background with a hairline separator.
            .background(MenuBarPlatter.fill, in: RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
            }
    }
}

extension View {
    func menuBarSection() -> some View { modifier(MenuBarSection()) }
}

/// Surfaces of the popover. The popover has an opaque system window background: system glass takes the tone
/// of whatever window is behind the popover, which turned the light appearance a muddy gray over dark
/// windows.
enum MenuBarPlatter {
    static var background: Color { Color(nsColor: .windowBackgroundColor) }
    /// White cards on the light background; a slightly raised tone on the dark one.
    static let fill = Color(light: 0xFFFFFF, dark: 0xFFFFFF, lightOpacity: 1, darkOpacity: 0.06)
}

private struct ModuleHeader<Trailing: View>: View {
    let module: MenuBarModule
    let value: String
    let subtitle: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: PocketSpacing.s + 2) {
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.title).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: PocketSpacing.s)
            // On the glass popover, hierarchy comes from size and weight: secondary text falls below 4.5:1
            // there.
            VStack(alignment: .trailing, spacing: 2) { trailing() }
                .font(.callout).foregroundStyle(.primary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(module.title): \(value). \(subtitle)")
    }
}

struct InfoRow: View {
    let title: LocalizedStringKey
    let value: String
    var dot: Color?

    var body: some View {
        HStack(spacing: PocketSpacing.xs + 2) {
            if let dot {
                Circle().fill(dot).frame(width: 7, height: 7).accessibilityHidden(true)
            }
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: PocketSpacing.s)
            Text(value).monospacedDigit().foregroundStyle(.primary)
                .lineLimit(1)
                .textSelection(.enabled)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

struct SectionTitle: View {
    let title: LocalizedStringKey
    var trailing: String?
    var body: some View {
        HStack {
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
            if let trailing { Text(trailing).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// Horizontal capacity bar; the fill color turns orange/red as it approaches full.
struct CapacityBar: View {
    let fraction: Double
    let tint: Color
    /// The reading's `StatusScale` level; the bar keeps `tint` unless it is a warning or critical. A full fan
    /// or a fully charged battery is not a warning, so the fraction alone never colours the bar.
    var level: MenuBarLevel? = nil
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(color.gradient)
                    .frame(width: max(height, proxy.size.width * CGFloat(min(1, max(0, fraction)))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    private var color: Color { Self.color(fraction: fraction, tint: tint, level: level) }

    /// How full the bar is never decides its colour; only the reading's level does.
    static func color(fraction: Double, tint: Color, level: MenuBarLevel?) -> Color { pocketStatusColor(level, tint: tint) }
}

/// Stacked segments (e.g. memory composition).
private struct SegmentBar: View {
    let segments: [(value: Double, color: Color)]
    var body: some View {
        GeometryReader { proxy in
            let total = max(1, segments.reduce(0) { $0 + $1.value })
            HStack(spacing: 1) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    Rectangle().fill(segment.color.gradient)
                        .frame(width: max(0, proxy.size.width * CGFloat(segment.value / total) - 1))
                }
                Spacer(minLength: 0)
            }
            .background(Color.primary.opacity(0.08))
            .clipShape(Capsule())
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

/// Compact time-series chart for the popovers.
struct HistoryChart: View {
    struct Series { let name: String; let color: Color; let values: [(Date, Double)] }
    let series: [Series]
    var ceiling: Double?
    var stacked = false
    var height: CGFloat = 64
    var axisLabel: (Double) -> String = { MenuBarFormatter.percent($0, decimals: false) }

    var body: some View {
        let points = series.flatMap { item in item.values.map { (item.name, $0.0, $0.1) } }
        if points.count < 2 {
            Text("Örnekler toplanıyor…")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: height)
        } else {
            Chart {
                ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                    AreaMark(x: .value("Zaman", point.1), y: .value("Değer", point.2),
                             stacking: stacked ? .standard : .unstacked)
                        .foregroundStyle(by: .value("Seri", point.0))
                        .interpolationMethod(.monotone)
                        .opacity(stacked ? 0.85 : 0.35)
                    if !stacked {
                        LineMark(x: .value("Zaman", point.1), y: .value("Değer", point.2))
                            .foregroundStyle(by: .value("Seri", point.0))
                            .lineStyle(StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.monotone)
                    }
                }
            }
            .chartForegroundStyleScale(domain: series.map(\.name), range: series.map(\.color))
            .chartXAxis(.hidden)
            .chartYScale(domain: 0...max(ceiling ?? 0, (points.map(\.2).max() ?? 0) * 1.1, 1))
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 2)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    AxisValueLabel { if let number = value.as(Double.self) { Text(axisLabel(number)).font(.caption).foregroundStyle(.secondary) } }
                }
            }
            .chartLegend(series.count > 1 ? .visible : .hidden)
            .chartLegend(position: .top, alignment: .leading, spacing: 4)
            .frame(height: height)
            .accessibilityHidden(true)
        }
    }
}

/// The heaviest processes, each with the actions of a task manager in its context menu. Terminating goes
/// through the model, which revalidates the process's identity and owner and refuses system processes.
/// What the popover's top-process list shows when it has no rows to list.
enum TopProcessListPlaceholder: Equatable {
    /// Rows are listed.
    case none
    /// Every process was measured and none is using the disk.
    case noDiskActivity
    /// Monitoring is paused, so no process sample is coming.
    case paused
    /// The first process sample is still on its way.
    case measuring

    static func resolve(rowsEmpty: Bool, isDisk: Bool, processesEmpty: Bool, diskMeasured: Bool, paused: Bool) -> Self {
        guard rowsEmpty else { return .none }
        if paused { return .paused }
        if isDisk, !processesEmpty, diskMeasured { return .noDiskActivity }
        return .measuring
    }
}

private struct TopProcessList: View {
    enum Metric { case cpu, memory, disk }
    var model: PocketModel
    let metric: Metric
    /// The disk metric's rates by PID, from the list's own sampler; nil until it has a reading.
    var diskActivity: ProcessDiskActivity? = nil
    @State private var terminationQuestion: TerminationQuestion?

    private struct TerminationQuestion {
        let process: ProcessEntry
        let force: Bool
        /// What ending the process does not stop; see `ShortLivedCPUText.terminationNote`.
        let limit: String?
    }
    /// The last termination's outcome from this list.
    @State private var terminationStatus: String?
    @AppStorage(ProcessCPUScale.key) private var cpuScale = ProcessCPUScale.defaultValue
    /// The Task Manager's choice: both lists name the same rows.
    @AppStorage(ProcessCPUUsers.groupsByAppKey) private var groupsByApp = true

    /// The CPU list also has the rest of the Mac below it, so it names one more than the other lists.
    private static let cpuRowCount = 6

    var body: some View {
        let processes = model.processes
        let cpuUsers = metric == .cpu
            ? ProcessCPUUsers(own: processes, otherUsers: model.otherUserProcesses, appPIDs: model.appPIDs, groupsByApp: groupsByApp,
                              limit: Self.cpuRowCount) : nil
        let sorted: [ProcessEntry] = switch metric {
        case .cpu: cpuUsers?.top ?? []
        case .memory: Array(processes.filter(\.memorySampleAvailable).sorted { $0.memoryBytes > $1.memoryBytes }.prefix(5))
        case .disk: Array(processes.filter { diskRate($0) != nil }.sorted { diskRate($0) ?? 0 > diskRate($1) ?? 0 }.prefix(5))
        }
        let origin = metric == .cpu ? ProcessOrigin(own: processes, otherUsers: model.otherUserProcesses) : nil
        let placeholder = TopProcessListPlaceholder.resolve(rowsEmpty: sorted.isEmpty, isDisk: metric == .disk,
                                                           processesEmpty: processes.isEmpty,
                                                           diskMeasured: diskActivity?.measured == true, paused: model.paused)
        VStack(alignment: .leading, spacing: PocketSpacing.xs + 1) {
            SectionTitle(title: title, trailing: trailingNote)
            switch placeholder {
            case .noDiskActivity:
                Text("Şu an diskten okuyan ya da diske yazan süreç yok.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            case .paused:
                HStack(spacing: PocketSpacing.s) {
                    Text("İzleme duraklatıldı; süreçler ölçülmüyor").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: PocketSpacing.s)
                    Button("Sürdür") {
                        model.paused = false
                        // Without this the list would wait for the next tick of the monitoring interval.
                        Task { await model.refresh() }
                    }
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, minHeight: 60)
            case .measuring:
                HStack(spacing: PocketSpacing.s) {
                    ProgressView().controlSize(.mini)
                    Text("Süreçler ölçülüyor…").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 60)
            case .none:
                ForEach(sorted) { process in
                    HStack(spacing: PocketSpacing.s) {
                        ProcessIcon(command: process.command)
                        name(of: process, details: ShortLivedCPUText.help(process, origin: origin?.path(to: process)))
                        Spacer(minLength: PocketSpacing.s)
                        if model.terminatingPID == process.pid { ProgressView().controlSize(.mini) }
                        Text(value(process)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                    .contextMenu { actions(for: process) }
                }
                if let cpuUsers { remainder(cpuUsers) }
                if let status = terminationStatus {
                    Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            if metric == .disk {
                Text("macOS, root olarak veya başka kullanıcılar adına çalışan süreçlerin disk kullanımını uygulamalara göstermez.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .confirmationDialog(terminationQuestion?.force == false ? "Süreç sonlandırılsın mı?" : "Süreç zorla sonlandırılsın mı?", isPresented: Binding(
            get: { terminationQuestion != nil }, set: { if !$0 { terminationQuestion = nil } }),
                            presenting: terminationQuestion) { question in
            Button(question.force ? "Zorla Sonlandır" : "Sonlandır", role: .destructive) { terminate(question.process, force: question.force) }
        } message: { question in
            let loss = Text("\(question.process.name) kaydedilmemiş verilerini kaybedebilir.")
            switch (question.force, question.limit) {
            case (true, let limit?): Text("\(loss)\n\(Text(verbatim: limit))")
            case (true, nil): loss
            case (false, let limit): Text(verbatim: [question.process.name, limit].compactMap { $0 }.joined(separator: "\n"))
            }
        }
    }

    /// The name and the programs its CPU includes that came and went. `details` says where the use comes from.
    private func name(of process: ProcessEntry, details: String?) -> some View {
        HStack(spacing: PocketSpacing.xs) {
            Text(process.name).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            if metric == .cpu, let note = ShortLivedCPUText.note(process) {
                Text(note).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .help(details ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [process.name, details ?? ""].filter { !$0.isEmpty }.joined(separator: ". ")))
    }

    /// What the rows above leave out, so the list adds up to the CPU value at the top.
    @ViewBuilder private func remainder(_ users: ProcessCPUUsers) -> some View {
        remainderRow("Diğer süreçler (\(users.otherCount))", symbol: "ellipsis", perCorePercent: users.otherCPUPercent)
        if let unattributed = model.unattributedCPUPercent {
            remainderRow("kernel_task ve diğerleri", symbol: "gearshape.2",
                         perCorePercent: unattributed * Double(ProcessInfo.processInfo.activeProcessorCount))
                .help("macOS çekirdeğinin kendi işi (kernel_task) ile hangi süreçten geldiği belirlenemeyen kısa işler. Satırlarla birlikte Mac’in toplam CPU kullanımını verir.")
        }
    }

    private func remainderRow(_ title: LocalizedStringKey, symbol: String, perCorePercent: Double) -> some View {
        HStack(spacing: PocketSpacing.s) {
            Image(systemName: symbol).font(.caption2).frame(width: 16, height: 16).accessibilityHidden(true)
            Text(title).lineLimit(1)
            Spacer(minLength: PocketSpacing.s)
            Text(pocketProcessCPU(perCorePercent, scale: cpuScale)).monospacedDigit()
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    private func terminate(_ process: ProcessEntry, force: Bool) {
        Task { if let status = await model.terminate(process, force: force) { terminationStatus = status } }
    }

    @ViewBuilder private func actions(for process: ProcessEntry) -> some View {
        // Only this list's rows blame programs that ending the process does not stop: there, ending it asks first.
        let limit = metric == .cpu ? ShortLivedCPUText.terminationNote(process) : nil
        Button(limit == nil ? "Sonlandır" : "Sonlandır…") {
            if limit == nil { terminate(process, force: false) }
            else { terminationQuestion = TerminationQuestion(process: process, force: false, limit: limit) }
        }
            .disabled(!process.canTerminate)
        Button("Zorla Sonlandır…") { terminationQuestion = TerminationQuestion(process: process, force: true, limit: limit) }
            .disabled(!process.canTerminate)
        Divider()
        if !process.command.isEmpty {
            Button("Finder’da Göster") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: process.command)])
            }
        }
        Button("Görev Yöneticisi’nde Aç") {
            model.navigation.open(PerformanceTab.processes)
            model.openMainWindow?()
        }
    }

    private var title: LocalizedStringKey {
        switch metric {
        case .cpu: "En çok CPU kullananlar"
        case .memory: "En çok bellek kullananlar"
        case .disk: "En çok disk kullananlar"
        }
    }

    private var trailingNote: String? {
        switch metric {
        case .cpu: cpuScale.menuBarListNote(logicalCPUCount: ProcessInfo.processInfo.activeProcessorCount)
        case .memory: nil
        case .disk: String(localized: "okuma + yazma")
        }
    }

    /// Read plus write, in bytes per second.
    private func diskRate(_ process: ProcessEntry) -> Double? { diskActivity?.rates[process.pid]?.totalBytesPerSecond }

    private func value(_ process: ProcessEntry) -> String {
        let binary = MenuBarSettingsStore.shared.preferences.binaryUnits
        return switch metric {
        case .cpu: pocketProcessCPU(process.cpuPercent, scale: cpuScale)
        case .memory: MenuBarFormatter.bytes(Double(process.memoryBytes), binary: binary)
        case .disk: MenuBarFormatter.rate(diskRate(process), binary: binary)
        }
    }
}

/// App icon when the executable lives inside an app bundle, otherwise a generic glyph.
private struct ProcessIcon: View {
    let command: String
    var body: some View {
        if let range = command.range(of: ".app/") {
            PocketAppIcon(url: URL(fileURLWithPath: String(command[..<range.lowerBound]) + ".app"), size: 16)
        } else {
            // Daemons and command-line tools: a neutral tile the size of an app icon, so rows stay aligned.
            Image(systemName: "gearshape.fill").font(.caption2).foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
                .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Module views

/// Detail view for one module, as shown in a popover: its icon and name (unless a tab shows them), then all
/// of its details.
struct MenuBarModuleDetail: View {
    let module: MenuBarModule
    var model: PocketModel
    /// Not observed here: only the detail views that draw charts follow every sample.
    let history: MenuBarHistory
    let binaryUnits: Bool
    /// The grouped popover's tab already names the page; a separate item's popover has no tab, so it shows
    /// it.
    var showsTitle = true

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s + 2) {
            if showsTitle {
                HStack(spacing: PocketSpacing.s) {
                    PocketIconTile(symbol: module.symbol, tint: module.tint, size: PocketIconSize.compact)
                    Text(module.title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                }
            }
            switch module {
            case .cpu: CPUDetail(model: model, history: history)
            case .gpu: GPUDetail(model: model, history: history, binary: binaryUnits)
            case .memory: MemoryDetail(model: model, history: history, binary: binaryUnits)
            case .disk: DiskDetail(model: model, history: history, binary: binaryUnits)
            case .network: NetworkDetail(model: model, history: history, binary: binaryUnits)
            case .power: PowerDetail(model: model)
            case .weather: WeatherDetail()
            case .aiUsage: AIUsageDetailView()
            case .awake: AwakeMenuDetail(model: model)
            case .bluetooth: BluetoothMenuDetail(model: model)
            case .display: DisplayMenuDetail(model: model)
            case .clock: ClockMenuDetail(model: model)
            case .clipboard: ClipboardMenuDetail(model: model)
            case .overview: OverviewMenuDetail(model: model, history: history, binary: binaryUnits)
            case .health: HealthMenuDetail(model: model)
            case .timeline: TimelineMenuDetail()
            case .launcher: LauncherMenuDetail()
            case .sound: SoundMenuDetail(model: model)
            }
        }
    }
}

private func percentText(_ value: Double?, decimals: Bool = false) -> String {
    value.map { MenuBarFormatter.percent($0, decimals: decimals) } ?? "—"
}

private struct CPUDetail: View {
    var model: PocketModel
    @ObservedObject var history: MenuBarHistory
    private let module = MenuBarModule.cpu

    var body: some View {
        let system = model.system
        VStack(alignment: .leading, spacing: PocketSpacing.s + 2) {
            ModuleHeader(module: module, value: percentText(system?.cpuTotalPercent, decimals: true),
                         subtitle: cpuSubtitle(system)) {
                Text("Kullanıcı \(percentText(system?.cpuUserPercent, decimals: true))")
                Text("Sistem \(percentText(system?.cpuSystemPercent, decimals: true))")
            }
            HistoryChart(series: [
                .init(name: String(localized: "Sistem"), color: .orange, values: history.samples.compactMap { s in s.cpuSystem.map { (s.date, $0) } }),
                .init(name: String(localized: "Kullanıcı"), color: module.tint, values: history.samples.compactMap { s in s.cpuUser.map { (s.date, $0) } }),
            ], ceiling: 100, stacked: true)
            .menuBarSection()

            if let cores = system?.cpuCorePercents, !cores.isEmpty {
                VStack(alignment: .leading, spacing: PocketSpacing.xs + 2) {
                    SectionTitle(title: "Çekirdekler", trailing: "\(cores.count)")
                    HStack(alignment: .bottom, spacing: cores.count > 16 ? 1.5 : 3) {
                        ForEach(Array(cores.enumerated()), id: \.offset) { index, value in
                            // Efficiency cores are green (the kinds come from the system, so every chip is covered).
                            let efficiency = CPUTopology.current.kind(at: index) == .efficiency
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Color.primary.opacity(0.08))
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(LinearGradient(colors: efficiency ? [.green, .mint] : [module.tint, PocketTheme.brandSecondary],
                                                         startPoint: .bottom, endPoint: .top))
                                    .frame(height: max(2, 40 * CGFloat(value / 100)))
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Çekirdek kullanımı")
                    .accessibilityValue(cores.enumerated().map { index, value in
                        let number = index + 1, text = percentText(value)
                        return String(localized: "Çekirdek \(number): \(text)")
                    }.joined(separator: ", "))
                }
                .menuBarSection()
            }

            VStack(spacing: PocketSpacing.xs + 1) {
                InfoRow(title: "Yük ortalaması", value: system?.loadAverages.map { values in
                    values.map { MenuBarFormatter.number($0, fractionDigits: 2) }.joined(separator: "  ")
                } ?? "—")
                InfoRow(title: "Çalışma süresi", value: system.map { pocketDuration($0.uptimeSeconds) } ?? "—")
                InfoRow(title: "Mantıksal çekirdek", value: system.map { "\($0.logicalCPUCount)" } ?? "—")
            }
            .menuBarSection()

            TopProcessList(model: model, metric: .cpu).menuBarSection()
        }
    }

    private func cpuSubtitle(_ system: SystemSnapshot?) -> String {
        let user = percentText(system?.cpuUserPercent), kernel = percentText(system?.cpuSystemPercent)
        return String(localized: "Kullanıcı \(user), Sistem \(kernel)")
    }
}

private struct GPUDetail: View {
    var model: PocketModel
    @ObservedObject var history: MenuBarHistory
    let binary: Bool
    private let module = MenuBarModule.gpu

    var body: some View {
        let gpu = model.system?.gpu
        VStack(alignment: .leading, spacing: PocketSpacing.s + 2) {
            ModuleHeader(module: module, value: percentText(gpu?.utilizationPercent, decimals: true),
                         subtitle: gpu?.model ?? String(localized: "Grafik işlemci")) {
                if let renderer = gpu?.rendererPercent { Text("İşleyici \(percentText(renderer))") }
                if let tiler = gpu?.tilerPercent { Text("Döşeyici \(percentText(tiler))") }
            }
            if gpu == nil {
                Text("Bu Mac grafik işlemci istatistiği yayınlamıyor.").font(.callout).foregroundStyle(.secondary).menuBarSection()
            } else {
                HistoryChart(series: [
                    .init(name: String(localized: "Kullanım"), color: module.tint, values: history.samples.compactMap { s in s.gpu.map { (s.date, $0) } }),
                    .init(name: String(localized: "İşleyici"), color: PocketTheme.brandSecondary, values: history.samples.compactMap { s in s.gpuRenderer.map { (s.date, $0) } }),
                ], ceiling: 100, height: 72)
                .menuBarSection()
                VStack(alignment: .leading, spacing: PocketSpacing.xs + 2) {
                    SectionTitle(title: "Bellek", trailing: gpu?.memoryInUseBytes.map { MenuBarFormatter.bytes(Double($0), binary: binary) })
                    if let used = gpu?.memoryInUseBytes, let total = model.system?.physicalMemoryBytes, total > 0 {
                        CapacityBar(fraction: Double(used) / Double(total), tint: module.tint)
                        Text("Birleşik belleğin \(percentText(Double(used) / Double(total) * 100)) kadarı grafik işlemcide.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .menuBarSection()
                VStack(spacing: PocketSpacing.xs + 1) {
                    InfoRow(title: "Model", value: gpu?.model ?? "—")
                    InfoRow(title: "GPU çekirdeği", value: gpu?.coreCount.map { "\($0)" } ?? "—")
                    InfoRow(title: "İşleyici (fragment)", value: percentText(gpu?.rendererPercent))
                    InfoRow(title: "Döşeyici (geometri)", value: percentText(gpu?.tilerPercent))
                }
                .menuBarSection()
            }
        }
    }
}

private struct MemoryDetail: View {
    var model: PocketModel
    @ObservedObject var history: MenuBarHistory
    let binary: Bool
    private let module = MenuBarModule.memory

    private func bytes(_ value: UInt64?) -> String {
        value.map { MenuBarFormatter.bytes(Double($0), binary: binary) } ?? "—"
    }

    var body: some View {
        let system = model.system
        let total = system?.physicalMemoryBytes ?? 0
        let used = system?.usedMemoryBytes
        let fraction = used.map { Double($0) / Double(max(1, total)) }
        VStack(alignment: .leading, spacing: PocketSpacing.s + 2) {
            ModuleHeader(module: module, value: percentText(fraction.map { $0 * 100 }),
                         subtitle: String(localized: "\(bytes(used)) / \(bytes(total)) kullanılıyor")) {
                Text("\(bytes(used)) kullanılıyor")
                Text("\(bytes(total)) toplam")
            }

            let (pressureTitle, pressureTone) = pressure(system?.memoryPressureLevel)
            VStack(alignment: .leading, spacing: PocketSpacing.xs + 2) {
                HStack {
                    SectionTitle(title: "Bellek baskısı")
                    PocketStatusBadge(text: pressureTitle, tone: pressureTone)
                }
                // Without a kernel level the percentage alone says nothing; the bar stays empty rather than read as 0 %.
                CapacityBar(fraction: StatusScale.memoryPressure(system?.memoryPressureLevel) == nil ? 0 : (system?.memoryPressurePercent ?? 0) / 100,
                            tint: module.tint,
                            level: StatusScale.memoryPressure(system?.memoryPressureLevel))
            }
            .menuBarSection()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Bellek baskısı")
            .accessibilityValue("\(pressureTitle), \(percentText(system?.memoryPressurePercent))")

            VStack(alignment: .leading, spacing: PocketSpacing.xs + 1) {
                let app = Double(system?.appMemoryBytes ?? 0), wired = Double(system?.wiredMemoryBytes ?? 0)
                let compressed = Double(system?.compressedMemoryBytes ?? 0), cached = Double(system?.cachedFilesBytes ?? 0)
                SegmentBar(segments: [(app, module.tint), (wired, .orange), (compressed, .yellow), (cached, .teal),
                                      (max(0, Double(total) - app - wired - compressed - cached), .clear)])
                    .padding(.bottom, 2)
                InfoRow(title: "Uygulama belleği", value: bytes(system?.appMemoryBytes), dot: module.tint)
                InfoRow(title: "Kalıcı bellek", value: bytes(system?.wiredMemoryBytes), dot: .orange)
                InfoRow(title: "Sıkıştırılmış", value: bytes(system?.compressedMemoryBytes), dot: .yellow)
                InfoRow(title: "Önbellekteki dosyalar", value: bytes(system?.cachedFilesBytes), dot: .teal)
                InfoRow(title: "Kullanılan takas alanı", value: swap(system))
            }
            .menuBarSection()

            HistoryChart(series: [.init(name: String(localized: "Kullanılan"), color: module.tint,
                                        values: history.samples.compactMap { s in s.memoryFraction.map { (s.date, $0 * 100) } })],
                         ceiling: 100)
            .menuBarSection()

            TopProcessList(model: model, metric: .memory).menuBarSection()
        }
    }

    private func swap(_ system: SystemSnapshot?) -> String {
        guard let used = system?.swapUsedBytes else { return "—" }
        guard let total = system?.swapTotalBytes, total > 0 else { return bytes(used) }
        return "\(bytes(used)) / \(bytes(total))"
    }

    private func pressure(_ level: Int?) -> (String, PocketTone) {
        (StatusScale.memoryPressureTitle(level), PocketTone(status: StatusScale.memoryPressure(level)))
    }
}

private struct DiskDetail: View {
    var model: PocketModel
    @ObservedObject var history: MenuBarHistory
    let binary: Bool
    private let module = MenuBarModule.disk
    @Environment(\.menuBarDetailReaders) private var readers
    /// One sampler per opening: its counters are dropped with the popover, so nothing is read while it is closed.
    @State private var diskSampler = ProcessDiskActivitySampler()
    @State private var diskActivity: ProcessDiskActivity?

    var body: some View {
        let system = model.system
        let volumes = system?.volumes ?? []
        let startup = volumes.first { $0.path == "/" } ?? volumes.first
        let read = system?.diskIO?.readBytesPerSecond, write = system?.diskIO?.writeBytesPerSecond
        VStack(alignment: .leading, spacing: PocketSpacing.s + 2) {
            ModuleHeader(module: module,
                         value: startup.map { volume in
                             let free = MenuBarFormatter.bytes(Double(volume.availableBytes), binary: binary)
                             return String(localized: "\(free) boş")
                         } ?? "—",
                         subtitle: startup?.name ?? "") {
                Label(MenuBarFormatter.rate(read, binary: binary), systemImage: "arrow.down.doc").labelStyle(.titleAndIcon)
                Label(MenuBarFormatter.rate(write, binary: binary), systemImage: "arrow.up.doc").labelStyle(.titleAndIcon)
            }

            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                SectionTitle(title: "Birimler", trailing: "\(volumes.count)")
                if volumes.isEmpty {
                    Text("Bağlı disk bulunamadı.").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(volumes, id: \.path) { volume in
                    let total = Double(max(1, volume.totalBytes)), free = Double(max(0, volume.availableBytes))
                    let usedFraction = min(1, max(0, (total - free) / total))
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Image(systemName: volume.path == "/" ? "internaldrive.fill" : "externaldrive.fill")
                                .foregroundStyle(module.tint).font(.caption)
                            Text(volume.name).font(.callout.weight(.medium)).lineLimit(1)
                            Spacer()
                            Text(percentText(usedFraction * 100)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                        }
                        CapacityBar(fraction: usedFraction, tint: module.tint, level: StatusScale.diskUsedPercent.level(usedFraction * 100))
                        Text([String(localized: "\(MenuBarFormatter.bytes(free, binary: binary)) boş · \(MenuBarFormatter.bytes(total, binary: binary)) toplam"),
                              pocketDiskLevelNote(StatusScale.diskUsedPercent.level(usedFraction * 100))].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(volume.name)
                    .accessibilityValue("\(percentText(usedFraction * 100)) dolu, \(MenuBarFormatter.bytes(free, binary: binary)) boş")
                }
            }
            .menuBarSection()

            DiskForecastRow()

            VStack(alignment: .leading, spacing: PocketSpacing.xs + 2) {
                SectionTitle(title: "Etkinlik")
                HistoryChart(series: [
                    .init(name: String(localized: "Okuma"), color: module.tint, values: history.samples.compactMap { s in s.diskRead.map { (s.date, $0) } }),
                    .init(name: String(localized: "Yazma"), color: .orange, values: history.samples.compactMap { s in s.diskWrite.map { (s.date, $0) } }),
                ], axisLabel: { MenuBarFormatter.rate($0, binary: binary) })
                InfoRow(title: "Okuma", value: MenuBarFormatter.rate(read, binary: binary), dot: module.tint)
                InfoRow(title: "Yazma", value: MenuBarFormatter.rate(write, binary: binary), dot: .orange)
            }
            .menuBarSection()

            TopProcessList(model: model, metric: .disk, diskActivity: diskActivity).menuBarSection()
        }
        // The same cadence as the process list it is joined with.
        .task {
            let sample = readers.diskActivity, sampler = diskSampler
            while !Task.isCancelled {
                if !model.paused { diskActivity = await sample(sampler) }
                try? await Task.sleep(for: .seconds(model.refreshSeconds))
            }
        }
    }
}

private struct NetworkDetail: View {
    var model: PocketModel
    @ObservedObject var history: MenuBarHistory
    let binary: Bool
    private let module = MenuBarModule.network
    @ObservedObject private var store = MenuBarSettingsStore.shared
    @Environment(\.menuBarDetailReaders) private var readers
    @State private var wifi: WiFiLink?

    private var showsPublicIP: Bool { store.preferences.settings(for: .network).showPublicIP }

    var body: some View {
        let network = model.system?.network
        VStack(alignment: .leading, spacing: PocketSpacing.s + 2) {
            HStack(spacing: PocketSpacing.s) {
                rate(title: "Alma", symbol: "arrow.down", value: network?.receivedBytesPerSecond, color: PocketTheme.download)
                rate(title: "Gönderme", symbol: "arrow.up", value: network?.sentBytesPerSecond, color: PocketTheme.upload)
            }

            HistoryChart(series: [
                .init(name: String(localized: "Alma"), color: PocketTheme.download, values: history.samples.compactMap { s in s.networkDown.map { (s.date, $0) } }),
                .init(name: String(localized: "Gönderme"), color: PocketTheme.upload, values: history.samples.compactMap { s in s.networkUp.map { (s.date, $0) } }),
            ], height: 76, axisLabel: { MenuBarFormatter.rate($0, binary: binary) })
            .menuBarSection()

            connectionStatus(model.system?.connectivity).menuBarSection()

            VStack(spacing: PocketSpacing.xs + 1) {
                InfoRow(title: "Birincil arayüz", value: network?.primaryInterface ?? String(localized: "Bağlantı yok"))
                InfoRow(title: "Yerel IP adresi", value: network?.localIPv4 ?? "—")
                if showsPublicIP { InfoRow(title: "Genel IP adresi", value: publicIPText(publicIPNetwork)) }
                InfoRow(title: "Bu oturumda alınan", value: network.map { MenuBarFormatter.bytes(Double($0.totalReceivedBytes), binary: binary) } ?? "—")
                InfoRow(title: "Bu oturumda gönderilen", value: network.map { MenuBarFormatter.bytes(Double($0.totalSentBytes), binary: binary) } ?? "—")
            }
            .menuBarSection()

            Label(showsPublicIP
                  ? "Genel IP adresi, bu pencere açıkken en fazla 10 dakikada bir api.ipify.org’dan alınır; alınamazsa dakikada bir yeniden denenir. Gecikme ölçümü yalnız menü çubuğunda ping seçiliyken 1.1.1.1’e tek paket gönderir."
                  : "Genel IP adresi, ayarlarda açılmadıkça sorgulanmaz. Gecikme ölçümü yalnız menü çubuğunda ping seçiliyken 1.1.1.1’e tek paket gönderir.",
                  systemImage: "lock.shield")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        // Wi-Fi details are read only while the popover is open and the Mac is on Wi-Fi.
        .task(id: model.system?.connectivity?.link == .wifi) {
            guard model.system?.connectivity?.link == .wifi else { wifi = nil; return }
            let read = readers.wifiLink
            while !Task.isCancelled {
                let link = await Task.detached(priority: .utility) { read() }.value
                wifi = WiFiLink.settled(link, previous: wifi)
                try? await Task.sleep(for: WiFiModel.interval)
            }
        }
        .task(id: showsPublicIP ? publicIPNetwork : nil) {
            guard showsPublicIP, let network = publicIPNetwork else { return }
            let service = readers.publicIP
            while !Task.isCancelled {
                await service.refreshIfDue(on: network)
                try? await Task.sleep(for: PublicIPService.checkInterval)
            }
        }
    }

    private var publicIPNetwork: String? { PublicIPState.askableNetwork(of: model.system) }

    private func publicIPText(_ network: String?) -> String {
        guard let network else { return "—" }
        switch readers.publicIP.state.result(on: network) {
        case .address(let address)?: return address
        case .failed?: return String(localized: "Alınamadı")
        case nil: return String(localized: "Alınıyor…")
        }
    }

    @ViewBuilder private func connectionStatus(_ connectivity: ConnectivitySnapshot?) -> some View {
        VStack(spacing: PocketSpacing.xs + 1) {
            let online = connectivity?.online
            InfoRow(title: "İnternet", value: online == nil ? "—" : online == true ? String(localized: "Bağlı") : String(localized: "Bağlantı yok"),
                    dot: online == nil ? nil : online == true ? PocketTheme.disk : .red)
            InfoRow(title: "Bağlantı türü", value: linkTitle(connectivity?.link))
            if connectivity?.link == .wifi, let wifi, wifi.isAssociated {
                // Without Location access macOS withholds the name; the row is left out rather than explained.
                if let name = wifi.ssid { InfoRow(title: "Wi-Fi ağı", value: name) }
                InfoRow(title: "Kanal", value: wifi.channelText)
                InfoRow(title: "Bağlantı hızı", value: wifi.transmitRateText)
            }
            if let rssi = wifiSignal(connectivity) {
                InfoRow(title: "Wi-Fi sinyali", value: "\(rssi) dBm · \(WiFiSignalQuality(rssi: rssi).title)")
            }
            InfoRow(title: "VPN", value: connectivity?.vpnActive == true ? String(localized: "Bağlı") : String(localized: "Kapalı"),
                    dot: connectivity?.vpnActive == true ? PocketTheme.disk : nil)
            if let connectivity, connectivity.pingMilliseconds != nil || connectivity.pingFailed {
                InfoRow(title: "Gecikme (1.1.1.1)", value: connectivity.pingMilliseconds.map { MenuBarFormatter.number($0, fractionDigits: 0) + " ms" }
                        ?? String(localized: "Yanıt yok"))
            }
        }
    }

    private func linkTitle(_ link: ConnectivitySnapshot.Link?) -> String { pocketLinkTitle(link) }

    /// The popover's own reading, which updates every two seconds while it is open; the shared sample otherwise.
    private func wifiSignal(_ connectivity: ConnectivitySnapshot?) -> Int? {
        if connectivity?.link == .wifi, let wifi, wifi.isAssociated, wifi.hasValidSignal { return wifi.rssi }
        return connectivity?.wifiRSSI
    }

    private func rate(title: LocalizedStringKey, symbol: String, value: Double?, color: Color) -> some View {
        HStack(spacing: PocketSpacing.s) {
            Image(systemName: symbol)
                .font(.callout.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(color.gradient, in: Circle())
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(MenuBarFormatter.rate(value, binary: binary))
                    .font(.title2).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
        }
        .menuBarSection()
        .accessibilityElement(children: .combine)
    }
}

/// One fan: a spinning glyph, its speed and how far it is toward its maximum.
private struct FanRow: View {
    let number: Int
    let fan: FanSnapshot
    let tint: Color
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        let speed = MenuBarFormatter.number(fan.rpm, fractionDigits: 0) + " " + MenuBarFormatter.rpmUnit
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack(spacing: PocketSpacing.xs + 2) {
                Image(systemName: "fan")
                    .foregroundStyle(tint)
                    .modifier(FanSpin(active: !reduceMotion && fan.rpm > 0))
                Text("Fan \(number)").foregroundStyle(.secondary)
                Spacer(minLength: PocketSpacing.s)
                Text(speed).monospacedDigit()
                if let fraction = fan.fraction {
                    Text(percentText(fraction * 100)).monospacedDigit().foregroundStyle(.secondary)
                        .frame(minWidth: 34, alignment: .trailing)
                }
            }
            .font(.callout)
            CapacityBar(fraction: fan.fraction ?? 0, tint: tint, height: 5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Fan \(number)"))
        .accessibilityValue(fan.fraction.map { Text("\(speed), azami hızın \(percentText($0 * 100))") }
                            ?? Text(speed))
    }
}

/// Continuous rotation of the fan glyph.
private struct FanSpin: ViewModifier {
    let active: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        content.symbolEffect(.rotate.byLayer, options: .repeat(.continuous), isActive: active)
    }
}

private struct PowerDetail: View {
    var model: PocketModel
    private let module = MenuBarModule.power
    @Environment(\.menuBarDetailReaders) private var readers
    @State private var batteryHealth: BatteryHealthSummary?

    var body: some View {
        let system = model.system
        let power = system?.power
        VStack(alignment: .leading, spacing: PocketSpacing.s + 2) {
            if let power, power.batteryPresent {
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    HStack(spacing: PocketSpacing.m) {
                        ZStack {
                            PocketRing(fraction: (power.chargePercent ?? 0) / 100, color: batteryColor(power), lineWidth: 6)
                            Image(systemName: MenuBarRenderer.symbol(for: .power, snapshot: system))
                                .font(.title3).foregroundStyle(batteryColor(power))
                        }
                        .frame(width: 52, height: 52)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Pil").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text(percentText(power.chargePercent))
                                .font(.title).monospacedDigit()
                            Text(batteryStatus(power)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                    if let batteryHealth, batteryHealth.hasDetails {
                        Divider()
                        batteryHealthRows(batteryHealth)
                    }
                }
                .menuBarSection()
            } else {
                ModuleHeader(module: module, value: pocketPowerSourceTitle(power?.source), subtitle: String(localized: "Pil yok")) {
                    EmptyView()
                }
            }

            VStack(spacing: PocketSpacing.xs + 1) {
                InfoRow(title: "Güç kaynağı", value: pocketPowerSourceTitle(power?.source))
                HStack {
                    Text("Termal durum").foregroundStyle(.secondary)
                    Spacer()
                    PocketStatusBadge(text: pocketThermalTitle(system?.thermalState), tone: pocketThermalTone(system?.thermalState))
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
                InfoRow(title: "Düşük güç modu", value: power.map { $0.lowPowerMode ? String(localized: "Açık") : String(localized: "Kapalı") } ?? "—")
                if let watts = system?.systemPowerWatts { InfoRow(title: "Sistem gücü", value: powerWatts(watts)) }
                if let watts = system?.powerInputWatts { InfoRow(title: "DC giriş gücü", value: powerWatts(watts)) }
            }
            .menuBarSection()

            if let readings = system?.temperatures {
                temperatures(readings).menuBarSection()
            }

            if let fans = system?.fans, !fans.isEmpty {
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    SectionTitle(title: "Fanlar")
                    FanManualNotice()
                    ForEach(Array(fans.enumerated()), id: \.offset) { index, fan in
                        FanRow(number: index + 1, fan: fan, tint: module.tint)
                    }
                }
                .menuBarSection()
            }
        }
        // Read once per opening, off the main thread: the registry read takes a few milliseconds.
        .task {
            let read = readers.batteryHealth
            batteryHealth = await Task.detached(priority: .utility) { read() }.value
        }
    }

    /// Wear, the same figures as the Power page's battery health card.
    @ViewBuilder private func batteryHealthRows(_ health: BatteryHealthSummary) -> some View {
        VStack(spacing: PocketSpacing.xs + 1) {
            if let percent = health.maximumCapacityPercent { InfoRow(title: "Maksimum kapasite", value: percentText(percent)) }
            if let cycles = health.cycleText { InfoRow(title: "Döngü sayısı", value: cycles) }
        }
    }

    private func temperatures(_ readings: [TemperatureReading]) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs + 1) {
            SectionTitle(title: "Sıcaklıklar", trailing: String(localized: "\(readings.count) sensör"))
            ForEach(TemperatureSummary.groups(readings)) { summary in
                let maximum = pocketCelsius(summary.maximum), average = pocketCelsius(summary.average)
                InfoRow(title: "\(summary.group.title)",
                        value: summary.count == 1 ? maximum : String(localized: "en yüksek \(maximum) · ort. \(average)"))
            }
            DisclosureGroup("Tüm sensörler") {
                PocketRawSensorList(readings: readings).padding(.top, PocketSpacing.xs)
            }
            .font(.callout)
        }
    }

    /// Same limits as the Power item in the menu bar (Stats Bar › Güç ve Fan › Renk).
    private func batteryColor(_ power: PowerSnapshot) -> Color {
        if power.isCharging == true { return PocketTheme.disk }
        let settings = MenuBarSettingsStore.shared.preferences.settings(for: .power)
        switch MenuBarThresholds.batteryLevel(percent: power.chargePercent ?? 100, settings: settings) {
        case .critical: return .red
        case .warning: return .orange
        case .normal: return power.lowPowerMode ? .yellow : PocketTheme.disk
        }
    }

    private func batteryStatus(_ power: PowerSnapshot) -> String {
        let state: String
        if power.isCharging == true { state = String(localized: "Şarj oluyor") }
        else if power.source == "AC Power" {
            state = (power.chargePercent ?? 0) >= 99 ? String(localized: "Tam dolu") : String(localized: "Şarj beklemede")
        } else { state = String(localized: "Pil kullanılıyor") }
        guard let minutes = power.minutesRemaining else { return state }
        let remaining = pocketDuration(Double(minutes) * 60)
        return power.isCharging == true ? String(localized: "\(state) · dolmasına \(remaining)")
                                        : String(localized: "\(state) · \(remaining) kaldı")
    }
}

// MARK: - Keep awake, focus and Bluetooth batteries

/// Opens a main-window page or a settings tab from a menu bar panel.
@MainActor enum MenuBarNavigation {
    static func openTool(_ id: String, model: PocketModel) {
        model.openMainWindow?()
        NotificationCenter.default.post(name: .pocketOpenTool, object: id)
    }
    /// Opens the Stats Bar page on `module`, e.g. to add world clocks.
    static func openBarStudio(_ module: MenuBarModule, model: PocketModel) {
        model.navigation.openMenuBar(module: module)
        model.openMainWindow?()
    }
    static func openModuleSettings(model: PocketModel) {
        PocketSettingsNavigation.shared.section = .modules
        model.openSettingsWindow?()
    }
}

/// Shown instead of a panel whose app module is switched off in Settings › Modules.
struct MenuBarModuleOff: View {
    let module: MenuBarModule
    let explanation: LocalizedStringKey
    var model: PocketModel

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(spacing: PocketSpacing.s) {
                PocketIconTile(symbol: module.symbol, tint: module.tint, size: PocketIconSize.item)
                Text(explanation).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Button("Modülleri Aç…") { MenuBarNavigation.openModuleSettings(model: model) }.controlSize(.small)
        }
        .menuBarSection()
    }
}

private struct AwakeMenuDetail: View {
    var model: PocketModel
    @ObservedObject private var store = MenuBarSettingsStore.shared
    private let module = MenuBarModule.awake
    /// The symbol chosen for the item (Stats Bar › Uyanık tut), so the panel matches what was clicked.
    private var symbol: MenuBarAwakeSymbol { store.preferences.awakeSymbol }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s + 2) {
            if let session = model.awakeSession, session.active { active(session) } else { idle }
            VStack(alignment: .leading, spacing: PocketSpacing.xs + 2) {
                AwakeDisplayPicker(model: model, explained: false)
                Divider()
                AwakeAutomationLine(model: model)
            }
            .menuBarSection()
            if let error = model.awakeError {
                Text(error).font(.caption).foregroundStyle(PocketTone.warning.readableTextColor).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func active(_ session: AwakeSession) -> some View {
        HStack(spacing: PocketSpacing.m) {
            ZStack {
                if let end = session.endsAt {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        let total = max(1, end.timeIntervalSince(session.startedAt))
                        PocketRing(fraction: min(1, max(0, end.timeIntervalSince(context.date) / total)), color: module.tint, lineWidth: 6)
                    }
                } else {
                    PocketRing(fraction: 1, color: module.tint, lineWidth: 6)
                }
                Image(systemName: symbol.on).font(.title3).foregroundStyle(module.tint)
            }
            .frame(width: 52, height: 52)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.awakeIsAutomatic ? "Otomasyon uyanık tutuyor" : "Mac uyanık tutuluyor")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                if let end = session.endsAt {
                    Text(timerInterval: Date()...max(Date(), end), countsDown: true)
                        .font(.title).monospacedDigit()
                    Text("Bitiş \(pocketClockTime(end))").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Süresiz").font(.title)
                    if let binding = model.awakeProcessBinding {
                        Text("“\(binding.name)” bitene kadar").font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    } else {
                        Text("Durdurana kadar").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(session.keepDisplayAwake ? "Ekran da açık" : "Yalnız sistem").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: PocketSpacing.xs) {
                Button("Durdur", role: .destructive) { Task { await model.stopAwake() } }
                HStack(spacing: PocketSpacing.xs) { AwakeExtendButtons(model: model) }
            }
            .controlSize(.small)
        }
        .menuBarSection()
        .accessibilityElement(children: .combine)
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(spacing: PocketSpacing.s + 2) {
                PocketIconTile(symbol: symbol.off, tint: module.tint, size: PocketIconSize.item)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Kapalı").font(.title)
                    Text("Mac normal enerji ayarlarına göre uyur.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            AwakeDurationButtons(model: model, controlSize: .small)
        }
        .menuBarSection()
    }
}

/// Automation state without creating the automation service: it exists only once the user configured it.
private struct AwakeAutomationLine: View {
    var model: PocketModel
    /// Observed so an open panel follows automation being switched on or off in the window.
    @AppStorage(AwakeAutomationSettings.key) private var stored = Data()

    private var enabled: Bool {
        AwakeAutomationSettings.decodeKeepingStoredValues(from: stored)?.enabled ?? false
    }

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            if enabled {
                AwakeAutomationStatusText(service: model.awakeAutomation)
            } else {
                Text("Otomasyon kapalı").font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: PocketSpacing.s)
            Button("Otomasyon…") { MenuBarNavigation.openTool("keep-awake", model: model) }.controlSize(.small)
        }
    }
}

private struct AwakeAutomationStatusText: View {
    @ObservedObject var service: AwakeAutomationService
    var body: some View {
        Label(service.status.localizedTitle, systemImage: "wand.and.stars")
            .font(.callout).lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }
}

private struct BluetoothMenuDetail: View {
    var model: PocketModel
    @ObservedObject private var service = BluetoothBatteryService.shared
    @ObservedObject private var modules = PocketModuleRuntime.shared
    @State private var showsHidden = false
    private let module = MenuBarModule.bluetooth

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s + 2) {
            if !modules.available.contains(.bluetoothBattery) {
                MenuBarModuleOff(module: module, explanation: "Bluetooth Pilleri modülü kapalı. Ayarlar › Modüller’den açabilirsin.", model: model)
            } else {
                if service.logitechNeedsPermission {
                    VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                        PocketMessage("Logitech pilleri için Giriş İzleme izni gerekir.", tone: .warning)
                        Button("İzin Ver…") { service.requestLogitechAccess() }.controlSize(.small)
                    }
                }
                devices
                if let failure = service.connectionFailure { PocketMessage(failure, tone: .warning) }
                if !service.paired.isEmpty { pairedDevices }
                HStack(spacing: PocketSpacing.s) {
                    if let updated = service.updatedAt {
                        Text("Son okuma \(updated.dayAndTime(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: PocketSpacing.s)
                    Button { Task { await service.refresh(forceProfile: true) } } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                        .controlSize(.small).disabled(service.loading).fixedSize()
                    Button("Ayarlar…") { MenuBarNavigation.openBarStudio(module, model: model) }
                        .buttonStyle(.borderless).controlSize(.small).fixedSize()
                }
            }
        }
        .task { await service.refresh(onDemand: true) }
    }

    @ViewBuilder private var devices: some View {
        let hiddenCount = service.devices.count { service.settings.isHidden($0.id) }
        let listed = showsHidden ? service.devices : BluetoothBatterySelection.visible(service.devices, settings: service.settings)
        VStack(alignment: .leading, spacing: PocketSpacing.s + 2) {
            if listed.isEmpty {
                HStack(spacing: PocketSpacing.s + 2) {
                    PocketIconTile(symbol: "dot.radiowaves.left.and.right", tint: module.tint, size: PocketIconSize.item)
                    Text(emptyText(hiddenCount: hiddenCount)).font(.callout).foregroundStyle(.secondary)
                    if service.turnedOff && service.devices.isEmpty {
                        Spacer(minLength: PocketSpacing.s)
                        Button("Bluetooth Ayarları…") { service.openBluetoothSettings() }.controlSize(.small)
                    }
                }
            }
            ForEach(listed) { device in
                BluetoothMenuRow(device: device, settings: service.settings, switching: service.switching.contains(device.address))
                    .contextMenu {
                        if service.canDisconnect(device) {
                            Button("Bağlantıyı Kes") { Task { await service.setConnected(false, address: device.address, name: device.name) } }
                                .disabled(service.switching.contains(device.address))
                        }
                    }
            }
            if hiddenCount > 0 {
                HStack(spacing: PocketSpacing.s) {
                    Text("Gizli aygıt: \(hiddenCount)").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: PocketSpacing.s)
                    Button(showsHidden ? "Gizle" : "Göster") { showsHidden.toggle() }
                        .buttonStyle(.borderless).controlSize(.small)
                }
            }
        }
        .menuBarSection()
    }

    /// Paired accessories that are away, each one click from connecting.
    private var pairedDevices: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs + 2) {
            Text("Eşleşmiş, bağlı değil").font(.caption).foregroundStyle(.secondary)
            ForEach(service.paired) { device in
                HStack(spacing: PocketSpacing.xs + 2) {
                    Image(systemName: device.kind.symbol).frame(width: 18).foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(verbatim: device.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: PocketSpacing.s)
                    if service.switching.contains(device.address) {
                        ProgressView().controlSize(.small).accessibilityLabel(Text("\(device.name) aygıtına bağlanılıyor"))
                    } else {
                        Button("Bağlan") { Task { await service.setConnected(true, address: device.address, name: device.name) } }
                            .controlSize(.small)
                            .accessibilityLabel(Text("\(device.name) aygıtına bağlan"))
                    }
                }
                .font(.callout)
            }
        }
        .menuBarSection()
    }

    private func emptyText(hiddenCount: Int) -> LocalizedStringKey {
        if service.loading && service.devices.isEmpty { return "Bluetooth aygıtları okunuyor…" }
        if service.turnedOff && service.devices.isEmpty { return "Bluetooth kapalı" }
        return hiddenCount > 0 ? "Bütün Bluetooth aygıtları gizli" : "Bağlı Bluetooth aygıtı yok"
    }
}

private struct BluetoothMenuRow: View {
    let device: BluetoothBatteryDevice
    let settings: BluetoothBatterySettings
    /// Being disconnected.
    var switching = false

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack(spacing: PocketSpacing.xs + 2) {
                Image(systemName: device.kind.symbol).frame(width: 18).foregroundStyle(.secondary)
                Text(verbatim: device.name).lineLimit(1).truncationMode(.middle)
                if settings.isHidden(device.id) { PocketStatusBadge(text: "Gizli", systemImage: "eye.slash").fixedSize() }
                Spacer(minLength: PocketSpacing.s)
                if switching { ProgressView().controlSize(.mini).accessibilityHidden(true) }
                // The levels keep their width; a long name gives way.
                BluetoothLevelsText(device: device, settings: settings).fixedSize()
            }
            .font(.callout)
            if let level = device.levels.lowest {
                CapacityBar(fraction: Double(level) / 100, tint: PocketTone(status: settings.level(for: level)).color, height: 4)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: device.name))
        .accessibilityValue(Text(verbatim: device.spokenValue(settings: settings)))
    }
}

// MARK: - Brightness and night mode

private struct DisplayMenuDetail: View {
    var model: PocketModel
    @ObservedObject private var modules = PocketModuleRuntime.shared
    private let module = MenuBarModule.display

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s + 2) {
            if !modules.available.contains(.displays) {
                MenuBarModuleOff(module: module, explanation: "Ekran Ayarları modülü kapalı. Ayarlar › Modüller’den açabilirsin.", model: model)
            } else {
                DisplayBrightnessSection(model: model)
                NightModeSection(model: model, brightness: DisplayBrightnessService.shared, night: NightModeService.shared)
            }
        }
    }
}

private struct DisplayBrightnessSection: View {
    var model: PocketModel
    @ObservedObject private var service = DisplayBrightnessService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            SectionTitle(title: "Parlaklık", trailing: service.displays.count > 1 ? String(localized: "\(service.displays.count) ekran") : nil)
            if service.displays.isEmpty {
                Text(service.detecting ? "Ekranlar algılanıyor…" : "Parlaklığı yönetilebilen harici ekran yok.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(service.displays) { display in
                VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                    HStack(spacing: PocketSpacing.xs + 2) {
                        Text(verbatim: display.name).font(.callout).lineLimit(1)
                        Spacer(minLength: PocketSpacing.s)
                        PocketStatusBadge(text: display.active == .hardware ? String(localized: "Donanım") : String(localized: "Yazılım"),
                                          tone: display.active == .hardware ? .success : .neutral)
                            .help(display.active == .hardware ? "Monitörün kendi parlaklığı DDC/CI ile değiştirilir."
                                                              : "Görüntü yazılımla karartılır; monitörün arka ışığı değişmez.")
                    }
                    BrightnessFillSlider(title: "Parlaklık", symbol: display.level < 0.5 ? "sun.min.fill" : "sun.max.fill",
                                         value: display.level, height: 28) { service.setLevel($0, for: display.id) }
                }
            }
            // Same rule and words as the Displays page: the note matters only while a schedule is running.
            if let until = service.overrideUntil, until > Date(), service.schedule.enabled {
                Text("Elle ayarlandı; \(until.dayAndTime(date: .omitted, time: .shortened))’de çizelgeye döner.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .menuBarSection()
    }
}

private struct NightModeSection: View {
    var model: PocketModel
    @ObservedObject var brightness: DisplayBrightnessService
    @ObservedObject var night: NightModeService
    private let tint = MenuBarModule.display.tint

    var body: some View {
        let schedule = brightness.schedule
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            SectionTitle(title: "Gece modu")
            if schedule.enabled && schedule.source == .solar {
                solar(schedule.night ?? NightSettings())
            } else {
                HStack(spacing: PocketSpacing.s + 2) {
                    PocketIconTile(symbol: "moon", tint: tint, size: PocketIconSize.item)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Kapalı").font(.callout.weight(.medium))
                        Text(schedule.enabled ? "Parlaklık elle belirlenen saatlere göre değişiyor." : "Gün batımında ekranları karartıp ısıtır.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack {
                Spacer(minLength: 0)
                Button("Gece Modu Ayarları…") { MenuBarNavigation.openTool("brightness", model: model) }.controlSize(.small)
            }
        }
        .menuBarSection()
    }

    @ViewBuilder private func solar(_ settings: NightSettings) -> some View {
        switch night.status {
        case .needsLocation:
            HStack(spacing: PocketSpacing.s) {
                Text("Gün doğumu ve batımı için konum gerekli.").font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: PocketSpacing.s)
                Button("Konumu Kullan") { night.useCurrentLocation() }.controlSize(.small)
            }
        case let .paused(until):
            state(symbol: "moon.zzz", title: "Duraklatıldı",
                  detail: until.map { String(localized: "\($0.dayAndTime(date: .omitted, time: .shortened))’de yeniden başlar") }
                      ?? String(localized: "Bir istisna nedeniyle duraklatıldı"),
                  settings: settings) {
                if until != nil { Button("Yeniden aç") { night.resume() }.controlSize(.small) }
            }
        case let .active(target) where target.night > 0:
            state(symbol: "moon.fill", title: target.night >= 1 ? "Açık" : "Geçişte",
                  detail: String(localized: "Gece \(MenuBarFormatter.percent(target.night * 100, decimals: false)) · \(Int(target.kelvin)) K · parlaklık ×\(MenuBarFormatter.number(target.level, fractionDigits: 2))"),
                  settings: settings) {
                pauseButton
            }
        default:
            // Like the Displays page, a pause can be taken in the day too: tonight's start then waits an hour.
            state(symbol: "sun.max", title: "Gündüz", detail: String(localized: "Gün batımında kendiliğinden başlar"), settings: settings) {
                pauseButton
            }
        }
    }

    private var pauseButton: some View {
        Button("Bir saatliğine kapat") { night.pauseForAnHour() }.controlSize(.small)
    }

    private func state<Action: View>(symbol: String, title: LocalizedStringKey, detail: String, settings: NightSettings,
                                     @ViewBuilder action: () -> Action) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs + 2) {
            HStack(spacing: PocketSpacing.s + 2) {
                PocketIconTile(symbol: symbol, tint: tint, size: PocketIconSize.item)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout.weight(.medium))
                    Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: PocketSpacing.s)
                action()
            }
            .accessibilityElement(children: .combine)
            if let coordinate = settings.location, case let .normal(sunrise, sunset) = SolarCalculator.day(containing: Date(), at: coordinate, timeZone: .current) {
                HStack(spacing: PocketSpacing.m) {
                    Label(sunrise.dayAndTime(date: .omitted, time: .shortened), systemImage: "sunrise").help("Gün doğumu")
                    Label(sunset.dayAndTime(date: .omitted, time: .shortened), systemImage: "sunset").help("Gün batımı")
                    if let name = settings.locationName { Text(verbatim: name).lineLimit(1).foregroundStyle(.secondary) }
                }
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
}

// MARK: - Clock

/// The local time and the world clocks chosen on the Stats Bar page, ticking every second while the popover
/// is open.
private struct ClockMenuDetail: View {
    var model: PocketModel
    @ObservedObject private var store = MenuBarSettingsStore.shared
    private let module = MenuBarModule.clock
    @State private var formatters = ClockFormatterCache()

    var body: some View {
        let settings = store.preferences.settings(for: module)
        let zones = ([settings.timeZoneID.isEmpty ? TimeZone.current.identifier : settings.timeZoneID] + settings.worldClocks)
            .reduce(into: [String]()) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } }
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: PocketSpacing.s + 2) {
                ModuleHeader(module: module, value: timeText(context.date, zone: zones.first, seconds: true),
                             subtitle: dateText(context.date, zone: zones.first)) {
                    Text(verbatim: MenuBarFormatter.cityName(zones.first ?? TimeZone.current.identifier))
                    Text(verbatim: offsetText(zones.first, now: context.date))
                }
                if zones.count > 1 {
                    VStack(alignment: .leading, spacing: PocketSpacing.xs + 2) {
                        SectionTitle(title: "Dünya saatleri", trailing: "\(zones.count - 1)")
                        ForEach(zones.dropFirst(), id: \.self) { zone in
                            HStack(spacing: PocketSpacing.s) {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(verbatim: MenuBarFormatter.cityName(zone)).font(.callout)
                                    Text(verbatim: dayText(context.date, zone: zone) + " · " + offsetText(zone, now: context.date))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: PocketSpacing.s)
                                Text(verbatim: timeText(context.date, zone: zone, seconds: false))
                                    .font(.system(.title3, design: .rounded, weight: .medium)).monospacedDigit()
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .menuBarSection()
                } else {
                    Text("Başka bir şehrin saatini görmek için İstatistik Çubuğu sayfasından dünya saati ekle.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .menuBarSection()
                }
                Button("Dünya Saatlerini Düzenle…") { MenuBarNavigation.openBarStudio(module, model: model) }
                    .controlSize(.small)
            }
        }
    }

    private func zone(_ identifier: String?) -> TimeZone { identifier.flatMap(TimeZone.init(identifier:)) ?? .current }

    private func timeText(_ date: Date, zone identifier: String?, seconds: Bool) -> String {
        formatters.string(from: date, template: seconds ? "jms" : "jm", timeZone: zone(identifier))
    }

    private func dateText(_ date: Date, zone identifier: String?) -> String {
        formatters.string(from: date, template: "EEEEdMMMMy", timeZone: zone(identifier))
    }

    /// "Bugün", "Yarın" or "Dün" relative to this Mac's calendar day.
    private func dayText(_ date: Date, zone identifier: String) -> String {
        switch CalendarDayOffset.days(at: date, in: zone(identifier), relativeTo: .current) {
        case 0: return String(localized: "Bugün")
        case 1: return String(localized: "Yarın")
        case -1: return String(localized: "Dün")
        default: return dateText(date, zone: identifier)
        }
    }

    /// "GMT+3", or the hour difference to this Mac ("+7 sa") when it differs.
    private func offsetText(_ identifier: String?, now: Date) -> String {
        let seconds = zone(identifier).secondsFromGMT(for: now)
        let hours = Double(seconds) / 3600
        let sign = hours < 0 ? "−" : "+"
        let magnitude = abs(hours)
        let text = magnitude == magnitude.rounded() ? String(Int(magnitude)) : MenuBarFormatter.number(magnitude, fractionDigits: 1)
        return "GMT\(sign)\(text)"
    }
}
