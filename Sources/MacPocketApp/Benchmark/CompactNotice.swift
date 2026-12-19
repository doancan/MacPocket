import MacPocketUI
import SwiftUI

/// A one-line notice: tone icon, short summary, and an info button that opens the full explanation in a popover.
/// Keeps pages compact; the detail stays one click (or VoiceOver hint) away.
struct CompactNotice: View {
    let summary: String
    var detail: String?
    var tone: PocketTone = .neutral

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            Image(systemName: tone.symbol).foregroundStyle(tone.color).accessibilityHidden(true)
            Text(summary).font(.callout).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if let detail { InfoButton(text: detail) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PocketSpacing.m)
        .padding(.vertical, PocketSpacing.s)
        .background(tone.color.opacity(0.1), in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// An "i" that shows an explanation in a popover; reachable by keyboard. VoiceOver says "Bilgi" and reads the
/// explanation as the value, so a page of these is not twenty paragraphs of labels.
struct InfoButton: View {
    let text: String
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info.circle").foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        // The glyph is small: the click target reaches a few points past it.
        .contentShape(Rectangle().inset(by: -4))
        .help(text)
        .accessibilityLabel("Bilgi")
        .accessibilityValue(Text(text))
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            Text(text).font(.callout).textSelection(.enabled)
                .frame(width: 320, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding()
        }
    }
}
