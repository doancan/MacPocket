import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Fare › Tuşlar: ignores the second press a worn button sends right after its release. Independent of the button
/// assignments' switch.
struct MouseClickFilterCard: View {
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
                    Text("Yıpranmış tuşun fazladan tıklamasını süz")
                    Text("Bir tuş bırakıldıktan hemen sonra gelen ikinci basışı ve bırakışını yok sayar; tek tıklama çift tıklamaya dönüşmez.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .pocketSwitchRow()
            .accessibilityIdentifier("mouse-click-filter.enabled")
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
            Text("Süre").frame(width: Self.labelWidth, alignment: .leading)
            Slider(value: Binding(get: { Double(milliseconds) }, set: { service.settings.windowMilliseconds = Int($0.rounded()) }),
                   in: Double(MouseClickFilterSettings.windowRange.lowerBound)...Double(MouseClickFilterSettings.windowRange.upperBound),
                   step: 10) { Text("Süre") }
                .labelsHidden().frame(maxWidth: 240)
                .accessibilityValue(Text("\(milliseconds) ms"))
            Text("\(milliseconds) ms").monospacedDigit().foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }

    private var buttons: some View {
        HStack(spacing: PocketSpacing.m) {
            Text("Tuşlar").frame(width: Self.labelWidth, alignment: .leading)
            ForEach(MouseFilteredButton.allCases, id: \.self) { button in
                Toggle(button.title, isOn: Binding(get: { service.settings.buttons.contains(button) },
                                                   set: { on in
                                                       if on { service.settings.buttons.insert(button) } else { service.settings.buttons.remove(button) }
                                                   }))
            }
            Spacer(minLength: 0)
        }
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
