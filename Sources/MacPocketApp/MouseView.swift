import AppKit
import MacPocketCore
import MacPocketUI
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
    /// The label column of every card on the page, so their controls start on one line.
    static let labelWidth: CGFloat = 130

    @Binding var tab: MouseTab
    @ObservedObject private var devices = PointerDeviceMonitor.shared
    @ObservedObject private var runtime = PocketModuleRuntime.shared
    @ObservedObject private var bluetooth = BluetoothPermission.shared
    @State private var interest = PointerDeviceInterest()
    @State private var trusted = false
    /// The app whose profile the Tuşlar and Kaydırma tabs edit; nil for all apps.
    @State private var application: String?

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Fare", subtitle: "Tuşlara eylem ata, kaydırmayı ve imleci farene göre ayarla.",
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
                        switch MouseAbsenceNotice.notice(miceFound: !devices.mice.isEmpty, bluetoothAllowed: bluetooth.allowed) {
                        case .none: EmptyView()
                        case .noMouse:
                            PocketMessage("Bağlı fare yok. Ayarların kaydedilir ve bir fare bağlanınca uygulanır.", tone: .neutral)
                        case .bluetoothPermission:
                            PocketPermissionCard(title: "Bluetooth",
                                                 detail: "Bluetooth fareleri görmek için Bluetooth izni gerekli. Ayarların kaydedilir ve fare görününce uygulanır.",
                                                 granted: false, request: { bluetooth.request() }, settingsURL: BluetoothPermission.settingsURL)
                        }
                        switch tab {
                        case .buttons: MouseButtonsView(application: $application)
                        case .scrolling: MouseScrollView(application: $application)
                        case .pointer: MousePointerView()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .pocketPage()
        // The rows for all apps have every setting; an app's profile leaves some out.
        .onSettingsSearch(of: MouseButtonsView.searchItems + MouseScrollView.searchItems) { _ in application = nil }
        .onAppear {
            trusted = AXIsProcessTrusted()
            bluetooth.refresh()
            interest.begin()
        }
        .onDisappear { interest.end() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = AXIsProcessTrusted()
            bluetooth.refresh()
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
