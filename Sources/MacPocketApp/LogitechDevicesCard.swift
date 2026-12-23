import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Fare › Tuşlar: the connected Logitech devices and what they offer. Nothing is shown without one.
struct LogitechDevicesCard: View {
    @ObservedObject var service: LogitechDeviceService
    @State private var inspected: Inspected?

    private struct Inspected: Identifiable {
        let id: String
        let text: String
    }

    var body: some View {
        if service.state.needsAccess {
            PocketPermissionCard(title: "Giriş İzleme",
                                 detail: "Logitech aygıtının hareket tuşu gibi ek tuşlarını görmek için. Yazdıkların kaydedilmez.",
                                 granted: false, request: { service.requestAccess() }, settingsURL: OnboardingPermission.inputMonitoring.settingsURL().absoluteString)
        } else if !service.state.devices.isEmpty || !service.state.unread.isEmpty {
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                PocketSectionHeader("Logitech aygıtları", icon: "computermouse")
                ForEach(service.state.devices) { device in
                    row(name: device.profile.name, summary: summary(device), symbol: symbol(device),
                        information: .init(id: device.id, text: device.profile.diagnosticText))
                    if device.id != service.state.devices.last?.id || !service.state.unread.isEmpty { Divider() }
                }
                ForEach(service.state.unread) { device in
                    row(name: device.hid.productName, summary: String(localized: "Bağlı, ama özellikleri okunamadı"), symbol: "questionmark.circle",
                        information: .init(id: String(device.id), text: device.diagnosticText))
                    if device.id != service.state.unread.last?.id { Divider() }
                }
                if let name = service.vendorSoftwareName {
                    PocketMessage(String(localized: "\(name) da çalışıyor. Orada eylem atadığın bir tuşu burada da atarsan iki eylem birden çalışabilir."),
                                  tone: .warning)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).pocketCard()
            .sheet(item: $inspected) { LogitechDeviceInformation(deviceText: $0.text) }
        }
    }

    private func symbol(_ device: LogitechDeviceState) -> String {
        device.profile.isMouse ? "computermouse" : device.profile.kind == .keyboard ? "keyboard" : "dot.radiowaves.right"
    }

    private func row(name: String, summary: String, symbol: String, information: Inspected) -> some View {
        HStack(spacing: PocketSpacing.m) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(verbatim: name)
                Text(verbatim: summary).font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: PocketSpacing.s)
            Button("Aygıt Bilgisi…") { inspected = information }
                .accessibilityLabel(Text("\(name) aygıt bilgisi"))
        }
    }

    private func summary(_ device: LogitechDeviceState) -> String {
        let connection = device.profile.transport == .bluetooth ? "Bluetooth" : "USB"
        guard device.profile.isMouse else { return connection + " · " + String(localized: "Tuşları atanamıyor") }
        let held = device.heldByOthers.controls.count
        let free = device.profile.assignableControls.count - held
        var parts = [connection, free > 0 ? String(localized: "\(free) ek tuş") : String(localized: "Ek tuş yok")]
        if held > 0 { parts.append(String(localized: "\(held) tuş başka bir uygulamada")) }
        return parts.joined(separator: " · ")
    }
}

extension LogitechUnreadDevice {
    var diagnosticText: String {
        """
        \(hid.productName)
        Product ID: 0x\(String(hid.productID, radix: 16, uppercase: true)), transport: \(hid.transport.rawValue)
        Not read: \(reason)
        """
    }
}

/// What the device said about itself, to copy into a support request.
struct LogitechDeviceInformation: View {
    let deviceText: String
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private var text: String {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        return "MacPocket \(UpdateService.installedVersion), macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)\n"
            + deviceText
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            Text("Aygıt bilgisi").font(.headline)
            Text("Aygıtın desteklediği özellikler ve tuşlar. Seri numarası içermez.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(verbatim: text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(PocketSpacing.m)
            }
            .frame(height: 320)
            .background(PocketTheme.raised, in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
            HStack {
                Spacer()
                Button("Kapat") { dismiss() }.keyboardShortcut(.cancelAction)
                Button {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(text, forType: .string)
                } label: { Label(copied ? "Kopyalandı" : "Kopyala", systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .keyboardShortcut(.defaultAction).buttonStyle(.pocketPrimary)
            }
        }
        .padding(PocketSpacing.xl)
        .frame(width: 560)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}
