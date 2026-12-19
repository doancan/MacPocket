import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// The detected kind of a development server, beside its name.
struct DevServerTag: View {
    let kind: DevServerKind

    var body: some View {
        PocketStatusBadge(text: kind.displayName, systemImage: "chevron.left.forwardslash.chevron.right", tone: .accent)
    }
}

/// An address another device on the network opens, shown as text and a QR code.
struct SharedAddress: Identifiable, Hashable {
    let url: URL
    let name: String
    /// False for a server a browser has no page of (Metro): the address is for an app on another device.
    var opensInBrowser = true
    var id: URL { url }
}

/// Sheet with a server's network address and its QR code, for opening it on a phone or another computer.
struct SharedAddressSheet: View {
    let address: SharedAddress
    /// Made once: the code does not change while the sheet is open.
    private let qrImage: NSImage?
    @Environment(\.dismiss) private var dismiss

    init(address: SharedAddress) {
        self.address = address
        // Without a code the address is still shown and can be copied.
        qrImage = (try? PracticalTools.qrPNG(address.url.absoluteString)).flatMap(NSImage.init(data:))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            Text("\(address.name) ağ adresi").font(.title3.weight(.semibold))
            Text("Aynı ağdaki telefon veya bilgisayardan bu adresi aç ya da QR kodunu kamerayla okut.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let qrImage {
                Image(nsImage: qrImage).resizable().interpolation(.none).scaledToFit()
                    .frame(width: 200, height: 200)
                    .background(.white)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("\(address.url.absoluteString) için QR kodu")
            }
            HStack(spacing: PocketSpacing.s) {
                Text(verbatim: address.url.absoluteString)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: PocketSpacing.s)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(address.url.absoluteString, forType: .string)
                } label: { Label("Kopyala", systemImage: "doc.on.doc") }
            }
            .pocketCard(padding: PocketSpacing.s, radius: PocketRadius.medium)
            Text("Açılmıyorsa güvenlik duvarı gelen bağlantılara izin vermiyor ya da sunucu yalnız bu Mac’i dinliyor olabilir.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                if address.opensInBrowser { Button("Tarayıcıda Aç") { NSWorkspace.shared.open(address.url) } }
                Button("Kapat") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(PocketSpacing.l)
        .frame(width: 380)
    }
}
