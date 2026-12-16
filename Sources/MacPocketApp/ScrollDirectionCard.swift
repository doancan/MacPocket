import AppKit
import MacPocketCore
import SwiftUI

/// Scroll direction for trackpads and mice, each on its own. Shown at the top of Fare › Kaydırma and on the
/// Trackpad page; both edit the same setting of the Fare Kaydırma ve İmleç module (ADR 0023).
struct ScrollDirectionCard: View {
    @ObservedObject private var service = MouseScrollService.shared
    @ObservedObject private var runtime = PocketModuleRuntime.shared
    private static let labelWidth: CGFloat = 110

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Cihaza göre kaydırma yönü", icon: "arrow.up.arrow.down")
            if runtime.available.contains(.mouseScroll) {
                choices
            } else {
                moduleOff
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
        .onAppear { service.refreshSystemDirection() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scrollDirection.card")
    }

    @ViewBuilder private var choices: some View {
        row("Trackpad", selection: $service.settings.trackpadDirection, identifier: "scrollDirection.trackpad")
        row("Fare", selection: $service.settings.mouseDirection, identifier: "scrollDirection.mouse")
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            service.systemNatural ? Text("macOS’te doğal kaydırma açık.") : Text("macOS’te doğal kaydırma kapalı.")
            Text("Doğal yönde içerik parmaklarınla birlikte hareket eder. Magic Mouse fare sayılır; uygulamaların gönderdiği kaydırmalar değişmez.")
        }
        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if !service.readsOrigin {
            PocketMessage("Bu macOS sürümünde kaydırmanın hangi aygıttan geldiği okunamıyor; yalnız tekerlekli farelerin yönü değişir.", tone: .warning)
        }
        if service.settings.choosesDirection, !service.settings.excludedBundleIDs.isEmpty {
            Text("Fare › Kaydırma’daki dokunulmayacak \(service.settings.excludedBundleIDs.count) uygulamada macOS’in yönü kullanılır.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if service.settings.choosesDirection, !service.trusted {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                PocketMessage("Erişilebilirlik izni olmadan seçtiğin yön uygulanmaz; kaydırma macOS’in ayarıyla çalışır.", tone: .warning)
                Button("Erişilebilirlik Ayarlarını Aç…") {
                    if let url = URL(string: PocketPermissionCard.accessibilitySettingsURL) { NSWorkspace.shared.open(url) }
                }
            }
        }
        if let failure = service.failure {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                PocketMessage(failure, tone: .warning)
                Button("Yeniden Dene") { service.retry() }
            }
        }
    }

    private func row(_ title: LocalizedStringKey, selection: Binding<ScrollDirection?>, identifier: String) -> some View {
        HStack(spacing: PocketSpacing.m) {
            Text(title).frame(width: Self.labelWidth, alignment: .leading)
            Picker(title, selection: selection) {
                Text("macOS’e uy").tag(ScrollDirection?.none)
                Text("Doğal").tag(ScrollDirection?.some(.natural))
                Text("Standart").tag(ScrollDirection?.some(.standard))
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier(identifier)
            Spacer(minLength: 0)
        }
    }

    private var moduleOff: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketMessage(String(localized: "Kaydırma yönü \(PocketModule.mouseScroll.localizedTitle) modülüyle çalışır; modül kapalı."), tone: .neutral)
            Button("Modülü Aç") { runtime.setAvailable(.mouseScroll, true) }
        }
    }
}
