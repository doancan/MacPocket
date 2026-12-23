import MacPocketCore
import MacPocketUI
import SwiftUI

/// Güç Merkezi → Fanlar. Shows controls only when the helper is installed and answering; otherwise one
/// honest line about why not.
struct FanControlCard: View {
    @ObservedObject private var service = FanControlService.shared
    /// The monitor's fan readings, refreshed with every sample; the helper is asked only for what it controls.
    let sensorFans: [FanSnapshot]
    let isWindowVisible: @MainActor () -> Bool
    @State private var repairing = false

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Fanlar", icon: "fan") {
                if service.availability == .ready, service.profile != .system { Text("Manuel") }
            }
            if !showsControls { speeds }
            content
            if let message = service.message { PocketMessage(message, tone: .warning) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .pocketCard()
        .task { service.refreshAvailability() }
        .onAppear { service.isWindowVisible = isWindowVisible; service.viewAppeared() }
        .onDisappear { service.viewDisappeared() }
    }

    @ViewBuilder
    private var content: some View {
        switch service.availability {
        case .notInstalled:
            helperPrompt("Fan hızını değiştirmek için MacPocket’in yönetici yetkili bir yardımcıya ihtiyacı var.",
                         button: "Yardımcıyı etkinleştir") { service.installHelper() }
        case .needsApproval:
            helperPrompt("Yardımcı kaydedildi; Sistem Ayarları › Genel › Oturum Açma Öğeleri’nde MacPocket’e izin ver.",
                         button: "Sistem Ayarları’nı aç") { service.openApproval() }
        case let .unavailable(reason):
            Text(reason).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .ready:
            switch service.reading {
            case .loading:
                PocketProgressRow(message: "Fanlar okunuyor…")
            case .failed:
                HStack(alignment: .center, spacing: PocketSpacing.m) {
                    Text("Yardımcı servise ulaşılamadığı için fanlar okunamadı. MacPocket birkaç saniyede bir yeniden deniyor; sürmezse yardımcıyı yeniden kur.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: PocketSpacing.m)
                    Button("Yardımcıyı Yeniden Kur") {
                        repairing = true
                        Task { await service.repairHelper(); repairing = false }
                    }
                    .disabled(repairing)
                    .help("Yardımcının kaydını kaldırıp bu sürümle yeniden kaydeder; macOS onay ister")
                }
            case .loaded where service.fans.isEmpty:
                Text("Bu Mac’te denetlenebilir fan yok.").font(.callout).foregroundStyle(.secondary)
            case .loaded:
                FanManualControls(fans: service.fans, sensorFans: sensorFans, profile: $service.profile)
            }
        }
    }

    private var showsControls: Bool {
        service.availability == .ready && service.reading == .loaded && !service.fans.isEmpty
    }

    /// The speeds alone, while the controls can't be shown (helper missing, waiting for approval, unreachable).
    private var speeds: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            ForEach(Array(sensorFans.enumerated()), id: \.offset) { index, fan in
                FanSpeedRow(number: index + 1, rpm: fan.rpm, range: nil)
            }
        }
    }

    private func helperPrompt(_ text: LocalizedStringKey, button: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: PocketSpacing.m)
            Button(button, action: action).buttonStyle(.pocketPrimary)
        }
    }
}

/// The speeds the helper reports, the mode picker and the settings of a manual profile.
struct FanManualControls: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [modeItem]
    private static let modeItem = SettingsSearchItem("power.fan.mode", section: "Fanlar", title: "Fan modu",
                                                     keywords: "fan speed curve hız eğri sabit")

    let fans: [FanControlService.Fan]
    /// The monitor's readings: the helper's are fresh only while a manual profile is polled.
    let sensorFans: [FanSnapshot]
    @Binding var profile: FanProfile

    private enum Mode: String, CaseIterable, Identifiable {
        case system, fixed, temperature
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .system: "Sistem"
            case .fixed: "Sabit"
            case .temperature: "Sıcaklığa göre"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            ForEach(fans) { fan in
                FanSpeedRow(number: fan.id + 1, rpm: sensorFans.indices.contains(fan.id) ? sensorFans[fan.id].rpm : fan.rpm,
                            range: fan.range)
            }
            Picker(Self.modeItem.title, selection: mode) {
                ForEach(Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .settingsSearchAnchor(Self.modeItem)
            switch profile {
            case .system: EmptyView()
            case .fixed: fixedControls
            case .curve: curvePicker
            }
            Text(footnote).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var mode: Binding<Mode> {
        Binding {
            switch profile {
            case .system: .system
            case .fixed: .fixed
            case .curve: .temperature
            }
        } set: { mode in
            switch mode {
            case .system: profile = .system
            case .fixed: profile = .fixed(percent: fixedPercent)
            case .temperature: profile = FanControlService.temperatureCurve
            }
        }
    }

    private var fixedPercent: Double {
        if case let .fixed(percent) = profile { return percent }
        return 50
    }

    private var fixedControls: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack {
                Slider(value: Binding(get: { fixedPercent }, set: { profile = .fixed(percent: $0.rounded()) }), in: 0...100, step: 5) {
                    Text("Fan hızı")
                }
                .accessibilityValue(Text(verbatim: [pocketPercent(fixedPercent), target].compactMap { $0 }.joined(separator: ", ")))
                Text(verbatim: pocketPercent(fixedPercent)).monospacedDigit().frame(width: 44, alignment: .trailing)
            }
            if let target {
                Text(verbatim: target).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }

    private var target: String? { FanControlService.targetText(percent: fixedPercent, fans: fans) }

    /// A stored curve that is none of the presets (written by hand) keeps running and shows as "Özel".
    private var curvePicker: some View {
        HStack {
            Text("Eğri").foregroundStyle(.secondary)
            Spacer()
            Picker("Eğri", selection: Binding<FanCurvePreset?>(
                get: { FanCurvePreset(profile: profile) },
                set: { if let preset = $0 { profile = preset.profile } })) {
                ForEach(FanCurvePreset.allCases) { Text(verbatim: $0.title).tag(Optional($0)) }
                if FanCurvePreset(profile: profile) == nil { Text("Özel").tag(FanCurvePreset?.none) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
        }
    }

    private var footnote: String {
        switch profile {
        case .system: String(localized: "Fanları macOS yönetiyor.")
        case .fixed: String(localized: "Fanlar seçili oranda sabit; MacPocket kapanırsa ya da Mac çok ısınırsa sistem denetimine döner.")
        case let .curve(points):
            [Self.curveDescription(points), String(localized: "MacPocket kapanırsa ya da Mac çok ısınırsa sistem denetimine döner.")]
                .compactMap { $0 }.joined(separator: " ")
        }
    }

    /// "En düşük hızda 45 °C'ye kadar; tam hız 85 °C'de." from the curve's first and last points.
    static func curveDescription(_ points: [CurvePoint]) -> String? {
        let sorted = points.sorted { $0.celsius < $1.celsius }
        guard let idle = sorted.last(where: { $0.percent <= 0 }), let full = sorted.first(where: { $0.percent >= 100 }) else { return nil }
        return String(localized: "\(Int(idle.celsius)) °C’ye kadar en düşük hızda döner, \(Int(full.celsius)) °C’de tam hıza çıkar.")
    }
}

/// One fan's current speed, with its range when it is known.
struct FanSpeedRow: View {
    let number: Int
    let rpm: Double
    let range: ClosedRange<Double>?

    var body: some View {
        HStack {
            Text("Fan \(number)").foregroundStyle(.secondary)
            Spacer()
            Text("\(Int(rpm.rounded())) rpm").monospacedDigit().fontWeight(.semibold)
            if let range {
                Text("(\(Int(range.lowerBound))–\(Int(range.upperBound)))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
}

extension FanCurvePreset {
    var title: String {
        switch self {
        case .quiet: String(localized: "FanCurve.quiet", defaultValue: "Sessiz")
        case .balanced: String(localized: "FanCurve.balanced", defaultValue: "Dengeli")
        case .cool: String(localized: "FanCurve.cool", defaultValue: "Serin")
        }
    }
}

/// Shown outside Güç Merkezi while a manual fan profile is on, so loud fans always have a visible cause and a
/// one-click way back to macOS.
struct FanManualNotice: View {
    @ObservedObject private var service = FanControlService.shared

    var body: some View {
        if let summary = FanControlService.manualSummary(service.profile) {
            HStack(spacing: PocketSpacing.s) {
                Image(systemName: "fan.fill").foregroundStyle(PocketTone.warning.color).accessibilityHidden(true)
                Text("Fanlar elle ayarlı · \(summary)").font(.callout)
                Spacer(minLength: PocketSpacing.s)
                Button("Sisteme Bırak") { service.profile = .system }
                    .controlSize(.small)
                    .help("Fanların denetimini macOS’e geri verir")
            }
        }
    }
}
