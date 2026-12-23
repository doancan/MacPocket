import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Scroll direction for trackpads and mice, each on its own. Shown at the top of Fare › Kaydırma and on the
/// Trackpad page; both edit the same setting of the Fare Kaydırma ve İmleç module (ADR 0023).
struct ScrollDirectionCard: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [direction]
    private static let direction = SettingsSearchItem("mouse.scroll.direction", section: "", title: "Cihaza göre kaydırma yönü",
                                                      keywords: "natural scrolling reverse doğal ters trackpad fare")

    /// The app whose own direction is edited; nil for all apps.
    var application: String?
    @ObservedObject private var service = MouseScrollService.shared
    @ObservedObject private var runtime = PocketModuleRuntime.shared
    private static let labelWidth: CGFloat = 110

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
                PocketSectionHeader(Self.direction.titleKey, icon: "arrow.up.arrow.down")
                    .settingsSearchAnchor(Self.direction)
                if application != nil {
                    Spacer(minLength: PocketSpacing.s)
                    EditedProfileLabel(application: application)
                }
            }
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
        row("Trackpad", \.trackpadChoice, \.trackpadDirection, identifier: "scrollDirection.trackpad")
        row("Fare", \.mouseChoice, \.mouseDirection, identifier: "scrollDirection.mouse")
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            service.systemNatural ? Text("macOS’te doğal kaydırma açık.") : Text("macOS’te doğal kaydırma kapalı.")
            Text("Doğal yönde içerik parmaklarınla birlikte hareket eder. Magic Mouse fare sayılır.")
        }
        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if !service.readsOrigin {
            PocketMessage("Bu macOS sürümünde kaydırmanın hangi aygıttan geldiği okunamıyor; yalnız tekerlekli farelerin yönü değişir.", tone: .warning)
        }
        if service.settings.choosesDirectionAnywhere, !service.settings.excludedBundleIDs.isEmpty {
            Text("Fare › Kaydırma’daki dokunulmayacak \(service.settings.excludedBundleIDs.count) uygulamada macOS’in yönü kullanılır.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if service.settings.choosesDirectionAnywhere, !service.trusted {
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

    private func row(_ title: LocalizedStringKey, _ general: WritableKeyPath<MouseScrollSettings, ScrollDirectionChoice>,
                     _ own: WritableKeyPath<MouseScrollOverrides, ScrollDirectionChoice?>, identifier: String) -> some View {
        ScrollSettingRow(service: service, application: application, general: general, own: own, name: title,
                         describe: Self.title) { choice in
            HStack(spacing: PocketSpacing.m) {
                Text(title).frame(width: Self.labelWidth, alignment: .leading)
                Picker(title, selection: choice) {
                    ForEach(ScrollDirectionChoice.allCases, id: \.self) { Text(verbatim: Self.title($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier(identifier)
                Spacer(minLength: 0)
            }
        }
    }

    private static func title(_ choice: ScrollDirectionChoice) -> String {
        switch choice {
        case .system: String(localized: "macOS’e uy")
        case .natural: String(localized: "Doğal")
        case .standard: String(localized: "Standart")
        }
    }

    private var moduleOff: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketMessage(String(localized: "Kaydırma yönü \(PocketModule.mouseScroll.localizedTitle) modülüyle çalışır; modül kapalı."), tone: .neutral)
            Button("Modülü Aç") { runtime.setAvailable(.mouseScroll, true) }
        }
    }
}
