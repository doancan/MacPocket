import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Fare › Tuşlar: ignores the second press a worn button sends right after its release. Independent of the button
/// assignments' switch.
struct MouseClickFilterCard: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [enabled, windowItem, buttonsItem]
    private static let enabled = SettingsSearchItem("mouse.clickFilter.enabled", section: "Çift tıklama süzgeci",
                                                    title: "Yıpranmış tuşun fazladan tıklamasını süz", keywords: "double click debounce chatter çift tıklama")
    private static let windowItem = SettingsSearchItem("mouse.clickFilter.window", section: "Çift tıklama süzgeci", title: "Süre",
                                                       keywords: "double click milliseconds çift tıklama")
    private static let buttonsItem = SettingsSearchItem("mouse.clickFilter.buttons", section: "Çift tıklama süzgeci", title: "Tuşlar",
                                                        keywords: "left right middle sol sağ orta")

    @ObservedObject private var service: MouseClickFilterService
    private static let labelWidth: CGFloat = 110

    init(service: MouseClickFilterService = .shared) { self.service = service }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Çift tıklama süzgeci", icon: "cursorarrow.click.badge.clock") {
                if service.settings.enabled {
                    Text("Bu oturumda süzülen tıklama: \(service.filteredThisSession)").monospacedDigit()
                }
            }
            Toggle(isOn: $service.settings.enabled) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(Self.enabled.title)
                    Text("Bir tuş bırakıldıktan hemen sonra gelen ikinci basışı ve bırakışını yok sayar; tek tıklama çift tıklamaya dönüşmez.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .pocketSwitchRow()
            .accessibilityIdentifier("mouse-click-filter.enabled")
            .settingsSearchAnchor(Self.enabled)
            Group {
                window
                buttons
            }
            .disabled(!service.settings.enabled)
            Text("Yalnız fareye uygulanır; trackpad tıklamaları ve uygulamaların gönderdiği tıklamalar etkilenmez. Hızlı çift tıklamaların kaçıyorsa süreyi kısalt.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            states
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private var window: some View {
        let milliseconds = service.settings.windowMilliseconds
        return HStack {
            Text(Self.windowItem.title).frame(width: Self.labelWidth, alignment: .leading)
            Slider(value: Binding(get: { Double(milliseconds) }, set: { service.settings.windowMilliseconds = Int($0.rounded()) }),
                   in: Double(MouseClickFilterSettings.windowRange.lowerBound)...Double(MouseClickFilterSettings.windowRange.upperBound),
                   step: 10) { Text(Self.windowItem.title) }
                .labelsHidden().frame(maxWidth: 240)
                .accessibilityValue(Text("\(milliseconds) ms"))
            Text("\(milliseconds) ms").monospacedDigit().foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .settingsSearchAnchor(Self.windowItem)
    }

    private var buttons: some View {
        HStack(spacing: PocketSpacing.m) {
            Text(Self.buttonsItem.title).frame(width: Self.labelWidth, alignment: .leading)
            ForEach(MouseFilteredButton.allCases, id: \.self) { button in
                Toggle(button.title, isOn: Binding(get: { service.settings.buttons.contains(button) },
                                                   set: { on in
                                                       if on { service.settings.buttons.insert(button) } else { service.settings.buttons.remove(button) }
                                                   }))
            }
            Spacer(minLength: 0)
        }
        .settingsSearchAnchor(Self.buttonsItem)
    }

    @ViewBuilder private var states: some View {
        if service.settings.enabled {
            if !service.readsOrigin {
                PocketMessage("Bu macOS sürümünde tıklamanın hangi aygıttan geldiği okunamıyor; süzgeç trackpad’e dokunmamak için çalışmıyor.", tone: .warning)
            } else if !service.trusted {
                PocketMessage("Erişilebilirlik izni olmadan süzgeç çalışmaz.", tone: .warning)
            } else if service.settings.buttons.isEmpty {
                PocketMessage("Hiçbir tuş seçili değil.", tone: .neutral)
            }
            if let failure = service.failure {
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    PocketMessage(failure, tone: .warning)
                    Button("Yeniden Dene") { service.retry() }
                }
            }
        }
    }
}

private extension MouseFilteredButton {
    var title: LocalizedStringKey {
        switch self {
        case .left: "Sol"
        case .right: "Sağ"
        case .middle: "Orta tuş"
        case .other: "Yan tuşlar"
        }
    }
}
