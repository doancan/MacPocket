import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// The menu bar's Sound tab: the output in use, the microphone mute and the loudest few apps of the mixer.
/// It starts nothing of its own: the readings come from the Audio Output and Volume Mixer modules, and the mixer
/// reads its app list only while the tab is open.
struct SoundMenuDetail: View {
    var model: PocketModel
    @ObservedObject private var modules = PocketModuleRuntime.shared
    private let module = MenuBarModule.sound

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s + 2) {
            if !modules.available.contains(.audioOutput) {
                MenuBarModuleOff(module: module, explanation: "Ses Çıkışı modülü kapalı. Ayarlar › Modüller’den açabilirsin.", model: model)
            } else {
                SoundOutputSection()
                SoundMicrophoneSection()
                if modules.available.contains(.mixer) { SoundAppsSection() }
                HStack(spacing: PocketSpacing.s) {
                    Button("Ses Çıkışı…") { MenuBarNavigation.openTool("audio", model: model) }
                    if modules.available.contains(.mixer) {
                        Button("Ses Mikseri…") { MenuBarNavigation.openTool("mixer", model: model) }
                    }
                }
                .controlSize(.small)
            }
        }
    }
}

private struct SoundOutputSection: View {
    @ObservedObject private var service = AudioOutputService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            SectionTitle(title: "Çıkış aygıtı")
            if service.devices.isEmpty {
                Text("Ses çıkışı bulunamadı.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(service.devices) { device in
                let selected = device.objectID == service.current
                Button { if !selected { service.select(device) } } label: {
                    HStack(spacing: PocketSpacing.s) {
                        Image(systemName: device.kind.symbol)
                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                            .frame(width: 20)
                        Text(verbatim: device.name).fontWeight(selected ? .semibold : .regular).lineLimit(1)
                        Spacer(minLength: PocketSpacing.s)
                        if selected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor).fontWeight(.semibold) }
                    }
                    .padding(.vertical, PocketSpacing.xxs)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            if let failure = service.failure {
                Text(failure).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .menuBarSection()
    }
}

private struct SoundMicrophoneSection: View {
    @ObservedObject private var service = MicrophoneMuteService.shared

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            Image(systemName: service.muted ? "mic.slash.fill" : "mic.fill")
                .foregroundStyle(service.muted ? Color.red : .secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: service.inputName ?? String(localized: "Mikrofon yok")).lineLimit(1)
                Text(shortcutText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: PocketSpacing.s)
            Button(service.muted ? "Sesi Aç" : "Sessize Al") { service.toggle() }
                .controlSize(.small)
                .disabled(service.inputName == nil)
        }
        .menuBarSection()
    }

    private var shortcutText: String {
        guard let shortcut = service.settings.shortcut else { return String(localized: "Mikrofon kısayolu yok") }
        return String(localized: "Kısayol: \(KeyComboPresentation.displayName(shortcut))")
    }
}

struct SoundAppsSection: View {
    var service: VolumeMixerService = .shared

    var body: some View {
        let apps = SoundMenuDetailApps.shown(service.apps)
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            SectionTitle(title: "Uygulamalar",
                         trailing: service.apps.count > apps.count ? String(localized: "\(service.apps.count) uygulama") : nil)
            if apps.isEmpty {
                Text("Ses kullanan uygulama yok.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(apps) { app in SoundAppRow(app: app, service: service) }
        }
        .menuBarSection()
        // A task rather than onDisappear: closing the popover drops its hosting controller, which cancels the task.
        .task {
            service.setViewVisible(true, viewer: .menuBarTab)
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(3_600)) }
            service.setViewVisible(false, viewer: .menuBarTab)
        }
    }
}

/// Which mixer apps the tab lists: the ones playing first, in the mixer's own order, at most `limit`.
enum SoundMenuDetailApps {
    static let limit = 3

    static func shown(_ apps: [AudioApp]) -> [AudioApp] {
        Array((apps.filter(\.playing) + apps.filter { !$0.playing }).prefix(limit))
    }
}

private struct SoundAppRow: View {
    let app: AudioApp
    var service: VolumeMixerService

    var body: some View {
        let entry = service.settings.entry(for: app.id)
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            HStack(spacing: PocketSpacing.s) {
                PocketAppIcon(url: NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID), size: 20)
                Text(verbatim: app.name).lineLimit(1)
                Spacer(minLength: PocketSpacing.s)
                Text(verbatim: pocketPercent(entry.volume * 100)).monospacedDigit()
                    .foregroundStyle(entry.volume > 1 ? PocketTone.warning.readableTextColor : .secondary)
            }
            HStack(spacing: PocketSpacing.s) {
                Button { service.toggleMute(for: app.id) } label: {
                    Image(systemName: entry.muted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 20)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(entry.muted ? Text("\(app.name) sesini aç") : Text("\(app.name) sessize al"))
                Slider(value: Binding(get: { service.settings.entry(for: app.id).volume },
                                      set: { service.setVolume($0, for: app.id) }),
                       in: 0...VolumeMixerSettings.maximumVolume) { Text("Ses düzeyi") }
                    .labelsHidden()
                    .controlSize(.small)
                    .disabled(entry.muted)
                    .accessibilityLabel(Text("\(app.name) ses düzeyi"))
                    .accessibilityValue(Text(verbatim: pocketPercent(entry.volume * 100)))
            }
        }
    }
}
