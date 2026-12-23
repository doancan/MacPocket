import AppKit
import Darwin
import MacPocketCore
import MacPocketUI
import SwiftUI

enum ProcessScope: String, CaseIterable, Identifiable {
    case all = "Tümü", app = "Uygulamalar", background = "Arka plan", system = "Sistem"
    var id: String { rawValue }
    var localizedTitle: LocalizedStringKey {
        switch self {
        case .all: "Tümü"
        case .app: "Uygulamalar"
        case .background: "Arka plan"
        case .system: "Sistem"
        }
    }
}

/// Matches a process by name, PID or user. Case- and diacritic-insensitive without a locale, so the result
/// does not depend on the system language (a Turkish locale would otherwise pair "I" with "ı", not "i").
enum ProcessSearch {
    static func matches(_ entry: ProcessEntry, query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let needle = foldDotlessI(query)
        return foldDotlessI(entry.name).range(of: needle, options: options) != nil
            || String(entry.pid).contains(query)
            || foldDotlessI(entry.user).range(of: needle, options: options) != nil
    }

    /// "ı" has no diacritic to fold and no case pair in a non-Turkish comparison, so it is mapped to "i" first:
    /// typing "ısık" finds "isik" and "ISIK" finds "ışık" whichever keyboard the person uses.
    private static func foldDotlessI(_ text: String) -> String {
        text.replacingOccurrences(of: "ı", with: "i")
    }
}

/// The "Tür" column and inspector row: what a process is, and for one MacPocket cannot end, why.
enum ProcessKindText {
    static func title(_ kind: ProcessKind, canTerminate: Bool) -> String {
        switch kind {
        case .system: String(localized: "Sistem")
        case _ where !canTerminate: String(localized: "Korunuyor")
        case .application: String(localized: "Uygulama")
        case .background: String(localized: "Arka plan")
        }
    }

    static func help(_ kind: ProcessKind, canTerminate: Bool) -> String? {
        switch kind {
        case .system: String(localized: "root gibi başka bir hesaba ait. macOS, bellek kullanımını okumaya ve sonlandırmaya izin vermez.")
        case _ where !canTerminate: String(localized: "Oturumun çalışması için gereken bir macOS süreci; MacPocket sonlandırmaz.")
        default: nil
        }
    }
}

/// What the person set in the Görev Yöneticisi list (search, scope, sort, selection). The page keeps it, so it
/// survives a look at another tab.
@MainActor @Observable
package final class ProcessListState {
    var search = ""
    var scope = ProcessScope.all
    var selectedPID: Int32?
    var selectedIdentity: ProcessIdentity?
    /// A column key of `ProcessNativeTable`.
    package var sortKey = "cpu"
    package var sortAscending = false
    /// The first resident size seen per process: the "Büyüme" column counts from it.
    var growthBaselines: [ProcessIdentity: UInt64] = [:]
    /// Counts the times a row was chosen from outside the table; the table scrolls that row into view.
    private(set) var revealRequest = 0

    package init() {}

    /// Selects `entry` and clears what would hide it. The identity is set with the PID: the row may lie past the
    /// first rows, and the shortened list keeps only a selected identity.
    func choose(_ entry: ProcessEntry) {
        search = ""
        scope = .all
        selectedIdentity = entry.identity
        selectedPID = entry.pid
        revealRequest += 1
    }
}

/// The Görev Yöneticisi tab of Sistem İzleme: every process, with details and termination. The page owns the heading.
package struct ProcessesView: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    package static let searchItems = [groupsByApp, columns]
    private static let groupsByApp = SettingsSearchItem("processes.groupByApp", section: "", title: "Uygulamaya göre grupla",
                                                        keywords: "group by app")

    var model: any ProcessListSource
    @Bindable var state: ProcessListState
    @Binding var focusSearch: Bool
    /// The forgotten-process guard while its module is on; nil hides its findings.
    let forgottenGuard: ForgottenGuardService?
    let finishWatcher: ProcessFinishWatcher
    @FocusState private var searchFocused: Bool
    @State private var pendingEntry: ProcessEntry?
    @State private var pendingForce = false
    @State private var confirmTermination = false
    /// The last termination's outcome; this page's own, so another tool's stop never shows here.
    @State private var terminationStatus: String?
    /// Why "Notify When Finished" or "Keep Awake Until It Ends" could not start, or that it did.
    @State private var finishWatchMessage: String?
    /// Why a right-click action (open the folder, copy the command line) could not be done.
    @State private var menuActionMessage: String?
    @AppStorage("manager.showUser") private var showUser = true
    @AppStorage("manager.showThreads") private var showThreads = true
    @AppStorage(ProcessCPUUsers.groupsByAppKey) private var groupByApp = true
    @AppStorage("manager.showGrowth") private var showGrowth = true
    @AppStorage("manager.showFolder") private var showFolder = false
    @AppStorage("manager.showAllRows") private var showAllRows = false
    /// The processes folded by application and the figures above the table; rebuilt once per sample, not per
    /// body pass.
    @State private var groups = ProcessGroups()
    @State private var summary = ProcessSummary()
    @State private var origin = ProcessOrigin()
    @State private var growth: [Int32: Int64] = [:]

    /// The rows shown when the person has not asked for all of them: a thousand rows rebuilt every sample made the
    /// list stutter, and the busiest processes are what a task manager is opened for.
    static let defaultRowLimit = 60

    package init(model: any ProcessListSource, state: ProcessListState, focusSearch: Binding<Bool>,
                 forgottenGuard: ForgottenGuardService?, finishWatcher: ProcessFinishWatcher) {
        self.model = model
        self.state = state
        _focusSearch = focusSearch
        self.forgottenGuard = forgottenGuard
        self.finishWatcher = finishWatcher
    }

    /// Filters and sorts the process list, then keeps its first rows unless all were asked for (or a search is typed:
    /// a search has to find any process). `body` evaluates it once and passes the result down.
    private func filteredProcesses() -> (rows: [ProcessEntry], total: Int) {
        let filtered = groups.rows.filter { (entry: ProcessEntry) in
            guard ProcessSearch.matches(entry, query: state.search) else { return false }
            switch state.scope {
            case .all: return true
            case .app: return kind(of: entry) == .application
            case .system: return kind(of: entry) == .system
            case .background: return kind(of: entry) == .background
            }
        }
        let sorted = ProcessOrdering.sorted(filtered, key: state.sortKey, ascending: state.sortAscending, growth: growth)
        let limit = showAllRows || !state.search.isEmpty ? nil : Self.defaultRowLimit
        return (ProcessRowLimit.apply(sorted, limit: limit, keeping: state.selectedIdentity), sorted.count)
    }

    @PocketReduceMotion private var reduceMotion

    package var body: some View {
        let (visible, total) = filteredProcesses()
        let selected = state.selectedIdentity.flatMap { identity in visible.first { $0.identity == identity } }

        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            if let forgottenGuard {
                ForgottenFindingsSection(service: forgottenGuard)
            }
            controls
            summaryStrip
            HStack(spacing: 0) {
                processTable(visible, selected: selected)
                // The details open only for a selected process; until then the table gets the whole width.
                if selected != nil {
                    Divider()
                    inspector(selected)
                        .frame(width: 280)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: selected?.identity)
            // The AppKit table paints square rows and header; the card's corners clip them.
            .clipShape(RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
            .pocketCard(padding: 0, radius: PocketRadius.medium)
            residualRow
            footer(visibleCount: visible.count, total: total)
            if let pid = model.terminatingPID {
                PocketMessage(String(localized: "PID \(String(pid)): istek gönderildi; çıkış bekleniyor."), tone: .accent)
            } else if let terminationStatus {
                PocketMessage(terminationStatus, tone: .accent)
            }
            if let finishWatchMessage {
                PocketMessage(finishWatchMessage, tone: .accent)
            }
            if let menuActionMessage {
                PocketMessage(menuActionMessage, tone: .warning)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { if !model.paused { await model.refresh(includeProcesses: nil) } }
        .onChange(of: focusSearch, initial: true) { _, requested in
            guard requested else { return }
            focusSearch = false
            // The field is created in this same update, so the focus is set after it exists.
            Task { @MainActor in searchFocused = true }
        }
        .onChange(of: model.lastUpdate, initial: true) { _, _ in regroup() }
        .onChange(of: groupByApp) { _, _ in regroup() }
        .onChange(of: state.search.isEmpty) { _, _ in regroup() }
        .onChange(of: state.selectedPID) { _, pid in
            state.selectedIdentity = pid.flatMap { pid in visible.first { $0.pid == pid }?.identity }
            menuActionMessage = nil
        }
        .onChange(of: state.search) { _, _ in validateSelection(in: visible) }
        .onChange(of: state.scope) { _, _ in validateSelection(in: visible) }
        .onChange(of: model.lastUpdate) { _, _ in validateSelection(in: visible) }
        .alert(pendingForce ? "Süreç zorla sonlandırılsın mı?" : "Süreç sonlandırılsın mı?", isPresented: $confirmTermination) {
            Button("Vazgeç", role: .cancel) { pendingEntry = nil }
            Button(pendingForce ? "Zorla Sonlandır" : "Sonlandır", role: .destructive) {
                if let entry = pendingEntry {
                    let force = pendingForce
                    Task {
                        if let status = await model.terminate(entry, force: force) { terminationStatus = status }
                    }
                }
                pendingEntry = nil
            }
        } message: {
            if let entry = pendingEntry {
                let note: LocalizedStringKey = if pendingForce {
                    "Kaydedilmemiş değişiklikler kaybolabilir."
                } else if model.appPIDs.contains(entry.pid) {
                    "Uygulamaya çıkış isteği gönderilir; kaydedilmemiş belgeler için soru sorabilir."
                } else {
                    "Normal sonlandırma isteği gönderilecek."
                }
                let message = Text("\(entry.name) · PID \(String(entry.pid))\n\(Text(note))")
                if let limit = ShortLivedCPUText.terminationNote(entry) { Text("\(message)\n\(Text(verbatim: limit))") } else { message }
            }
        }
    }

    // MARK: - Sections

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: PocketSpacing.m) {
                searchField
                scopePicker
                Spacer(minLength: PocketSpacing.s)
                groupToggle
                columnsMenu
            }
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                HStack(spacing: PocketSpacing.m) {
                    searchField
                    groupToggle
                    columnsMenu
                }
                scopePicker
            }
        }
    }

    private var searchField: some View {
        PocketSearchField("Ad, PID veya kullanıcı ara…", text: $state.search, focus: $searchFocused)
            .frame(minWidth: 150, maxWidth: 260)
            .accessibilityLabel("Süreç ara")
    }

    private var scopePicker: some View {
        Picker("Kapsam", selection: $state.scope) {
            ForEach(ProcessScope.allCases) { Text($0.localizedTitle).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Kapsam")
        .fixedSize()
        .help("Süreçleri türüne göre filtrele")
    }

    private var groupToggle: some View {
        Toggle(isOn: $groupByApp) { Label(Self.groupsByApp.title, systemImage: "square.stack.3d.up") }
            .toggleStyle(.button)
            .fixedSize()
            .help("Bir uygulamanın yardımcı süreçlerini tek satırda topla. Aramada liste her zaman düzdür.")
            .settingsSearchAnchor(Self.groupsByApp)
    }

    /// Folds by application unless a search is typed: searching for a helper must find the helper itself.
    private func regroup() {
        groups = ProcessGrouping.rows(own: model.processes, otherUsers: model.otherUserProcesses, appPIDs: model.appPIDs,
                                      groupsByApp: groupByApp && state.search.isEmpty)
        origin = ProcessOrigin(own: model.processes, otherUsers: model.otherUserProcesses)
        summary = ProcessSummary.make(all: model.processes + model.otherUserProcesses, rows: groups.rows)
        ProcessGrowth.update(&state.growthBaselines, with: model.processes)
        growth = ProcessGrowth.deltas(rows: groups.rows, members: groups.members, baselines: state.growthBaselines)
    }

    /// The busiest processes move to a line of their own where one line has no room for every value.
    private var summaryStrip: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: PocketSpacing.l) {
                figures
                Spacer(minLength: PocketSpacing.s)
                busiestProcesses
            }
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                HStack(spacing: PocketSpacing.l) { figures }
                HStack(spacing: PocketSpacing.l) { busiestProcesses }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout)
        .lineLimit(1)
        .padding(.horizontal, PocketSpacing.m)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var figures: some View {
        figure("Süreç", summary.processCount.formatted())
        figure("İş parçacığı", summary.threadCount.formatted())
        if let cpu = model.system?.cpuTotalPercent { figure("CPU", pocketPercent(cpu, decimals: true)) }
        if let system = model.system, let used = system.usedMemoryBytes {
            figure("Bellek", "\(pocketBytes(used)) / \(pocketBytes(system.physicalMemoryBytes))")
        }
    }

    @ViewBuilder private var busiestProcesses: some View {
        if let top = summary.topCPU, top.cpuPercent > 0 {
            busiest("En çok CPU", top, value: pocketProcessCPU(top.cpuPercent))
        }
        if let top = summary.topMemory {
            busiest("En çok bellek", top, value: pocketBytes(top.memoryBytes))
        }
    }

    private func figure(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack(spacing: PocketSpacing.xs) {
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit().fontWeight(.medium)
        }
        .accessibilityElement(children: .combine)
    }

    /// A busiest-process chip: one click selects it in the table (and clears a filter that would hide it).
    private func busiest(_ title: LocalizedStringKey, _ entry: ProcessEntry, value: String) -> some View {
        Button {
            state.choose(entry)
        } label: {
            HStack(spacing: PocketSpacing.xs) {
                Text(title).foregroundStyle(.secondary)
                Text(verbatim: "\(entry.name) · \(value)").monospacedDigit().fontWeight(.medium)
            }
        }
        .buttonStyle(.plain)
        .help("Tabloda seç")
    }

    private static let columns = SettingsSearchItem("processes.columns", section: "", title: "Sütunlar",
                                                    keywords: "columns user threads growth folder kullanıcı iş parçacığı büyüme klasör")

    private var columnsMenu: some View {
        Menu {
            Toggle("Kullanıcı", isOn: $showUser)
            Toggle("İş parçacığı", isOn: $showThreads)
            Toggle("Büyüme", isOn: $showGrowth)
            Toggle("Klasör", isOn: $showFolder)
            Divider()
            Button("Büyümeyi Sıfırla") {
                state.growthBaselines = [:]
                regroup()
            }
        } label: {
            Label(Self.columns.title, systemImage: "rectangle.split.3x1")
        }
        .fixedSize()
        .help("Tabloda gösterilecek isteğe bağlı sütunlar")
        .settingsSearchAnchor(Self.columns)
    }

    private func processTable(_ visible: [ProcessEntry], selected: ProcessEntry?) -> some View {
        ProcessNativeTable(entries: visible, selection: $state.selectedPID, revealRequest: state.revealRequest,
                           showUser: showUser, showThreads: showThreads, showGrowth: showGrowth, showFolder: showFolder, growth: growth, origin: origin,
                           icon: { entry in
                               model.appPIDs.contains(entry.pid) ? NSRunningApplication(processIdentifier: entry.pid)?.icon : nil
                           },
                           kind: kind(of:),
                           sortKey: state.sortKey, sortAscending: state.sortAscending,
                           canSignal: canSignal,
                           requestTermination: requestTermination,
                           isWatchedForFinish: { finishWatcher.isWatching($0) },
                           toggleFinishWatch: toggleFinishWatch,
                           isKeepingAwakeUntilExit: { model.isKeepingAwake(until: $0.identity) },
                           toggleKeepAwakeUntilExit: toggleKeepAwakeUntilExit,
                           report: { menuActionMessage = $0 },
                           sort: { key, ascending in
                               state.sortKey = key
                               state.sortAscending = ascending
                           })
        .overlay { tableOverlay(isEmpty: visible.isEmpty) }
    }

    @ViewBuilder
    private func tableOverlay(isEmpty: Bool) -> some View {
        if model.processes.isEmpty {
            if let error = model.error {
                PocketMessage(error, error: true).padding(PocketSpacing.l)
            } else if model.paused {
                ContentUnavailableView("Ölçüm duraklatıldı", systemImage: "pause.circle",
                                       description: Text("Süreçleri görmek için canlı ölçümü sürdür."))
            } else {
                ProgressView("Süreçler okunuyor…").controlSize(.small)
            }
        } else if isEmpty {
            if state.search.isEmpty {
                ContentUnavailableView("Bu kapsamda süreç yok", systemImage: "list.bullet.rectangle",
                                       description: Text("Farklı bir kapsam seç."))
            } else {
                ContentUnavailableView.search(text: state.search)
            }
        }
    }

    /// What the list does not account for, so it adds up to the header. Pinned below the table whatever the
    /// sort is, not selectable, and absent when the list is filtered (a filtered list is not the whole Mac).
    @ViewBuilder private var residualRow: some View {
        if state.search.isEmpty, state.scope == .all, let residual = model.unattributedCPUPercent {
            HStack(spacing: PocketSpacing.s) {
                Image(systemName: "gearshape.2").foregroundStyle(.secondary)
                Text("kernel_task ve diğerleri")
                Spacer(minLength: PocketSpacing.s)
                Text(pocketProcessCPU(residual * Double(ProcessInfo.processInfo.activeProcessorCount))).monospacedDigit()
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, PocketSpacing.m)
            .help("macOS çekirdeğinin kendi işi (kernel_task) ile hangi süreçten geldiği belirlenemeyen kısa işler. Satırlarla birlikte Mac’in toplam CPU kullanımını verir.")
            .accessibilityElement(children: .combine)
        }
    }

    private var cpuScale: ProcessCPUScale { ProcessCPUScale.load(from: .standard) }

    private func footer(visibleCount: Int, total: Int) -> some View {
        let scale = cpuScale
        let cores = ProcessInfo.processInfo.activeProcessorCount
        return HStack(spacing: PocketSpacing.s) {
            let count = ProcessFooterCount(shownRows: visibleCount, ownProcesses: model.processes.count,
                                           otherUserProcesses: model.otherUserProcesses.count, unreadable: model.unreadableCount)
            Text(verbatim: count.text).help(count.help)
            if total > Self.defaultRowLimit && state.search.isEmpty {
                Button(showAllRows ? "İlk \(Self.defaultRowLimit) satırı göster" : "Tümünü göster (\(total))") { showAllRows.toggle() }
                    .buttonStyle(.link)
                    .foregroundStyle(.link)
                    .help(showAllRows ? "Listeyi en çok kaynak kullanan satırlarla sınırla" : "Tüm süreçleri listele; çok sayıda satır listeyi yavaşlatabilir")
            }
            Spacer(minLength: PocketSpacing.s)
            Label(scale.footerNote(logicalCPUCount: cores), systemImage: "info.circle")
                .help(scale.footerHelp(logicalCPUCount: cores))
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }

    // MARK: - Inspector

    @ViewBuilder
    private func inspector(_ selected: ProcessEntry?) -> some View {
        if let entry = selected {
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.m) {
                    inspectorHeader(entry)
                    Grid(alignment: .leading, horizontalSpacing: PocketSpacing.m, verticalSpacing: PocketSpacing.s) {
                        detail("Kullanıcı", entry.user)
                        detail("Tür", ProcessKindText.title(kind(of: entry), canTerminate: entry.canTerminate))
                        detail("Üst süreç", String(entry.parentPID))
                        if let path = origin.path(to: entry) { detail("Başlatan", path).help(path) }
                        detail("CPU", cpuText(entry))
                        if let shortLived = entry.shortLivedCPUPercent, ShortLivedCPUText.matters(entry) {
                            detail("Kısa süreli süreçler", pocketProcessCPU(shortLived))
                            if let names = ShortLivedCPUText.names(entry) { detail("Son bitenler", names) }
                        }
                        detail("Bellek", entry.memorySampleAvailable && !entry.memoryIsResidentSize ? pocketBytes(entry.memoryBytes) : String(localized: "Okunamıyor"))
                        detail("Yerleşik bellek (RSS)", entry.memorySampleAvailable ? pocketBytes(entry.residentBytes) : String(localized: "Okunamıyor"))
                        detail("İş parçacığı", entry.threadCount.map { String($0) } ?? "—")
                        detail("Başlangıç", Date(timeIntervalSince1970: Double(entry.identity.startSeconds))
                            .dayAndTime(date: .abbreviated, time: .shortened))
                    }
                    .font(.callout)
                    .monospacedDigit()
                    if let members = groups.members[entry.pid] { groupMembers(members) }
                    Text(verbatim: entry.command.isEmpty ? String(localized: "Çalıştırılabilir dosya yolu okunamıyor") : entry.command)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(PocketSpacing.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PocketTheme.group, in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
                    Divider()
                    actions(entry)
                }
                .padding(PocketSpacing.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// The share and the number of cores it means: a full core reads as a small share of the whole Mac.
    private func cpuText(_ entry: ProcessEntry) -> String {
        guard entry.cpuSampleAvailable else {
            // Once the others are measured, a missing value will not come with the next sample.
            return kind(of: entry) == .system && model.unattributedCPUPercent != nil
                ? String(localized: "Okunamıyor") : String(localized: "Örnek bekleniyor")
        }
        let cores = MenuBarFormatter.number(entry.cpuPercent / 100, fractionDigits: 1)
        return String(localized: "\(pocketProcessCPU(entry.cpuPercent)) · \(cores) çekirdek")
    }

    /// The busiest processes behind a group row. Resident sizes of processes that share pages overlap, so the
    /// total can exceed what the application really holds.
    private func groupMembers(_ members: [ProcessEntry]) -> some View {
        let shown = members.prefix(Self.shownGroupMembers)
        return VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Text("\(members.count) süreç").font(.subheadline.weight(.semibold))
            Grid(alignment: .leading, horizontalSpacing: PocketSpacing.m, verticalSpacing: PocketSpacing.xs) {
                ForEach(shown) { member in
                    GridRow {
                        Text(verbatim: member.name).lineLimit(1).truncationMode(.middle)
                        Text(member.cpuSampleAvailable ? pocketProcessCPU(member.cpuPercent) : "—")
                            .gridColumnAlignment(.trailing)
                        Text(member.memorySampleAvailable ? pocketBytes(member.memoryBytes) : "—")
                            .gridColumnAlignment(.trailing)
                    }
                }
            }
            .font(.caption)
            .monospacedDigit()
            if members.count > shown.count {
                Text("ve \(members.count - shown.count) süreç daha").font(.caption).foregroundStyle(.secondary)
            }
            Text("Ortak bellek sayfaları her süreçte yeniden sayıldığı için toplam bellek gerçek kullanımdan büyük görünebilir.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private static let shownGroupMembers = 8

    private func inspectorHeader(_ entry: ProcessEntry) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            processIcon(entry)
            Text(entry.name)
                .font(.headline)
                .textSelection(.enabled)
                .lineLimit(2)
            HStack(spacing: PocketSpacing.s) {
                Text(verbatim: "PID \(String(entry.pid))")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
                if !entry.canTerminate {
                    PocketStatusBadge(text: "Korunan süreç", systemImage: "lock.shield", tone: .warning)
                        .help("macOS oturumu için kritik, sisteme veya başka bir kullanıcıya ait süreçler MacPocket'ten sonlandırılamaz.")
                }
            }
        }
    }

    @ViewBuilder
    private func processIcon(_ entry: ProcessEntry) -> some View {
        if model.appPIDs.contains(entry.pid),
           let url = NSRunningApplication(processIdentifier: entry.pid)?.bundleURL {
            PocketAppIcon(url: url, size: 40)
        } else {
            Image(systemName: entry.canTerminate ? "gearshape.2" : "lock.shield")
                .font(.title2)
                .foregroundStyle(entry.canTerminate ? PocketTheme.accent : .secondary)
                .frame(width: 40, height: 40)
                .background(PocketTheme.group, in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
                .accessibilityHidden(true)
        }
    }

    private func actions(_ entry: ProcessEntry) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Button { requestTermination(entry, force: false) } label: {
                Label("Sonlandır", systemImage: "stop.circle").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .disabled(!canSignal(entry))
            .help(model.appPIDs.contains(entry.pid)
                  ? LocalizedStringKey("Uygulamadan çıkmasını ister; kaydedilmemiş belgeler için soru sorabilir")
                  : LocalizedStringKey("Normal sonlandırma isteği (SIGTERM) gönderir"))
            Button(role: .destructive) { requestTermination(entry, force: true) } label: {
                Label("Zorla Sonlandır", systemImage: "xmark.octagon").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .controlSize(.large)
            .disabled(!canSignal(entry))
            .help("Süreci hemen durdurur (SIGKILL); kaydedilmemiş değişiklikler kaybolabilir")
            if groups.members[entry.pid] != nil {
                Text("Sonlandırma uygulamanın ana sürecine gider; yardımcı süreçleri onunla birlikte kapanır.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(entry.canTerminate
                 ? "İşlem, sürecin kimliği yeniden doğrulandıktan sonra uygulanır."
                 : "Bu süreç korunuyor veya sonlandırma erişimi bulunmuyor.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func detail(_ title: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .textSelection(.enabled)
        }
    }

    // MARK: - Actions

    private func canSignal(_ entry: ProcessEntry) -> Bool { entry.canTerminate && model.terminatingPID == nil }

    private func kind(of entry: ProcessEntry) -> ProcessKind {
        ProcessKind.of(entry, isApplication: model.appPIDs.contains(entry.pid), userID: getuid())
    }

    private func toggleFinishWatch(_ entry: ProcessEntry) {
        let watcher = finishWatcher
        if watcher.isWatching(entry) {
            watcher.stopWatching(entry)
            finishWatchMessage = nil
            return
        }
        Task {
            finishWatchMessage = switch await watcher.watch(entry) {
            case nil: String(localized: "\(entry.name) bitince bildirim gönderilecek.")
            case .notificationsOff: String(localized: "Bildirimler kapalı; bildirimi görmek için Sistem Ayarları’nda MacPocket’a izin ver.")
            case .processGone: String(localized: "Süreç artık çalışmıyor.")
            }
        }
    }

    private func toggleKeepAwakeUntilExit(_ entry: ProcessEntry) {
        Task {
            if model.isKeepingAwake(until: entry.identity) {
                await model.stopKeepAwake()
                finishWatchMessage = nil
                return
            }
            finishWatchMessage = switch await model.keepAwakeUntilExit(of: entry) {
            case .started(let replacedName?):
                String(localized: "Mac, \(replacedName) yerine \(entry.name) bitene kadar uyanık tutulacak.")
            case .started(nil): String(localized: "Mac, \(entry.name) bitene kadar uyanık tutulacak.")
            case .processGone: String(localized: "Süreç artık çalışmıyor.")
            case .failed: String(localized: "Uyanık tutma başlatılamadı.")
            }
        }
    }

    private func requestTermination(_ entry: ProcessEntry, force: Bool) {
        pendingEntry = entry
        pendingForce = force
        confirmTermination = true
    }

    private func validateSelection(in visible: [ProcessEntry]) {
        // The list is empty while the tab is not shown and until the first sample after it opens again: that is not a
        // reason to forget the selection.
        guard let identity = state.selectedIdentity, !model.processes.isEmpty else { return }
        if !visible.contains(where: { $0.identity == identity }) {
            state.selectedPID = nil
            state.selectedIdentity = nil
        }
    }
}

/// The footer's count: rows shown out of all processes listed, with what could and couldn't be read in its help, so the
/// line stays short.
struct ProcessFooterCount: Equatable {
    let shownRows: Int
    let ownProcesses: Int
    let otherUserProcesses: Int
    let unreadable: Int

    var text: String { String(localized: "\(shownRows) satır · \(ownProcesses + otherUserProcesses) süreç") }

    var help: String {
        let readable = String(localized: "\(ownProcesses) sürecin kullanımı okunuyor; diğer hesapların \(otherUserProcesses) sürecinin yalnız CPU kullanımı okunabiliyor.")
        guard unreadable > 0 else { return readable }
        return readable + " " + String(localized: "\(unreadable) süreç ölçüm sırasında kapandı ya da okunamadı.")
    }
}
