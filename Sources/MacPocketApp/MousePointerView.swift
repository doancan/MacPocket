import MacPocketCore
import MacPocketUI
import SwiftUI

/// Tab content of Fare → İmleç: speed on System Settings' scale and linear movement, applied live to every
/// connected mouse and put back when the switch or the module goes off.
struct MousePointerView: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [enabled, accelerationOff, speedItem]
    private static let enabled = SettingsSearchItem("mouse.pointer.enabled", section: "", title: "İmleç ayarlarını kullan",
                                                    keywords: "pointer cursor")
    private static let accelerationOff = SettingsSearchItem("mouse.pointer.acceleration", section: "Hız",
                                                            title: "İvmeyi kapat (doğrusal hareket)", keywords: "mouse acceleration linear")
    private static let speedItem = SettingsSearchItem("mouse.pointer.speed", section: "Hız", title: "İmleç hızı",
                                                      keywords: "pointer speed tracking")

    @ObservedObject private var service = MousePointerService.shared
    /// Read once: the slider starts at the system's speed until the person moves it.
    @State private var systemSpeed: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketFeatureSwitchCard(title: Self.enabled.titleKey,
                                    detail: "Farenin imleç hızını ve ivmesini Sistem Ayarları’ndan bağımsız ayarla. Trackpad etkilenmez.",
                                    isOn: $service.settings.enabled)
                .settingsSearchAnchor(Self.enabled)
            if case .failed(let names) = service.outcome {
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    PocketMessage(String(localized: "İmleç ayarı şu farelere uygulanamadı: \(names.formatted(.list(type: .and).locale(pocketLocale))). Bu farelerde sistem değeri kullanılıyor."),
                                  tone: .warning)
                    Button("Yeniden Dene") { service.retry() }
                }
            }
            speedCard.disabled(!service.settings.enabled)
        }
        .onAppear { systemSpeed = service.systemSpeed }
    }

    private var speedCard: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Hız", icon: "speedometer")
            HStack {
                Text(Self.speedItem.title).frame(width: MouseView.labelWidth, alignment: .leading)
                Slider(value: speedBinding, in: PointerSettings.speedRange) { Text(Self.speedItem.title) } minimumValueLabel: {
                    Image(systemName: "tortoise").accessibilityHidden(true)
                } maximumValueLabel: {
                    Image(systemName: "hare").accessibilityHidden(true)
                }
                .labelsHidden().frame(maxWidth: 280)
                .accessibilityValue(speedText)
                speedText.monospacedDigit().foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .settingsSearchAnchor(Self.speedItem)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Toggle(Self.accelerationOff.title, isOn: $service.settings.accelerationOff)
                    .settingsSearchAnchor(Self.accelerationOff)
                Text("İmleç, fareyi ne hızlı oynatırsan oynat aynı oranda gider.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Button("Sistem Değerine Dön") {
                service.settings.speed = nil
                service.settings.accelerationOff = false
            }
            .buttonStyle(.borderless)
            .disabled(service.settings.speed == nil && !service.settings.accelerationOff)
            Text("Değişiklikler hemen uygulanır. İmleç ayarlarını ya da modülü kapatınca ve MacPocket’ten çıkınca Sistem Ayarları’ndaki değer geri gelir. En yüksek hız Sistem Ayarları’ndakiyle aynıdır; macOS daha hızlı bir eğri sunmuyor.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private var speedBinding: Binding<Double> {
        Binding {
            let range = PointerSettings.speedRange
            return min(max(service.settings.speed ?? systemSpeed ?? 1, range.lowerBound), range.upperBound)
        } set: { service.settings.speed = $0 }
    }

    private var speedText: Text {
        guard let speed = service.settings.speed else { return Text("Sistem değeri") }
        return Text(verbatim: speed.formatted(.number.precision(.fractionLength(0...2)).locale(pocketLocale)))
    }
}
