import MacPocketCore
import SwiftUI

/// Güç Merkezi → Fanlar. Shows controls only when the helper is installed and answering; otherwise one
/// honest line about why not.
struct FanControlCard: View {
    @ObservedObject private var service = FanControlService.shared
    /// The monitor's fan readings, refreshed with every sample; the helper is asked only for what it controls.
    let sensorFans: [FanSnapshot]
    let isWindowVisible: @MainActor () -> Bool
    @State private var repairing = false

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
                controls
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
                speedRow(number: index + 1, rpm: fan.rpm, range: nil)
            }
        }
    }

    private func speedRow(number: Int, rpm: Double, range: ClosedRange<Double>?) -> some View {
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

    private func helperPrompt(_ text: LocalizedStringKey, button: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: PocketSpacing.m)
            Button(button, action: action).buttonStyle(.pocketPrimary)
        }
    }

    private var mode: Binding<Mode> {
        Binding {
            switch service.profile {
            case .system: .system
            case .fixed: .fixed
            case .curve: .temperature
            }
        } set: { mode in
            switch mode {
            case .system: service.profile = .system
            case .fixed: service.profile = .fixed(percent: fixedPercent)
            case .temperature: service.profile = FanControlService.temperatureCurve
            }
        }
    }

    private var fixedPercent: Double {
        if case let .fixed(percent) = service.profile { return percent }
        return 50
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            ForEach(service.fans) { fan in
                // The helper's reading is fresh only while a manual profile is polled; the monitor's always is.
                speedRow(number: fan.id + 1, rpm: sensorFans.indices.contains(fan.id) ? sensorFans[fan.id].rpm : fan.rpm,
                         range: fan.range)
            }
            Picker("Fan modu", selection: mode) {
                ForEach(Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            if case .fixed = service.profile {
                HStack {
                    Slider(value: Binding(get: { fixedPercent }, set: { service.profile = .fixed(percent: $0.rounded()) }), in: 0...100, step: 5) {
                        Text("Fan hızı")
                    }
                    Text(verbatim: pocketPercent(fixedPercent)).monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }
            Text(footnote).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footnote: LocalizedStringKey {
        switch service.profile {
        case .system: "Fanları macOS yönetiyor."
        case .fixed: "Fanlar seçili oranda sabit; MacPocket kapanırsa ya da Mac çok ısınırsa sistem denetimine döner."
        case .curve: "Hız sıcaklığa göre ayarlanır; MacPocket kapanırsa ya da Mac çok ısınırsa sistem denetimine döner."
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
