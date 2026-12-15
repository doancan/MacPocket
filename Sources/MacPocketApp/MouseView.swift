import AppKit
import MacPocketCore
import SwiftUI

extension MouseTab {
    var localizedTitle: String {
        switch self {
        case .buttons: String(localized: "Tuşlar")
        case .scrolling: String(localized: "Kaydırma")
        case .pointer: String(localized: "İmleç")
        }
    }

    var symbol: String {
        switch self {
        case .buttons: "cursorarrow.click.2"
        case .scrolling: "scroll"
        case .pointer: "cursorarrow.motionlines"
        }
    }

    /// The module behind the tab: buttons have their own, scrolling and pointer share one.
    var module: PocketModule {
        switch self {
        case .buttons: .mouseButtons
        case .scrolling, .pointer: .mouseScroll
        }
    }
}

/// Keeps the device list current while a page that shows it is on screen.
@MainActor final class PointerDeviceInterest {
    private let monitor: PointerDeviceMonitor
    init(monitor: PointerDeviceMonitor = .shared) { self.monitor = monitor }
    func begin() { monitor.retain(self) }
    func end() { monitor.release(self) }
}

/// Tools → Fare: buttons, scrolling and pointer of a mouse, one tab each. Each tab shows, in order, its module's
/// state, the missing-mouse note, then its own switch and settings.
struct MouseView: View {
    @Binding var tab: MouseTab
    @ObservedObject private var devices = PointerDeviceMonitor.shared
    @ObservedObject private var runtime = PocketModuleRuntime.shared
    @State private var interest = PointerDeviceInterest()
    @State private var trusted = false

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Fare", subtitle: "Tuşlara eylem ata, kaydırmayı ve imleci farene göre ayarla. Trackpad etkilenmez.",
                              icon: "computermouse") {
                deviceBadge
            } summary: {
                if !trusted {
                    PocketPermissionCard.accessibility(granted: false, detail: "Tuşları ve kaydırmayı değiştirmek için.")
                }
            }
            .pocketPageSections(MouseTab.allCases.map { GlassTab(id: $0, title: $0.localizedTitle, symbol: $0.symbol) },
                                selection: $tab, label: "Bölüm")
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.l) {
                    if !runtime.available.contains(tab.module) {
                        PocketModuleOffCard(module: tab.module)
                    } else {
                        if devices.mice.isEmpty {
                            PocketMessage("Bağlı fare yok. Ayarların kaydedilir ve bir fare bağlanınca uygulanır.", tone: .neutral)
                        }
                        switch tab {
                        case .buttons: MouseButtonsView()
                        case .scrolling: MouseScrollView()
                        case .pointer: MousePointerView()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .pocketPage()
        .onAppear {
            trusted = AXIsProcessTrusted()
            interest.begin()
        }
        .onDisappear { interest.end() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = AXIsProcessTrusted()
        }
    }

    @ViewBuilder private var deviceBadge: some View {
        switch devices.mice.count {
        case 0: PocketStatusBadge(text: "Fare bağlı değil", tone: .neutral)
        case 1: PocketStatusBadge(text: devices.mice[0].name, systemImage: "computermouse", tone: .success)
        default: PocketStatusBadge(text: String(localized: "\(devices.mice.count) fare"), systemImage: "computermouse", tone: .success)
        }
    }
}
