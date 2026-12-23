import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

// The Stats Bar's Bluetooth module: which accessory the item shows, every accessory with its battery and a
// hide switch, and the low-battery alert. `BluetoothBatteryService.settings` is the only stored copy of the
// alert, its threshold and the hidden accessories; the pinned accessory and the bolt are item options in
// `MenuBarModuleSettings`.

/// Shown instead of the module's options while Settings › Modules has Bluetooth Batteries off.
struct BluetoothModuleOffCard: View {
    var model: PocketModel

    var body: some View {
        StudioCard(title: "Bluetooth Pilleri modülü kapalı", icon: "dot.radiowaves.left.and.right", footer: "Ayarların korunuyor.") {
            Button("Modülleri Aç…") {
                PocketSettingsNavigation.shared.section = .modules
                model.openSettingsWindow?()
            }
        }
    }
}

/// The Data card's Bluetooth rows: the Logitech permission, the shown accessory and the charging bolt.
struct BluetoothDataOptions: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [device, charging]
    private static let device = SettingsSearchItem("menuBar.bluetooth.device", section: "Veri", title: "Gösterilen aygıt",
                                                   keywords: "device accessory")
    private static let charging = SettingsSearchItem("menuBar.bluetooth.charging", section: "Veri", title: "Şarj olurken şimşek göster",
                                                     keywords: "charging bolt")

    @Binding var settings: MenuBarModuleSettings
    @ObservedObject private var service = BluetoothBatteryService.shared

    private var visible: [BluetoothBatteryDevice] { BluetoothBatterySelection.visible(service.devices, settings: service.settings) }

    var body: some View {
        if service.logitechNeedsPermission {
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.m) {
                PocketMessage("Logitech aygıtlarının pilini okumak için Giriş İzleme izni gerekir. MacPocket yalnız pil sorusu gönderir.",
                              tone: .warning)
                Button("İzin Ver…") { service.requestLogitechAccess() }
            }
        }
        StudioRow(title: Self.device.titleKey) {
            Picker(Self.device.title, selection: deviceSelection) {
                Text("Pili en düşük olan").tag("")
                if !settings.deviceID.isEmpty, !visible.contains(where: { $0.id == settings.deviceID }) {
                    Text(absentLabel).tag(settings.deviceID)
                }
                ForEach(visible) { device in Text(verbatim: device.name).tag(device.id) }
            }
            .labelsHidden().pocketMenuPicker().fixedSize()
        }
        .settingsSearchAnchor(Self.device)
        StudioToggle(title: Self.charging.titleKey, isOn: $settings.showCharging)
            .settingsSearchAnchor(Self.charging)
        Text("Tıklayınca bütün aygıtlar listelenir.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    /// A pinned accessory that is away or hidden stays selectable, so the choice isn't lost; the item meanwhile
    /// shows the lowest one.
    private var absentLabel: String {
        let name = settings.deviceName.isEmpty ? settings.deviceID : settings.deviceName
        return service.devices.contains(where: { $0.id == settings.deviceID })
            ? String(localized: "\(name) (gizli)") : String(localized: "\(name) (bağlı değil)")
    }

    /// Keeps the name next to the ID, for the label while the accessory is away.
    private var deviceSelection: Binding<String> {
        Binding(get: { settings.deviceID }, set: { id in
            if let device = service.devices.first(where: { $0.id == id }) { settings.deviceName = device.name }
            else if id.isEmpty { settings.deviceName = "" }
            settings.deviceID = id
        })
    }
}

/// Every connected accessory, plus hidden ones that are away, with its battery and a hide switch.
struct BluetoothDevicesCard: View {
    @ObservedObject private var service = BluetoothBatteryService.shared

    /// Connected accessories first, then hidden ones that are away (so they can be shown again).
    private var rows: [(reference: BluetoothDeviceReference, device: BluetoothBatteryDevice?)] {
        let connected = service.devices.map { (BluetoothDeviceReference($0), Optional($0)) }
        let away = service.settings.hiddenDevices.filter { hidden in !service.devices.contains { $0.id == hidden.id } }
        return connected + away.map { ($0, nil) }
    }

    var body: some View {
        StudioCard(title: "Aygıtlar", icon: "dot.radiowaves.left.and.right",
                   footer: "Gizlenen aygıt menü çubuğunda gösterilmez; en düşük pil ve bildirimler onu saymaz. Listede kalır.") {
            let rows = rows
            // Remembered devices stay listed while Bluetooth is off, so the note does not wait for an empty list.
            if service.turnedOff && service.devices.isEmpty {
                HStack(spacing: PocketSpacing.s) {
                    Text("Bluetooth kapalı. Açınca bağlı aygıtlar burada görünür.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: PocketSpacing.s)
                    Button("Bluetooth Ayarları…") { service.openBluetoothSettings() }
                }
            }
            if rows.isEmpty {
                if service.loading {
                    HStack(spacing: PocketSpacing.s) {
                        ProgressView().controlSize(.small)
                        Text("Aygıtlar okunuyor…").foregroundStyle(.secondary)
                    }
                } else if service.turnedOff {
                    EmptyView()
                } else {
                    Text("Bağlı Bluetooth aygıtı yok. Klavye, fare ya da kulaklık bağlanınca burada görünür.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    ForEach(rows, id: \.reference.id) { row in
                        BluetoothDeviceSettingsRow(reference: row.reference, device: row.device, settings: service.settings,
                                                   disconnect: disconnectAction(row.device),
                                                   switching: row.device.map { service.switching.contains($0.address) } ?? false) { hidden in
                            service.setHidden(hidden, row.reference)
                        }
                        if row.reference.id != rows.last?.reference.id { Divider() }
                    }
                }
            }
            Divider()
            HStack(spacing: PocketSpacing.s) {
                if let updated = service.updatedAt {
                    Text("Son okuma \(updated.dayAndTime(date: .omitted, time: .shortened)) · her dakika yenilenir")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: PocketSpacing.s)
                if service.loading, !rows.isEmpty { ProgressView().controlSize(.small).accessibilityLabel(Text("Aygıtlar okunuyor…")) }
                Button { Task { await service.refresh(forceProfile: true) } } label: {
                    Label("Yenile", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Yenile")
                .disabled(service.loading)
            }
        }
        .task { await service.refresh(onDemand: true) }
    }

    private func disconnectAction(_ device: BluetoothBatteryDevice?) -> (() -> Void)? {
        guard let device, service.canDisconnect(device) else { return nil }
        return { Task { await service.setConnected(false, address: device.address, name: device.name) } }
    }
}

private struct BluetoothDeviceSettingsRow: View {
    let reference: BluetoothDeviceReference
    let device: BluetoothBatteryDevice?
    let settings: BluetoothBatterySettings
    /// Nil when the accessory is away or is not a Bluetooth connection MacPocket can close.
    let disconnect: (() -> Void)?
    let switching: Bool
    let setHidden: (Bool) -> Void

    private var hidden: Bool { settings.isHidden(reference.id) }

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            Image(systemName: reference.kind.symbol).frame(width: 22).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(verbatim: reference.name).lineLimit(1).truncationMode(.middle)
                HStack(spacing: PocketSpacing.s) {
                    if let device { BluetoothLevelsText(device: device, settings: settings) }
                    else { PocketStatusBadge(text: "Bağlantıda değil", systemImage: "antenna.radiowaves.left.and.right.slash") }
                    if hidden { PocketStatusBadge(text: "Gizli", systemImage: "eye.slash") }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: reference.name))
            .accessibilityValue(Text(verbatim: spokenValue))
            Spacer(minLength: PocketSpacing.s)
            if switching {
                ProgressView().controlSize(.small).accessibilityLabel(Text("\(reference.name) bağlantısı kesiliyor"))
            } else if let disconnect {
                Button("Bağlantıyı Kes", action: disconnect)
                    .controlSize(.small)
                    .accessibilityLabel(Text("\(reference.name) bağlantısını kes"))
            }
            Toggle(isOn: Binding(get: { !hidden }, set: { setHidden(!$0) })) {
                Label(String(localized: "\(reference.name): menü çubuğunda göster"), systemImage: hidden ? "eye.slash" : "eye")
            }
            .toggleStyle(.button)
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
            .help(String(localized: "\(reference.name): menü çubuğunda göster"))
        }
    }

    private var spokenValue: String {
        guard let device else {
            return [String(localized: "Bağlantıda değil"), hidden ? String(localized: "gizli") : nil].compactMap(\.self).joined(separator: ", ")
        }
        return device.spokenValue(settings: settings)
    }
}

/// Each level in its threshold color with a warning symbol at or below the threshold, and a bolt while
/// charging; "Bilinmiyor" when nothing could be read.
struct BluetoothLevelsText: View {
    let device: BluetoothBatteryDevice
    let settings: BluetoothBatterySettings

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            if device.levelUnavailable {
                Text("Bilinmiyor").foregroundStyle(.secondary)
            }
            ForEach(device.levels.parts, id: \.part) { entry in
                let tone = PocketTone(status: settings.level(for: entry.level))
                HStack(spacing: PocketSpacing.xxs) {
                    if entry.part != .main { Text(verbatim: entry.part.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                    if tone == .critical { Image(systemName: "exclamationmark.circle").font(.caption) }
                    Text(verbatim: MenuBarFormatter.percent(Double(entry.level), decimals: false)).monospacedDigit()
                }
                .foregroundStyle(tone.readableTextColor)
            }
            if device.charging {
                Image(systemName: "bolt.fill").font(.caption).foregroundStyle(PocketTone.success.readableTextColor).help("Şarj oluyor")
            } else if device.wired {
                Image(systemName: "powerplug.fill").font(.caption).foregroundStyle(.secondary).help("Kabloyla bağlı, pil dolu")
            }
        }
        .font(.callout)
    }
}

/// The low-battery alert and its threshold, which also colors the item and the lists.
struct BluetoothAlertCard: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [alert] + BluetoothThresholdPicker.searchItems
    private static let alert = SettingsSearchItem("menuBar.bluetooth.alert", section: "Pil uyarısı", title: "Pil azalınca bildir",
                                                  keywords: "low battery notification alert")

    @ObservedObject private var service = BluetoothBatteryService.shared
    @State private var notificationsDenied = false

    var body: some View {
        StudioCard(title: "Pil uyarısı", icon: "bell.badge") {
            StudioToggle(title: Self.alert.titleKey,
                         detail: "Her aygıt için bir kez bildirilir; eşiğin \(BluetoothBatterySettings.rearmMargin) puan üstüne şarj edilince yeniden kurulur. Şarj olan ve gizlenen aygıtlar bildirilmez.",
                         isOn: $service.settings.lowBatteryAlerts)
                .settingsSearchAnchor(Self.alert)
            if service.settings.lowBatteryAlerts, notificationsDenied {
                HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.m) {
                    PocketMessage("MacPocket’ın bildirim izni kapalı.", tone: .warning)
                    Button("Bildirim Ayarlarını Aç…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
            Divider()
            BluetoothThresholdPicker()
        }
        // With the alert on, ask for permission here if it was never asked (the alert is on by default, so the
        // switch may never have been flipped); macOS shows the prompt only while the status is undetermined.
        .task(id: service.settings.lowBatteryAlerts) {
            guard service.settings.lowBatteryAlerts else { return }
            let allowed = await PocketAlertNotifier.requestAuthorization()
            notificationsDenied = PocketAlertNotifier.isAvailable && !allowed
        }
    }
}

/// The Bluetooth threshold: the alert level, and the red and orange of the item and the lists. Laid out like a
/// `StudioRow`, but its elements stay separate so VoiceOver can move between the segments.
struct BluetoothThresholdPicker: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [thresholdItem]
    private static let thresholdItem = SettingsSearchItem("menuBar.bluetooth.threshold", section: "Pil uyarısı", title: "Düşük pil eşiği",
                                                          keywords: "low battery threshold percent")

    @ObservedObject private var service = BluetoothBatteryService.shared

    var body: some View {
        HStack(alignment: .center, spacing: PocketSpacing.l) {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text("Eşik")
                Text("Eşik ve altı kırmızı, \(BluetoothBatterySettings.warningMargin) puan üstüne kadarı turuncu; menü çubuğu rengi de bunu izler.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: PocketSpacing.m)
            Picker(Self.thresholdItem.title, selection: $service.settings.threshold) {
                ForEach(BluetoothBatterySettings.thresholdChoices, id: \.self) { value in
                    Text(verbatim: MenuBarFormatter.percent(Double(value), decimals: false)).tag(value)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        .settingsSearchAnchor(Self.thresholdItem)
    }
}
