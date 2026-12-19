import MacPocketCore
import MacPocketUI
import SwiftUI

/// The first card of a tab whose module is off: the tab's settings stay saved, one button turns the module back
/// on.
struct PocketModuleOffCard: View {
    let module: PocketModule
    @ObservedObject private var runtime = PocketModuleRuntime.shared

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketMessage(String(localized: "\(module.localizedTitle) modülü kapalı. Ayarların korunuyor."), tone: .neutral)
            Button("Modülü Aç") { runtime.setAvailable(module, true) }
            if let message = runtime.message { Text(message).font(.subheadline).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}

/// A tab's own on/off switch, with one line saying what it does.
struct PocketFeatureSwitchCard: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .pocketSwitchRow()
        .accessibilityLabel(Text(title))
        .accessibilityHint(Text(detail))
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}
