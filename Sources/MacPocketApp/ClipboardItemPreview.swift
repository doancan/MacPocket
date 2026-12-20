import AppKit
import MacPocketClipboard
import MacPocketCore
import MacPocketShared
import MacPocketUI
import SwiftUI

/// The selected clipboard item in full inside the panel (⌘Y): long text scrolls and can be selected, an image is
/// shown at the panel's size, files are listed. A credential stays masked.
struct ClipboardItemPreview: View {
    let item: ClipboardItem
    @ObservedObject var service: ClipboardService
    /// nil while the image is being read; `.some(nil)` when it could not be read.
    @State private var image: NSImage??

    /// Laying out a megabyte of text in one view stalls the panel; the rest is in the item.
    static let maximumShownCharacters = 100_000

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(spacing: PocketSpacing.s) {
                Label(item.content.kind.title, systemImage: item.content.kind.symbol).font(.headline)
                Spacer()
                Text(item.copiedAt.formatted(.relative(presentation: .named).locale(pocketLocale)))
                    .font(.caption).glassLegibleSecondary()
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(PocketSpacing.l)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Önizleme")
    }

    @ViewBuilder private var content: some View {
        if item.secret != nil {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                Text(item.title).font(.body.monospaced())
                Text("Anahtar ve belirteçler önizlemede de gizli kalır; yapıştırınca tam hâli gider.")
                    .font(.callout).glassLegibleSecondary()
            }
        } else {
            switch item.content {
            case .text(let text):
                textPreview(text)
            case .link(let url):
                textPreview(url.absoluteString)
            case .image(let reference):
                Group {
                    switch image {
                    case .none:
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .some(.some(let image)):
                        Image(nsImage: image).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .accessibilityLabel(item.title)
                    case .some(.none):
                        Text("Görsel okunamadı.").glassLegibleSecondary()
                    }
                }
                .task(id: reference.fileName) {
                    image = nil
                    let loaded = await service.previewImage(for: reference)
                    guard !Task.isCancelled else { return }
                    image = .some(loaded)
                }
            case .files(let urls):
                ScrollView {
                    VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                        ForEach(urls, id: \.self) { url in
                            Label {
                                Text(verbatim: url.path).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                            } icon: {
                                PocketAppIcon(url: url, size: 18)
                            }
                        }
                    }
                }
            }
        }
    }

    private func textPreview(_ text: String) -> some View {
        let shown = text.prefix(Self.maximumShownCharacters)
        return ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                Text(verbatim: String(shown))
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if shown.endIndex < text.endIndex {
                    Text("İlk \(Self.maximumShownCharacters) karakter gösteriliyor; yapıştırınca tamamı gider.")
                        .font(.caption).glassLegibleSecondary()
                }
            }
        }
    }
}
