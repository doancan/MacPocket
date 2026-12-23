import MacPocketCore
import MacPocketUI
import OSLog
import SwiftUI

@MainActor
final class PeripheralsModel: ObservableObject {
    typealias ReadUSB = @Sendable () -> [USBDevice]
    typealias ReadThunderbolt = @Sendable () async throws -> [ThunderboltPort]
    /// What changed in the I/O Registry since the page last looked.
    struct HardwareChange: OptionSet, Sendable {
        let rawValue: Int
        /// A USB device or Thunderbolt switch appeared or went away, or the Mac woke.
        static let devices = HardwareChange(rawValue: 1 << 0)
        /// A disk appeared or went away; only the inspector lists disks.
        static let disks = HardwareChange(rawValue: 1 << 1)
    }
    /// Yields the changes since the previous element; a slow consumer gets them merged, never dropped.
    typealias HardwareChanges = @MainActor () -> AsyncStream<HardwareChange>

    @Published private(set) var devices: [USBDevice] = []
    @Published private(set) var ports: [ThunderboltPort] = []
    @Published private(set) var loaded = false
    @Published private(set) var refreshing = false
    @Published private(set) var thunderboltLoaded = false
    @Published private(set) var error: String?
    @Published var showHubs = false {
        didSet { defaults.set(showHubs, forKey: Self.showHubsKey) }
    }
    /// The USB device or Thunderbolt device whose unplug effects the inspector shows.
    @Published private(set) var selection: CableTarget?
    /// "Çıkarırsam ne olur?": what depends on the selection. It shares this page's hardware observation.
    let impact: CableImpactModel

    private static let showHubsKey = "MacPocket.peripherals.showHubs"
    private let readUSB: ReadUSB
    private let readThunderbolt: ReadThunderbolt
    private let hardwareChanges: HardwareChanges
    private let defaults: UserDefaults
    private var thunderboltRefreshQueued = false
    /// Yenile and a hardware change can read USB at once; only the newest read may publish its list.
    private var usbReadGeneration = 0

    init(readUSB: @escaping ReadUSB = { USBDeviceReader.read() },
         readThunderbolt: @escaping ReadThunderbolt = PeripheralsModel.readThunderboltReport,
         hardwareChanges: @escaping HardwareChanges = { PeripheralsModel.registryChanges() },
         impact: CableImpactModel = CableImpactModel(),
         defaults: UserDefaults = .standard) {
        self.readUSB = readUSB
        self.readThunderbolt = readThunderbolt
        self.hardwareChanges = hardwareChanges
        self.impact = impact
        self.defaults = defaults
        showHubs = defaults.bool(forKey: Self.showHubsKey)
    }

    /// Reads once, then again after every hardware change until the task is cancelled. Nothing polls: a
    /// Thunderbolt-only device such as an SSD adds no USB device, so the registry notifications cover both.
    func run() async {
        // Subscribe before the first read so a device plugged in during it is not missed.
        let changes = hardwareChanges()
        await reload()
        // The stream keeps the newest change while a reload runs, so a plug-in during a slow System Information
        // read leads to one more reload instead of being dropped.
        for await change in changes {
            // System Information takes seconds of CPU; a disk event (a mounted image) changes no port.
            if change.contains(.devices) {
                await reload()
            } else {
                await impact.refreshIfHardwareChanged()
            }
        }
        impact.stop()
    }

    /// Yenile: every list, and the inspector's inventory when it has one.
    func refreshAll() async {
        async let lists: Void = reload()
        if impact.loaded { await impact.refresh() }
        await lists
    }

    func reload() async {
        let readUSB = self.readUSB
        usbReadGeneration += 1
        let generation = usbReadGeneration
        let devices = await Task.detached(priority: .utility) { readUSB() }.value
        // A newer reload started meanwhile and does everything below with fresher data.
        guard !Task.isCancelled, generation == usbReadGeneration else { return }
        if devices != self.devices { self.devices = devices }
        loaded = true
        // System Information takes seconds; the inspector's registry check does not wait for it.
        async let thunderbolt: Void = refreshThunderbolt()
        async let inspector: Void = impact.refreshIfHardwareChanged()
        _ = await (thunderbolt, inspector)
        if let selection, !isPresent(selection) { await select(nil) }
    }

    func select(_ target: CableTarget?) async {
        guard target != selection else { return }
        selection = target
        await impact.inspect(target)
    }

    /// A selected device that was unplugged leaves the list; its stale inspector goes with it.
    private func isPresent(_ target: CableTarget) -> Bool {
        switch target {
        case .usbDevice(let id): devices.contains { $0.id == id }
        case .thunderboltDevice(let uid):
            // System Information can fail or lag; only a read that succeeded can say a device is gone.
            error != nil || ports.contains { $0.devices.contains { $0.switchUID == uid } }
        }
    }

    /// A request that arrives while System Information is still running (Yenile, then a plug-in) may describe
    /// hardware the running read has missed, so it queues exactly one more read.
    private func refreshThunderbolt() async {
        guard !refreshing else { thunderboltRefreshQueued = true; return }
        refreshing = true
        defer { refreshing = false; thunderboltLoaded = true }
        repeat {
            thunderboltRefreshQueued = false
            do {
                let ports = try await readThunderbolt()
                try Task.checkCancellation()
                if ports != self.ports { self.ports = ports }
                error = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
        } while thunderboltRefreshQueued && !Task.isCancelled
    }

    private static let readThunderboltReport: ReadThunderbolt = {
        let result = try await BoundedProcess.run(ThunderboltReport.executable, ThunderboltReport.arguments, timeout: 20)
        guard result.status == 0 else {
            throw NSError(domain: "MacPocket.Thunderbolt", code: Int(result.status),
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "Thunderbolt bilgileri okunamadı. Yeniden dene.")])
        }
        return ThunderboltReport.parse(Data(result.output.utf8))
    }

    /// USB devices and Thunderbolt switches (every `IOThunderboltSwitchType…` subclass) appearing or going away,
    /// and disks, whose media can appear after their device and which the inspector lists.
    static func registryChanges() -> AsyncStream<HardwareChange> {
        let (stream, continuation) = AsyncStream.makeStream(of: HardwareChange.self, bufferingPolicy: .bufferingNewest(1))
        let send: @MainActor (HardwareChange) -> Void = { change in
            // The buffer holds one element; fold a change it replaced into the new one so neither is lost.
            var merged = change
            while case .dropped(let replaced) = continuation.yield(merged), !merged.isSuperset(of: replaced) {
                merged.formUnion(replaced)
            }
        }
        let devices = TrackpadHardwareObservation(matching: ["IOUSBHostDevice", "IOThunderboltSwitch"])
        let disks = TrackpadHardwareObservation(matching: ["IOMedia"])
        let devicesStarted = devices.start(receive: { _ in send(.devices) })
        let disksStarted = disks.start(receive: { _ in send(.disks) })
        if !devicesStarted || !disksStarted {
            Logger(subsystem: "com.doancan.MacPocket", category: "Peripherals")
                .error("I/O Registry notifications could not start; the list updates only on manual refresh")
        }
        // The stream owns the observations; they stop when the page's task ends.
        continuation.onTermination = { _ in Task { @MainActor in devices.stop(); disks.stop() } }
        return stream
    }

    /// Hubs are plumbing; hidden by default, their children move up to the hub's level.
    var visibleRows: [USBTreeRow] { USBTree.rows(devices, includeHubs: showHubs) }

    var hubCount: Int { devices.filter(\.isHub).count }
}

struct PeripheralsView: View {
    @StateObject private var model: PeripheralsModel
    /// Wide enough to show the inspector beside the lists; narrower windows stack it below them.
    @State private var sideBySide = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let observesHardware: Bool
    private static let inspectorID = "peripherals.inspector"

    /// An autoclosure, so a parent re-render does not build a model that `@StateObject` would throw away.
    init(model: @autoclosure @escaping () -> PeripheralsModel = PeripheralsModel(), observesHardware: Bool = true) {
        _model = StateObject(wrappedValue: model())
        self.observesHardware = observesHardware
    }

    /// Below this width the lists would squeeze the speed and power columns.
    nonisolated private static let sideBySideWidth: CGFloat = 860
    private static let inspectorWidth: CGFloat = 340

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "USB ve Thunderbolt",
                              subtitle: "Takılı aygıtları, bağlantı hızlarını ve gücü gör; bir kabloyu çekmeden önce neyin etkileneceğini öğren.",
                              icon: "cable.connector") {
                Button { Task { await model.refreshAll() } } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                    .disabled(model.refreshing || model.impact.loading)
            }
            if sideBySide {
                HStack(alignment: .top, spacing: PocketSpacing.l) {
                    ScrollView { lists.padding(.bottom, PocketSpacing.l) }
                        .frame(maxWidth: .infinity)
                    ScrollView { CableImpactPanel(model: model.impact).padding(.bottom, PocketSpacing.l) }
                        .frame(width: Self.inspectorWidth)
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: PocketSpacing.l) {
                            lists
                            CableImpactPanel(model: model.impact).id(Self.inspectorID)
                        }
                        .padding(.bottom, PocketSpacing.l)
                    }
                    // Stacked below the lists, the answer would be off screen; bring it into view.
                    .onChange(of: model.selection) { _, selection in
                        guard selection != nil else { return }
                        withAnimation(reduceMotion ? nil : .smooth) { proxy.scrollTo(Self.inspectorID, anchor: .top) }
                    }
                }
            }
        }
        .pocketPage()
        .onGeometryChange(for: Bool.self) { $0.size.width >= Self.sideBySideWidth } action: { sideBySide = $0 }
        .task { if observesHardware { await model.run() } }
    }

    private var lists: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            if let error = model.error { PocketMessage(error, tone: .warning) }
            ForEach(model.visibleRows.filter(\.device.isSlowStorage)) { row in
                PocketMessage(String(localized: "\(row.device.name) USB 2 hızında bağlı (en fazla ~40 MB/s). USB 3 destekliyorsa kabloyu veya portu değiştirmek hızlandırabilir."),
                              tone: .warning)
            }
            thunderbolt
            usb
        }
    }

    private func select(_ target: CableTarget?) {
        Task { await model.select(target) }
    }

    private var thunderbolt: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Thunderbolt / USB4 portları", icon: "bolt.horizontal")
            if model.refreshing && model.ports.isEmpty {
                PocketProgressRow(message: "Thunderbolt portları okunuyor…")
            }
            if model.ports.isEmpty, model.thunderboltLoaded, !model.refreshing {
                Text(model.error == nil ? "Bu Mac Thunderbolt portu bildirmedi." : "Port bilgisi alınamadı; Yenile ile tekrar dene.")
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: PocketSpacing.m)], spacing: PocketSpacing.m) {
                    ForEach(model.ports) { port in
                        let target = port.devices.first?.switchUID.map(CableTarget.thunderboltDevice(uid:))
                        ThunderboltPortCard(port: port, selected: target != nil && target == model.selection,
                                            select: target.map { target in { select(target) } })
                    }
                }
            }
        }
    }

    private var usb: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("USB aygıtları", icon: "cable.connector.horizontal") {
                if model.hubCount > 0 {
                    Toggle(String(localized: "Hub’ları göster (\(model.hubCount))"), isOn: $model.showHubs).toggleStyle(.checkbox)
                }
            }
            let rows = model.visibleRows
            if !model.loaded {
                PocketProgressRow(message: "USB aygıtları okunuyor…")
            } else if rows.isEmpty {
                ContentUnavailableView("USB aygıtı yok", systemImage: "cable.connector.slash")
                    .frame(maxWidth: .infinity, minHeight: 160)
                    .pocketCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider().padding(.horizontal, PocketSpacing.s) }
                        let target = CableTarget.usbDevice(registryID: row.id)
                        USBDeviceRow(row: row, selected: model.selection == target) { select(target) }
                    }
                }
                .padding(PocketSpacing.xs)
                .pocketCard(padding: 0)
            }
            Text("Güç, macOS’un aygıta ayırdığı akımdır; anlık tüketim değildir.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

private extension ThunderboltLinkSpeed {
    var rate: String { gigabitsPerSecond.formatted(.number.precision(.fractionLength(0...1))) }
}

/// A row or card the inspector can be pointed at: a plain button with the selected state drawn as an accent
/// fill, so the list stays quiet until something is picked.
private struct PeripheralSelectionStyle: ButtonStyle {
    let selected: Bool
    var radius: CGFloat = PocketRadius.medium

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.accentColor.opacity(selected ? 0.14 : configuration.isPressed ? 0.08 : 0))
            }
    }
}

private struct ThunderboltPortCard: View {
    let port: ThunderboltPort
    let selected: Bool
    /// Nil when the port has nothing the inspector can answer for.
    let select: (() -> Void)?

    var body: some View {
        Button { select?() } label: {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                HStack {
                    Image(systemName: port.isConnected ? "bolt.horizontal.fill" : "bolt.horizontal")
                        .foregroundStyle(port.isConnected ? Color.accentColor : .secondary)
                        .accessibilityHidden(true)
                    Text(port.receptacle.map { String(localized: "Port \($0)") } ?? String(localized: "Port"))
                        .font(.headline)
                    Spacer()
                    // The attached device's row already shows the link it negotiated.
                    if let speed = port.speed, port.devices.first?.speed == nil {
                        // A connected port reports what the link negotiated; only an empty port's figure is a ceiling.
                        Text(speed.isMaximum ? String(localized: "en fazla \(speed.rate) Gb/s") : "\(speed.rate) Gb/s")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if port.devices.isEmpty {
                    Text("Boş").font(.callout).foregroundStyle(.secondary)
                } else {
                    ForEach(port.devices) { device in
                        HStack(spacing: PocketSpacing.xs) {
                            Text(verbatim: device.name).lineLimit(1)
                            if let vendor = device.vendor { Text(verbatim: vendor).foregroundStyle(.secondary).lineLimit(1) }
                            Spacer(minLength: 0)
                            if let speed = device.speed {
                                Text(verbatim: "\(speed.rate) Gb/s")
                                    .monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        .font(.callout)
                        .padding(.leading, CGFloat(device.depth) * 14)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(PocketSpacing.m)
        }
        .buttonStyle(PeripheralSelectionStyle(selected: selected, radius: PocketRadius.large))
        .pocketCard(padding: 0)
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
        }
        // An empty port has no cable to pull; a device without a switch UID cannot be matched to one.
        .disabled(select == nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(select != nil ? Text("Çekersen neyin etkileneceğini gösterir") : Text(""))
    }
}

private struct USBDeviceRow: View {
    let row: USBTreeRow
    let selected: Bool
    let select: () -> Void
    private var device: USBDevice { row.device }

    var body: some View {
        Button(action: select) {
            HStack(spacing: PocketSpacing.m) {
                HStack(spacing: PocketSpacing.s) {
                    Image(systemName: symbol).foregroundStyle(device.isSlowStorage ? .orange : .secondary).frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: device.name).lineLimit(1)
                        Text(verbatim: subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.leading, CGFloat(row.depth) * 22)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: device.speedTitle ?? "—")
                    .frame(width: 120, alignment: .trailing)
                    .foregroundStyle(device.isSlowStorage ? PocketTone.warning.readableTextColor : .primary)
                Text(verbatim: device.powerMilliamps.map { String(localized: "\($0) mA") } ?? "—")
                    .frame(width: 70, alignment: .trailing)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .padding(.vertical, PocketSpacing.s)
            .padding(.horizontal, PocketSpacing.m)
        }
        .buttonStyle(PeripheralSelectionStyle(selected: selected))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(Text("Çekersen neyin etkileneceğini gösterir"))
    }

    private var subtitle: String {
        let ids = String(format: "%04X:%04X", device.vendorID, device.productID)
        return [device.vendor, kind, ids].compactMap { $0 }.joined(separator: " · ")
    }


    private var kind: String? {
        if device.isHub { return String(localized: "Hub") }
        if device.isStorage { return String(localized: "Depolama") }
        if device.interfaceClasses.contains(3) { return String(localized: "Giriş aygıtı") }
        if device.interfaceClasses.contains(1) { return String(localized: "Ses") }
        if device.interfaceClasses.contains(14) { return String(localized: "Kamera") }
        if device.deviceClass == 17 { return String(localized: "Billboard (USB-C mod bilgisi)") }
        return nil
    }

    private var symbol: String {
        if device.isHub { return "point.3.connected.trianglepath.dotted" }
        if device.isStorage { return "externaldrive" }
        if device.interfaceClasses.contains(3) { return "keyboard" }
        if device.interfaceClasses.contains(1) { return "speaker.wave.2" }
        if device.interfaceClasses.contains(14) { return "web.camera" }
        return "cable.connector"
    }
}
