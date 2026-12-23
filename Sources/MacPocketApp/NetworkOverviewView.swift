import MacPocketCore
import MacPocketShared
import MacPocketUI
import SwiftUI

/// Ağ Yönetimi › Genel Durum: is the connection healthy and, if not, where it breaks; the link, addresses and
/// resolvers in use; the traffic right now; and the outage history. The diagnosis runs by itself on the first visit
/// of a session and when its result has gone stale (`ConnectionAutoDiagnosis`), only while the window is on screen.
/// Everything else is read locally from the shared system sample and the System Configuration store; the public
/// address is asked for only as the Stats Bar setting or the Göster button allows.
struct NetworkOverviewView: View {
    let model: PocketModel
    let diagnosis: ConnectionDiagnosisModel
    @ObservedObject private var navigation: PocketNavigation
    @ObservedObject private var settings = MenuBarSettingsStore.shared
    @ObservedObject private var history = MenuBarHistory.shared
    @Environment(\.menuBarDetailReaders) private var readers
    @State private var windowVisible = false
    @State private var wifi: WiFiLink?
    @State private var dnsServers: [String] = []
    /// The person pressed Göster on this page; the answer is cached by `PublicIPService` for later visits.
    @State private var publicIPRequested = false

    init(model: PocketModel, diagnosis: ConnectionDiagnosisModel = .shared) {
        self.model = model
        self.diagnosis = diagnosis
        navigation = model.navigation
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                PocketPageHeading(title: "Ağ Genel Durumu",
                                  subtitle: "Bağlantının sağlığı, kullandığın ağ ve adresler, anlık trafik ve kesintiler tek bakışta.",
                                  icon: NetworkTab.overview.symbol) {
                    Button { Task { await diagnosis.run(on: networkKey) } } label: {
                        Label(diagnosis.measurement == nil ? "Bağlantıyı Tanıla" : "Yeniden Tanıla", systemImage: "waveform.path.ecg")
                    }
                    .disabled(diagnosis.running)
                    .keyboardShortcut("r", modifiers: .command)
                }
                ConnectionVerdictCard(measurement: diagnosis.measurement, measuredAt: diagnosis.measuredAt, running: diagnosis.running)
                ConnectionPathCard(measurement: diagnosis.measurement, running: diagnosis.running)
                HStack(alignment: .top, spacing: PocketSpacing.l) {
                    NetworkLinkCard(connectivity: model.system?.connectivity, network: model.system?.network, wifi: wifi,
                                    gateway: diagnosis.measurement?.gateway, dnsServers: dnsServers, publicIP: publicIPText,
                                    showPublicIP: { publicIPRequested = true })
                    NetworkThroughputCard(network: model.system?.network, history: history.samples,
                                          openTraffic: { navigation.open(NetworkTab.traffic) })
                }
                // Both cards as tall as the taller one.
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: PocketSpacing.m) {
                    ForEach([NetworkTab.wifi, .speedTest, .localNetwork]) { tab in
                        NetworkToolLink(tab: tab) { navigation.open(tab) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                ConnectionOutageCard()
                Label("Bu sekme her oturumda ilk açıldığında ve son ölçüm \(ConnectionAutoDiagnosis.staleMinutes) dakikadan eskiyse, pencere ekrandayken bağlantıyı kendiliğinden tanılar (ağ değişince de): modeme ve 1.1.1.1’e üçer ping, bir DNS sorgusu, captive.apple.com’dan bir sayfa isteği; 1.1.1.1 yanıt vermezse 8.8.8.8’e (443) bir bağlantı. Genel IP adresi api.ipify.org’dan yalnız Göster’e bastığında veya İstatistik Çubuğu’nda açıksa alınır; diğer bilgiler Mac’in kendisinden okunur.",
                      systemImage: "lock.shield")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(PocketSpacing.page)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background { MainWindowVisibility(changed: { windowVisible = $0 }) }
        // The model keeps the session's result and runs one measurement at a time, so the tab being rebuilt or
        // the window coming back cannot start a second one; a move to another network measures again.
        .task(id: NetworkVisit(visible: windowVisible, network: networkKey)) {
            await readResolvers()
            await diagnosis.runIfDue(visible: windowVisible, network: networkKey)
        }
        .task(id: windowVisible && model.system?.connectivity?.link == .wifi) { await followWiFi() }
        .task(id: windowVisible && publicIPAllowed ? publicIPNetwork : nil) { await followPublicIP() }
    }

    // MARK: Live reads, only while the window is on screen

    /// Wi-Fi details at the Wi-Fi page's pace; never scans and never asks for Location access.
    private func followWiFi() async {
        guard windowVisible, model.system?.connectivity?.link == .wifi else { wifi = nil; return }
        let read = readers.wifiLink
        while !Task.isCancelled {
            let link = await Task.detached(priority: .utility) { read() }.value
            wifi = WiFiLink.settled(link, previous: wifi)
            do { try await Task.sleep(for: WiFiModel.interval) } catch { return }
        }
    }

    /// The resolvers change only with the network, so they are read once per network.
    private func readResolvers() async {
        guard windowVisible else { return }
        dnsServers = await Task.detached(priority: .utility) { LocalNetwork.dnsServers() }.value
    }

    private func followPublicIP() async {
        guard windowVisible, publicIPAllowed, let network = publicIPNetwork else { return }
        let service = readers.publicIP
        while !Task.isCancelled {
            await service.refreshIfDue(on: network)
            do { try await Task.sleep(for: PublicIPService.checkInterval) } catch { return }
        }
    }

    // MARK: Public address

    /// Asked for only when the Stats Bar is set to show it, or after Göster on this page.
    private var publicIPAllowed: Bool { settings.preferences.settings(for: .network).showPublicIP || publicIPRequested }

    /// Nil until the first system sample, so the sample arriving does not read as a move to another network.
    private var networkKey: String? { model.system.map { PublicIPState.networkKey(of: $0) } }
    private var publicIPNetwork: String? { PublicIPState.askableNetwork(of: model.system) }

    private var publicIPText: NetworkLinkCard.PublicIP {
        guard publicIPAllowed else { return .hidden }
        guard let network = publicIPNetwork else { return .value("—") }
        switch readers.publicIP.state.result(on: network) {
        case .address(let address)?: return .value(address)
        case .failed?: return .value(String(localized: "Alınamadı"))
        case nil: return .value(String(localized: "Alınıyor…"))
        }
    }
}

// MARK: - Cards

/// The link in use and the addresses around it: kind, Wi-Fi details, this Mac's and the public address, the
/// router and the resolvers.
struct NetworkLinkCard: View {
    enum PublicIP: Equatable {
        /// Not asked for yet; the row offers Göster.
        case hidden
        case value(String)
    }

    let connectivity: ConnectivitySnapshot?
    let network: NetworkSnapshot?
    let wifi: WiFiLink?
    let gateway: String?
    let dnsServers: [String]
    let publicIP: PublicIP
    let showPublicIP: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Bağlantı", icon: linkSymbol)
            VStack(spacing: PocketSpacing.s) {
                InfoRow(title: "Bağlantı türü", value: linkText)
                if connectivity?.link == .wifi, let wifi, wifi.isAssociated {
                    // Without Location access macOS withholds the name; the row is left out rather than explained.
                    if let name = wifi.ssid { InfoRow(title: "Wi-Fi ağı", value: name) }
                    InfoRow(title: "Kanal", value: wifi.channelText)
                    InfoRow(title: "Wi-Fi sinyali", value: wifi.signalQuality.map { "\(wifi.signalText) · \($0.title)" } ?? wifi.signalText)
                    InfoRow(title: "Bağlantı hızı", value: wifi.transmitRateText)
                }
                Divider()
                InfoRow(title: "Birincil arayüz", value: network?.primaryInterface ?? String(localized: "Bağlantı yok"))
                InfoRow(title: "Yerel IP adresi", value: network?.localIPv4 ?? "—")
                publicIPRow
                InfoRow(title: "Modem (ağ geçidi)", value: gateway ?? "—")
                InfoRow(title: "DNS sunucuları", value: dnsServers.isEmpty ? "—" : dnsServers.joined(separator: ", "))
                    .help(dnsServers.joined(separator: "\n"))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pocketCard()
    }

    @ViewBuilder private var publicIPRow: some View {
        switch publicIP {
        case .value(let text):
            InfoRow(title: "Genel IP adresi", value: text)
        case .hidden:
            HStack(spacing: PocketSpacing.xs + 2) {
                Text("Genel IP adresi").foregroundStyle(.secondary)
                Spacer(minLength: PocketSpacing.s)
                Button("Göster", action: showPublicIP)
                    .buttonStyle(.link)
                    .help("Adresi api.ipify.org’dan sorar; bu sekme ekrandayken en fazla 10 dakikada bir ve ağ değiştiğinde yeniden sorar")
                    .accessibilityLabel("Genel IP adresini göster")
            }
            .font(.callout)
        }
    }

    private var linkText: String {
        let kind = pocketLinkTitle(connectivity?.link)
        guard connectivity?.vpnActive == true else { return kind }
        return kind + " · VPN"
    }

    private var linkSymbol: String {
        switch connectivity?.link ?? ConnectivitySnapshot.Link.none {
        case .wifi: "wifi"
        case .ethernet: "cable.connector"
        case .other: "network"
        case .none: "wifi.slash"
        }
    }
}

/// Download and upload right now and over the last minutes, from the system sample and the history the Stats Bar
/// keeps anyway, and what moved since MacPocket started. Reads nothing of its own.
struct NetworkThroughputCard: View {
    let network: NetworkSnapshot?
    let history: [MenuBarSample]
    let openTraffic: () -> Void

    private static let downloadColor = PocketTheme.download
    private static let uploadColor = PocketTheme.upload

    var body: some View {
        let down = MenuBarFormatter.rate(network?.receivedBytesPerSecond, binary: pocketBinaryUnits)
        let up = MenuBarFormatter.rate(network?.sentBytesPerSecond, binary: pocketBinaryUnits)
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Anlık trafik", icon: "arrow.up.arrow.down") {
                Button(action: openTraffic) {
                    HStack(spacing: PocketSpacing.xxs) {
                        Text("Uygulamalara Göre")
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
                    }
                }
                .buttonStyle(.link)
                .help("Ağ Trafiği’ni aç")
            }
            HStack(alignment: .top, spacing: PocketSpacing.l) {
                reading("İndirme", symbol: "arrow.down", value: down, color: Self.downloadColor)
                reading("Yükleme", symbol: "arrow.up", value: up, color: Self.uploadColor)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(OverviewText.spokenNetwork(down: down, up: up))
            HistoryChart(series: [
                .init(name: String(localized: "İndirme"), color: Self.downloadColor, values: history.compactMap { s in s.networkDown.map { (s.date, $0) } }),
                .init(name: String(localized: "Yükleme"), color: Self.uploadColor, values: history.compactMap { s in s.networkUp.map { (s.date, $0) } }),
            ], height: 72, axisLabel: { MenuBarFormatter.rate($0, binary: pocketBinaryUnits) })
            Spacer(minLength: 0)
            Divider()
            VStack(spacing: PocketSpacing.s) {
                InfoRow(title: "Bu oturumda alınan",
                        value: network.map { MenuBarFormatter.bytes(Double($0.totalReceivedBytes), binary: pocketBinaryUnits) } ?? "—")
                InfoRow(title: "Bu oturumda gönderilen",
                        value: network.map { MenuBarFormatter.bytes(Double($0.totalSentBytes), binary: pocketBinaryUnits) } ?? "—")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pocketCard()
    }

    private func reading(_ title: LocalizedStringKey, symbol: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            Label { Text(title) } icon: { Image(systemName: symbol).fontWeight(.bold).foregroundStyle(color.readableText) }
                .font(.subheadline).foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.system(.title, design: .rounded, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What the automatic run and the resolver read follow: the window coming on screen and the network changing.
private struct NetworkVisit: Hashable {
    let visible: Bool
    let network: String?
}

/// A way into another Ağ tool, with what it is for.
private struct NetworkToolLink: View {
    let tab: NetworkTab
    let open: () -> Void
    @Environment(\.pocketTint) private var tint
    @State private var hovering = false
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: PocketSpacing.m) {
                PocketIconTile(symbol: tab.symbol, tint: tint, size: PocketIconSize.item)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(verbatim: tab.title).font(.headline)
                    Text(verbatim: tab.detail).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2, reservesSpace: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .opacity(hovering ? 1 : 0.5)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pocketCard(padding: PocketSpacing.m)
        // Hover lights the card with the page color instead of moving it, as the Overview tiles do.
        .overlay {
            let shape = RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)
            shape.fill(tint.opacity(hovering ? 0.06 : 0))
                .overlay { shape.strokeBorder(tint.opacity(hovering ? 0.5 : 0), lineWidth: 1) }
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
        .help(Text("\(tab.title) aracını aç"))
        .accessibilityLabel(Text(verbatim: tab.title))
        .accessibilityHint(Text(verbatim: tab.detail))
    }
}
