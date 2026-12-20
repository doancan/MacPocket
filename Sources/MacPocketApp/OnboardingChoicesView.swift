import MacPocketClipboard
import MacPocketCore
import MacPocketUI
import SwiftUI

/// The own switch of each wizard feature, read and written through the service that applies it.
@MainActor
enum OnboardingFeatureSwitch {
    static func switchedOn() -> Set<OnboardingFeature> {
        Set(OnboardingFeature.allCases.filter(isOn))
    }

    static func isOn(_ feature: OnboardingFeature) -> Bool {
        switch feature {
        case .clipboardHistory: ClipboardService.shared.settings.enabled
        case .windowSnapping: WindowLayoutService.shared.settings.enabled
        case .mouseScrolling: MouseScrollService.shared.settings.enabled
        case .textSnippets: TextSnippetService.shared.settings.enabled
        case .screenshot: false
        }
    }

    static func set(_ feature: OnboardingFeature, on: Bool) {
        switch feature {
        case .clipboardHistory: ClipboardService.shared.settings.enabled = on
        case .windowSnapping: WindowLayoutService.shared.settings.enabled = on
        case .mouseScrolling: MouseScrollService.shared.settings.enabled = on
        case .textSnippets: TextSnippetService.shared.settings.enabled = on
        case .screenshot: break
        }
    }
}

extension OnboardingFeature {
    var title: LocalizedStringKey {
        switch self {
        case .clipboardHistory: "Pano geçmişi"
        case .windowSnapping: "Pencere yerleşimi"
        case .screenshot: "Ekran görüntüsü"
        case .mouseScrolling: "Fare kaydırması"
        case .textSnippets: "Metin parçaları"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .clipboardHistory: "Kopyaladıklarını saklar; kısayolla geri çağırırsın."
        case .windowSnapping: "Pencereleri kısayolla ekranın yarısına veya köşesine yerleştirir."
        case .screenshot: "Alan, pencere veya tüm ekranı yakalar; üzerine not eklersin."
        case .mouseScrolling: "Fare tekerleğini akıcı kaydırır; yönünü trackpad’den ayrı seçersin."
        case .textSnippets: "Kısa bir kısaltma yazınca sık kullandığın metni ekler."
        }
    }

    var symbol: String {
        switch self {
        case .clipboardHistory: "doc.on.clipboard"
        case .windowSnapping: "rectangle.split.2x1"
        case .screenshot: "camera.viewfinder"
        case .mouseScrolling: "computermouse"
        case .textSnippets: "text.badge.plus"
        }
    }

    var tint: Color {
        switch self {
        case .clipboardHistory: Color(hex: 0x5E6AD2)
        case .windowSnapping: Color(hex: 0x0A84FF)
        case .screenshot: Color(hex: 0xFF375F)
        case .mouseScrolling: Color(hex: 0x30B0C7)
        case .textSnippets: Color(hex: 0xA2845E)
        }
    }
}

extension PocketModulePreset {
    var symbol: String {
        switch self {
        case .essentials: "leaf"
        case .developer: "chevron.left.forwardslash.chevron.right"
        case .everything: "square.grid.3x3.fill"
        }
    }

    /// Shown left to right from the lightest set.
    static let wizardOrder: [PocketModulePreset] = [.essentials, .developer, .everything]
}

/// "What will you use MacPocket for?": a module preset and the everyday features to turn on. Nothing changes until
/// Continue; Skip leaves every module and switch as it was.
struct OnboardingChoicesPage: View {
    @ObservedObject var model: OnboardingModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text("MacPocket’ı ne için kullanacaksın?").font(.system(size: 26, weight: .bold))
                    Text("Seçtiğin araçlar açılır ve izinler yalnız onlar için istenir. Hepsini sonra Ayarlar › Modüller’den değiştirebilirsin.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: PocketSpacing.m) {
                    ForEach(PocketModulePreset.wizardOrder) { preset in presetCard(preset) }
                }
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    Text("Her gün kullanılanlar").font(.headline)
                    VStack(spacing: 0) {
                        ForEach(OnboardingFeature.allCases) { feature in
                            featureRow(feature)
                            if feature != OnboardingFeature.allCases.last { Divider().padding(.leading, 52) }
                        }
                    }
                    .pocketCard(padding: PocketSpacing.m)
                }
            }
            .padding(.horizontal, PocketSpacing.xxl)
            .padding(.vertical, PocketSpacing.l)
        }
    }

    private func presetCard(_ preset: PocketModulePreset) -> some View {
        let selected = model.choices.preset == preset
        return Button { model.choices.select(preset) } label: {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                HStack {
                    PocketIconTile(symbol: preset.symbol, tint: PocketTheme.cobalt, size: PocketIconSize.item)
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.5))
                        .accessibilityHidden(true)
                }
                Text(verbatim: preset.localizedTitle).font(.headline)
                Text(verbatim: preset.localizedSummary).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .padding(PocketSpacing.m)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: selected ? 2 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func featureRow(_ feature: OnboardingFeature) -> some View {
        let needs = feature.module.requiredPermissions
        return HStack(spacing: PocketSpacing.m) {
            PocketIconTile(symbol: feature.symbol, tint: feature.tint, size: PocketIconSize.item)
            VStack(alignment: .leading, spacing: 2) {
                Text(feature.title).font(.headline)
                Text(feature.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !needs.isEmpty {
                    Text("Gerekir: \(needs.map(\.localizedTitle).formatted(.list(type: .and).locale(pocketLocale)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: PocketSpacing.m)
            Toggle(isOn: Binding(get: { model.choices.features.contains(feature) },
                                 set: { on in
                                     if on { model.choices.features.insert(feature) } else { model.choices.features.remove(feature) }
                                 })) { Text(feature.title) }
                .pocketSwitch().labelsHidden()
        }
        .padding(.vertical, PocketSpacing.s)
    }
}
