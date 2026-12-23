import AppKit
import Combine
import CoreAudio
import MacPocketCore
import MacPocketUI
import SwiftUI

@MainActor
final class AudioOutputService: ObservableObject {
    static let shared = AudioOutputService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("AudioOutputService")
    #endif

    @Published var settings: AudioOutputSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            registerShortcut()
            if settings.followsPreferredDevices && !oldValue.followsPreferredDevices { followPreferredDevices() }
        }
    }
    @Published private(set) var devices: [AudioOutputDevice] = []
    @Published private(set) var current: AudioObjectID?
    /// Microphones (devices with input streams) and the default one.
    @Published private(set) var inputs: [AudioOutputDevice] = []
    @Published private(set) var currentInput: AudioObjectID?
    @Published private(set) var failure: String?
    var recordingShortcut = false { didSet { registerShortcut() } }
    private lazy var hotKey = PocketGlobalHotKey(owner: .audioOutput) { [weak self] in self?.switchToNext() }
    private var previous: AudioOutputDevice?
    private(set) var moduleRunning = false
    private let audioObservers = AudioPropertyObservers()
    /// When a device last connected or disconnected (system uptime). macOS picks its own default a moment after the
    /// device list changes; a default change this soon after is answered with the preferred device again.
    private var devicesChangedAt: TimeInterval?
    private static let followWindow: TimeInterval = 3
    private let defaults: UserDefaults
    private var settingsObserver: AnyCancellable?

    /// `shared` in the app; tests pass their own preferences.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = AudioOutputSettings.load(from: defaults)
        // Follows Settings › Import and Reset, so the next change does not save the older copy over them.
        settingsObserver = DefaultsKeyObserver.shared.follow([AudioOutputSettings.storageKey], in: defaults, into: self, \.settings,
                                                             load: AudioOutputSettings.load(from:))
    }

    func start() {
        guard !moduleRunning, PocketModule.audioOutput.isAvailable() else { return }
        moduleRunning = true
        reload()
        previous = devices.first { $0.objectID == current }
        audioObservers.add(kAudioHardwarePropertyDefaultOutputDevice) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.moduleRunning else { return }
                self.outputChanged()
                self.followPreferredDevicesIfRecent()
            }
        }
        audioObservers.add(kAudioHardwarePropertyDefaultInputDevice) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.moduleRunning else { return }
                self.reload()
                self.followPreferredDevicesIfRecent()
            }
        }
        audioObservers.add(kAudioHardwarePropertyDevices) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.moduleRunning else { return }
                self.reload()
                self.devicesChangedAt = ProcessInfo.processInfo.systemUptime
                self.followPreferredDevices()
            }
        }
        registerShortcut()
    }

    func stopForModule() {
        moduleRunning = false
        hotKey.unregister()
        audioObservers.removeAll()
        previous = nil
        devicesChangedAt = nil
    }

    private func registerShortcut() {
        if let shortcut = settings.shortcut, moduleRunning, !recordingShortcut { hotKey.register(shortcut) } else { hotKey.unregister() }
    }

    func reload() {
        devices = AudioOutputSystem.outputDevices()
        current = AudioOutputSystem.defaultOutput
        inputs = AudioOutputSystem.inputDevices()
        currentInput = AudioOutputSystem.defaultInput
    }

    private func followPreferredDevicesIfRecent() {
        guard let changed = devicesChangedAt, ProcessInfo.processInfo.systemUptime - changed < Self.followWindow else { return }
        followPreferredDevices()
    }

    /// Switches the output and the microphone to the highest connected device of their priority lists.
    private func followPreferredDevices() {
        guard moduleRunning, settings.followsPreferredDevices else { return }
        reload()
        let output = AudioDevicePriority.choice(preferred: settings.preferredOutputs.map(\.uid), connected: devices.map(\.uid),
                                                current: devices.first { $0.objectID == current }?.uid)
        if let output, let device = devices.first(where: { $0.uid == output }) { select(device) }
        let input = AudioDevicePriority.choice(preferred: settings.preferredInputs.map(\.uid), excluded: Set(settings.excludedInputs.map(\.uid)),
                                               connected: inputs.map(\.uid), current: inputs.first { $0.objectID == currentInput }?.uid)
        if let input, let device = inputs.first(where: { $0.uid == input }) { selectInput(device) }
    }

    func selectInput(_ device: AudioOutputDevice) {
        if AudioOutputSystem.setDefaultInput(device.objectID) {
            failure = nil
            currentInput = device.objectID
            PocketToast.show(String(localized: "Mikrofon: \(device.name)"), symbol: "mic")
        } else {
            failure = String(localized: "Mikrofon değiştirilemedi. Aygıtın bağlantısını kontrol edip yeniden dene.")
        }
    }

    /// Any change of the default output, whoever made it: applies the "speakers after headphones" volume.
    private func outputChanged() {
        reload()
        let now = devices.first { $0.objectID == current }
        let volume = now.flatMap { AudioOutputSystem.volume(of: $0.objectID) }
        if let level = AudioOutputRules.volumeAfterSwitch(from: previous, to: now, volume: volume, settings: settings), let now {
            AudioOutputSystem.setVolume(level, of: now.objectID)
            PocketToast.show(String(localized: "\(now.name): ses \(pocketPercent(level * 100)) seviyesine indirildi"), symbol: "speaker.wave.1")
        }
        previous = now
    }

    func select(_ device: AudioOutputDevice) {
        if AudioOutputSystem.setDefaultOutput(device.objectID) {
            failure = nil
            PocketToast.show(String(localized: "Ses çıkışı: \(device.name)"), symbol: device.kind.symbol)
        } else {
            failure = String(localized: "Ses çıkışı değiştirilemedi. Aygıtın bağlantısını kontrol edip yeniden dene.")
        }
    }

    func switchToNext() {
        guard moduleRunning else { return }
        reload()
        let uid = devices.first { $0.objectID == current }?.uid
        guard let next = AudioOutputRules.next(after: uid, devices: devices, cycle: settings.cycle) else { return }
        select(next)
    }
}

/// Tools → Ses Çıkışı.
struct AudioOutputView: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [nextOutput, lowersSpeaker, speakerVolume]
        + MusicLaunchToggle.searchItems + PreferredDevicesCard.searchItems + MicrophoneMuteCard.searchItems
    private static let nextOutput = SettingsSearchItem("audio.shortcut", section: "Seçenekler", title: "Sonraki çıkışa geç",
                                                       keywords: "shortcut hotkey kısayol switch output")
    private static let lowersSpeaker = SettingsSearchItem("audio.headphones", section: "Seçenekler",
                                                          title: "Kulaklık ayrılıp ses hoparlöre geçince sesi kıs", keywords: "headphones speaker volume")
    private static let speakerVolume = SettingsSearchItem("audio.speakerVolume", section: "Seçenekler", title: "Hoparlör sesi",
                                                          keywords: "volume headphones kulaklık")

    @ObservedObject private var service = AudioOutputService.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                PocketPageHeading(title: "Ses Çıkışı",
                                  subtitle: "Hoparlör, kulaklık ve monitör sesi arasında tek tıkla ya da kısayolla geç; kulaklık ayrılınca ses kendiliğinden kısılsın.",
                                  icon: "hifispeaker.2") {
                    Button { service.reload() } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                }
                if let failure = service.failure { PocketMessage(failure, tone: .warning) }
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    PocketSectionHeader("Çıkışlar", icon: "speaker.wave.2")
                    if service.devices.isEmpty {
                        ContentUnavailableView("Ses çıkışı bulunamadı", systemImage: "speaker.slash",
                                               description: Text("Bir ses aygıtı bağla veya Yenile ile yeniden kontrol et."))
                    }
                    ForEach(service.devices) { device in
                        HStack(spacing: PocketSpacing.m) {
                            Image(systemName: device.kind.symbol).frame(width: 24).foregroundStyle(device.objectID == service.current ? Color.accentColor : .secondary)
                            Text(device.name).fontWeight(device.objectID == service.current ? .semibold : .regular)
                            if device.objectID == service.current {
                                PocketStatusBadge(text: "Kullanılıyor", systemImage: "checkmark.circle.fill", tone: .success)
                            }
                            Spacer()
                            Toggle("Kısayol döngüsünde", isOn: Binding(get: { service.settings.cycle.isEmpty || service.settings.cycle.contains(device.uid) },
                                                                       set: { include in toggleCycle(device, include: include) }))
                                .toggleStyle(.checkbox)
                                .disabled(service.devices.count == 1 || service.settings.cycle == [device.uid])
                                .help("Kısayol döngüsünde en az bir çıkış kalmalı.")
                                .accessibilityLabel(Text("\(device.name) kısayol döngüsünde"))
                                .font(.callout)
                            Button("Seç") { service.select(device) }
                                .disabled(device.objectID == service.current)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .pocketCard()
                VStack(alignment: .leading, spacing: PocketSpacing.m) {
                    PocketSectionHeader("Seçenekler", icon: "slider.horizontal.3")
                    LabeledContent(Self.nextOutput.title) {
                        KeyComboRecorder(combo: $service.settings.shortcut, allowsClearing: true, recording: { service.recordingShortcut = $0 })
                    }
                    .settingsSearchAnchor(Self.nextOutput)
                    Toggle(Self.lowersSpeaker.title, isOn: Binding(
                        get: { service.settings.speakerVolumeAfterHeadphones != nil },
                        set: { service.settings.speakerVolumeAfterHeadphones = $0 ? 0.25 : nil }))
                        .settingsSearchAnchor(Self.lowersSpeaker)
                    if let level = service.settings.speakerVolumeAfterHeadphones {
                        HStack {
                            Text(Self.speakerVolume.title)
                            Slider(value: Binding(get: { level }, set: { service.settings.speakerVolumeAfterHeadphones = $0 }), in: 0...1) {
                                Text(Self.speakerVolume.title)
                            }
                            .labelsHidden().frame(maxWidth: 240)
                            Text(verbatim: pocketPercent(level * 100)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .settingsSearchAnchor(Self.speakerVolume)
                    }
                    MusicLaunchToggle()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .pocketCard()
                PreferredDevicesCard(service: service)
                MicrophoneMuteCard()
                Spacer(minLength: 0)
            }
        }
        .pocketPage()
        .onAppear { service.reload() }
    }

    /// An empty cycle means "every device"; the first exclusion turns it into an explicit list.
    private func toggleCycle(_ device: AudioOutputDevice, include: Bool) {
        var cycle = service.settings.cycle.isEmpty ? service.devices.map(\.uid) : service.settings.cycle
        if include { if !cycle.contains(device.uid) { cycle.append(device.uid) } } else { cycle.removeAll { $0 == device.uid } }
        service.settings.cycle = Set(cycle) == Set(service.devices.map(\.uid)) ? [] : cycle
    }
}

/// Ses Çıkışı › Tercih edilen aygıtlar: priority lists for the output and the microphone, and microphones never to use.
private struct PreferredDevicesCard: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [follows, outputOrder, inputOrder, excludedInputs]
    private static let follows = SettingsSearchItem("audio.preferred.follows", section: "Tercih edilen aygıtlar",
                                                    title: "Aygıt bağlanınca veya ayrılınca listedeki en üst aygıta geç", keywords: "priority öncelik switch automatically otomatik")
    private static let outputOrder = SettingsSearchItem("audio.preferred.outputs", section: "Tercih edilen aygıtlar", title: "Çıkış sırası",
                                                        keywords: "priority öncelik speaker hoparlör")
    private static let inputOrder = SettingsSearchItem("audio.preferred.inputs", section: "Tercih edilen aygıtlar",
                                                       title: "Mikrofon sırası", keywords: "priority öncelik input giriş")
    private static let excludedInputs = SettingsSearchItem("audio.preferred.excludedInputs", section: "Tercih edilen aygıtlar",
                                                           title: "Mikrofon olarak kullanma", keywords: "exclude hariç input giriş")

    @ObservedObject var service: AudioOutputService

    var body: some View {
        let excluded = Set(service.settings.excludedInputs.map(\.uid))
        let preferredInputs = Set(service.settings.preferredInputs.map(\.uid))
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Tercih edilen aygıtlar", icon: "list.number")
            Toggle(Self.follows.title, isOn: $service.settings.followsPreferredDevices)
                .settingsSearchAnchor(Self.follows)
            AudioDevicePriorityList(title: Self.outputOrder.titleKey, addTitle: "Çıkış ekle", ordered: true, symbol: "speaker.wave.2", showsDeviceKind: true,
                                    items: $service.settings.preferredOutputs, connected: service.devices)
                .settingsSearchAnchor(Self.outputOrder)
            AudioDevicePriorityList(title: Self.inputOrder.titleKey, addTitle: "Mikrofon ekle", ordered: true, symbol: "mic", showsDeviceKind: false,
                                    items: $service.settings.preferredInputs, connected: service.inputs.filter { !excluded.contains($0.uid) })
                .settingsSearchAnchor(Self.inputOrder)
            AudioDevicePriorityList(title: Self.excludedInputs.titleKey, addTitle: "Mikrofon ekle", ordered: false, symbol: "mic.slash", showsDeviceKind: false,
                                    items: $service.settings.excludedInputs, connected: service.inputs.filter { !preferredInputs.contains($0.uid) })
                .settingsSearchAnchor(Self.excludedInputs)
            Text("macOS en son bağlanan aygıta geçer. Bu açıkken MacPocket, bağlı olan en üst aygıtı seçer; listedeki hiçbir aygıt bağlı değilse seçime dokunmaz. Kullanılmayacak mikrofon bağlanıp varsayılan olursa başka bir mikrofona geçilir.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}

/// One editable device list: rows with their place (when ordered), up and down, remove, and a menu to add a
/// connected device.
private struct AudioDevicePriorityList: View {
    let title: LocalizedStringKey
    let addTitle: LocalizedStringKey
    let ordered: Bool
    let symbol: String
    /// Connected outputs show their kind (headphones, display, ...) instead of `symbol`.
    let showsDeviceKind: Bool
    @Binding var items: [PreferredAudioDevice]
    let connected: [AudioOutputDevice]

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                let candidates = connected.filter { device in !items.contains { $0.uid == device.uid } }
                Menu {
                    ForEach(candidates) { device in
                        Button(device.name) { items.append(PreferredAudioDevice(uid: device.uid, name: device.name)) }
                    }
                } label: {
                    Label(addTitle, systemImage: "plus")
                }
                .fixedSize()
                .disabled(candidates.isEmpty)
            }
            if items.isEmpty {
                Text("Liste boş.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                row(item, at: index)
            }
        }
    }

    private func row(_ item: PreferredAudioDevice, at index: Int) -> some View {
        let device = connected.first { $0.uid == item.uid }
        return HStack(spacing: PocketSpacing.m) {
            // The place column is kept in every list so the three lists line up.
            Text(verbatim: ordered ? "\(index + 1)." : "").monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 20, alignment: .trailing)
                .accessibilityHidden(!ordered)
            Image(systemName: showsDeviceKind ? device?.kind.symbol ?? symbol : symbol).frame(width: 24).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(item.name)
            if device == nil {
                Text(String(localized: "AudioOutput.device.disconnected", defaultValue: "Bağlı değil")).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if ordered {
                Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                    .disabled(index == 0)
                    .accessibilityLabel(Text("\(item.name) yukarı taşı"))
                Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                    .disabled(index == items.count - 1)
                    .accessibilityLabel(Text("\(item.name) aşağı taşı"))
            }
            Button { items.remove(at: index) } label: { Image(systemName: "minus.circle") }
                .accessibilityLabel(Text("\(item.name) listeden çıkar"))
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 2)
    }

    private func move(_ index: Int, by offset: Int) {
        let target = index + offset
        guard items.indices.contains(index), items.indices.contains(target) else { return }
        items.swapAt(index, target)
    }
}

/// Quit Apple Music when macOS opens it by itself (play key, headphones, Bluetooth).
private struct MusicLaunchToggle: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [music]
    private static let music = SettingsSearchItem("audio.music", section: "Seçenekler", title: "Apple Music kendiliğinden açılınca kapat",
                                                  keywords: "itunes play key oynat tuşu")

    @ObservedObject private var service = MusicLaunchGuardService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            Toggle(Self.music.title, isOn: $service.enabled)
                .settingsSearchAnchor(Self.music)
            Text("Oynat tuşu, kulaklık ya da Bluetooth aygıtı Apple Music’i açtığında hemen kapatılır. Dock, Spotlight veya Finder’dan açtığın Apple Music’e dokunulmaz.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Ses Çıkışı › Mikrofon: mute the default input from here, a shortcut or Shortcuts.
private struct MicrophoneMuteCard: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [muteShortcut, muteIndicator]
    private static let muteShortcut = SettingsSearchItem("audio.microphone.shortcut", section: "Mikrofon", title: "Sessize al / aç",
                                                         keywords: "mute shortcut hotkey kısayol mikrofon")
    private static let muteIndicator = SettingsSearchItem("audio.microphone.indicator", section: "Mikrofon",
                                                          title: "Sessizdeyken menü çubuğunda göster", keywords: "mute menu bar")

    @ObservedObject private var service = MicrophoneMuteService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Mikrofon", icon: "mic")
            HStack(spacing: PocketSpacing.m) {
                Image(systemName: service.muted ? "mic.slash.fill" : "mic")
                    .frame(width: 24)
                    .foregroundStyle(service.muted ? Color.orange : .secondary)
                    .accessibilityHidden(true)
                if let name = service.inputName {
                    Text(name)
                } else {
                    Text("Ses girişi bulunamadı").foregroundStyle(.secondary)
                }
                if service.muted {
                    PocketStatusBadge(text: "Sessizde", systemImage: "mic.slash.fill", tone: .warning)
                }
                Spacer()
                Button(service.muted ? "Mikrofonu Aç" : "Sessize Al") { service.toggle() }
                    .disabled(!service.moduleRunning || (service.inputName == nil && !service.muted))
            }
            LabeledContent(Self.muteShortcut.title) {
                KeyComboRecorder(combo: $service.settings.shortcut, allowsClearing: true, recording: { service.recordingShortcut = $0 },
                                 accessibilityTitle: Text("Mikrofon kısayolu"))
            }
            .settingsSearchAnchor(Self.muteShortcut)
            Toggle(Self.muteIndicator.title, isOn: $service.settings.showsMenuBarIndicator)
                .settingsSearchAnchor(Self.muteIndicator)
            Text("Aygıtın sessize alma denetimi yoksa giriş sesi sıfırlanır. Modülü kapatınca, MacPocket’tan çıkınca ya da beklenmedik bir kapanmadan sonra mikrofon eski haline döner.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}

extension AudioOutputDevice.Kind {
    var symbol: String {
        switch self {
        case .builtIn: "hifispeaker"
        case .headphones: "headphones"
        case .bluetooth: "airpodspro"
        case .usb: "cable.connector"
        case .display: "display"
        case .airPlay: "airplayaudio"
        case .virtual: "waveform"
        case .other: "speaker"
        }
    }
}

#if DEBUG
extension AudioOutputService {
    var moduleDiagnosticResources: [String: Int] { ["listeners": audioObservers.count] }
}
#endif
