import AppKit
import MacPocketCore
import SwiftUI
import UniformTypeIdentifiers

/// Tab content of Fare → Kaydırma; the page supplies the heading, the scroll view and the module, permission and
/// device states.
struct MouseScrollView: View {
    @ObservedObject private var service = MouseScrollService.shared
    private static let labelWidth: CGFloat = 110

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketFeatureSwitchCard(title: "Kaydırma ayarlarını kullan",
                                    detail: "Farenin tekerleğini trackpad’den bağımsız ayarla. Trackpad ve Magic Mouse etkilenmez.",
                                    isOn: $service.settings.enabled)
            if let failure = service.failure {
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    PocketMessage(failure, tone: .warning)
                    Button("Yeniden Dene") { service.retry() }
                }
            }
            Group {
                direction
                speed
                modifiers
                exclusions
            }
            .disabled(!service.settings.enabled)
        }
    }

    private var direction: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Yön", icon: "arrow.up.arrow.down")
            Toggle("Dikey kaydırmayı ters çevir", isOn: $service.settings.reverseVertical)
            Toggle("Yatay kaydırmayı ters çevir", isOn: $service.settings.reverseHorizontal)
            Text("Trackpad’de doğal kaydırmayı açık bırakıp farede klasik yönü kullanabilirsin.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private var speed: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Hız", icon: "speedometer")
            speedRow("Dikey hız", value: $service.settings.verticalSpeed)
            speedRow("Yatay hız", value: $service.settings.horizontalSpeed)
            Divider()
            Toggle("Doğrusal kaydırma (hızlı çevirince hızlanmasın)", isOn: $service.settings.linear)
            Stepper(value: $service.settings.linesPerNotch, in: MouseScrollSettings.linesRange) {
                Text("Çentik başına \(service.settings.linesPerNotch) satır")
            }
            .disabled(!service.settings.linear)
            Divider()
            Toggle("Yumuşak kaydırma", isOn: $service.settings.smooth)
            HStack {
                Text("Kayma süresi").frame(width: Self.labelWidth, alignment: .leading)
                Slider(value: Binding(get: { Double(service.settings.smoothDurationMilliseconds) },
                                      set: { service.settings.smoothDurationMilliseconds = Int($0) }),
                       in: Double(MouseScrollSettings.durationRange.lowerBound)...Double(MouseScrollSettings.durationRange.upperBound), step: 20) {
                    Text("Kayma süresi")
                }
                .labelsHidden().frame(maxWidth: 240)
                .accessibilityValue(Text("\(service.settings.smoothDurationMilliseconds) ms"))
                Text("\(service.settings.smoothDurationMilliseconds) ms").monospacedDigit().foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .disabled(!service.settings.smooth)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private func speedRow(_ title: LocalizedStringKey, value: Binding<Double>) -> some View {
        let factor = value.wrappedValue.formatted(.number.precision(.fractionLength(0...2)).locale(pocketLocale))
        return HStack {
            Text(title).frame(width: Self.labelWidth, alignment: .leading)
            Slider(value: value, in: MouseScrollSettings.speedRange, step: 0.25) { Text(title) }
                .labelsHidden().frame(maxWidth: 240)
                .accessibilityValue(Text("\(factor) kat"))
            Text(verbatim: "×" + factor).monospacedDigit().foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private var modifiers: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Değiştirici tuşlar", icon: "option")
            HStack {
                Text("⌥ basılıyken")
                Spacer(minLength: PocketSpacing.m)
                Picker("⌥ basılıyken", selection: $service.settings.optionMultiplier) {
                    ForEach(MouseScrollSettings.optionMultipliers, id: \.self) { multiplier in
                        multiplier == 1 ? Text("Değiştirme") : Text("Hızlı kaydır ×\(multiplier)")
                    }
                }
                .labelsHidden().fixedSize()
                .pocketMenuPicker()
            }
            Toggle("⇧ basılıyken yatay kaydır", isOn: $service.settings.shiftScrollsHorizontally)
            Text("⇧ ile yatay kaydırma, bunu kendi yapan uygulamalarda iki kez uygulanmaz.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private var exclusions: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("Dokunulmayacak uygulamalar", icon: "app.badge")
            ForEach(service.settings.excludedBundleIDs, id: \.self) { bundleID in
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
                let name = url.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundleID
                HStack(spacing: PocketSpacing.s) {
                    PocketAppIcon(url: url, size: 18)
                    Text(verbatim: name)
                    Spacer()
                    Button { service.settings.excludedBundleIDs.removeAll { $0 == bundleID } } label: {
                        Image(systemName: "minus.circle").frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help(Text("\(name) hariç tutmasını kaldır"))
                    .accessibilityLabel(Text("\(name) hariç tutmasını kaldır"))
                }
            }
            Button { addExcluded() } label: { Label("Uygulama Ekle…", systemImage: "plus") }
            Text("Örneğin kendi kaydırma ayarı olan oyunlar ve tasarım uygulamaları.").font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private func addExcluded() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let ids = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }.filter { !service.settings.excludedBundleIDs.contains($0) }
        service.settings.excludedBundleIDs.append(contentsOf: ids)
    }
}
