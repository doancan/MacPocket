import AppKit
import MacPocketCore
import SwiftUI

/// The setting a search result is opening. A new one for every request, so the same setting opened twice is
/// shown twice.
package struct SettingsSearchTarget: Equatable {
    package let id: String
    private let request = UUID()

    package init(id: String) { self.id = id }
}

/// The settings rows that are on screen, or can be scrolled to, on the page a search result opens. Rows report
/// themselves; nothing is redrawn when they do.
@MainActor
package final class SettingsSearchRows {
    /// Counted: while one page fades into the next, both can hold a row with the same id.
    private var counts: [String: Int] = [:]
    package init() {}
    package var ids: Set<String> { Set(counts.keys) }

    fileprivate func add(_ id: String) { counts[id, default: 0] += 1 }

    fileprivate func remove(_ id: String) {
        let left = (counts[id] ?? 0) - 1
        counts[id] = left > 0 ? left : nil
    }
}

package extension EnvironmentValues {
    /// The id of the settings row a search result just opened; it is marked for a moment, then cleared.
    @Entry var settingsSearchHighlight: String?
    /// The setting being opened, while its page finds the row: a page with tabs of its own switches to the one
    /// that has it (`onSettingsSearch`).
    @Entry var settingsSearchTarget: SettingsSearchTarget?
    @Entry var settingsSearchRows: SettingsSearchRows?
    /// Rows that fill their card from edge to edge: the mark stays inside them instead of reaching around them.
    @Entry var settingsSearchRowsFillCard = false
}

package extension SettingsSearchItem {
    /// The title for a view that takes a localizable key. It is already in the app's language, so it is passed as the
    /// argument of the bare key "%@": as a key itself it could be translated a second time.
    var titleKey: LocalizedStringKey { "\(title)" }

    /// The page's heading, marked when no row near the searched setting is shown.
    static let pageAnchorID = "page.heading"
}

package extension View {
    /// Makes this settings row the place a search result for `item` scrolls to and marks; nil leaves the row as it
    /// is (a list where only the first row stands for its section).
    func settingsSearchAnchor(_ item: SettingsSearchItem?) -> some View {
        modifier(SettingsSearchAnchor(id: item?.id))
    }

    /// The page's heading: marked when no row near the searched setting is shown.
    func settingsSearchPageAnchor() -> some View {
        modifier(SettingsSearchAnchor(id: SettingsSearchItem.pageAnchorID))
    }

    /// Runs `action` when a search result opens one of `items`, before the page scrolls to its row: a page shows
    /// the tab, or opens the group, that has it.
    func onSettingsSearch(of items: [SettingsSearchItem], perform action: @escaping (SettingsSearchItem) -> Void) -> some View {
        modifier(SettingsSearchRequest(items: items, action: action))
    }
}

private struct SettingsSearchRequest: ViewModifier {
    let items: [SettingsSearchItem]
    let action: (SettingsSearchItem) -> Void
    @Environment(\.settingsSearchTarget) private var target

    func body(content: Content) -> some View {
        content.onChange(of: target, initial: true) { _, target in
            if let target, let item = items.first(where: { $0.id == target.id }) { action(item) }
        }
    }
}

private struct SettingsSearchAnchor: ViewModifier {
    let id: String?
    @Environment(\.settingsSearchHighlight) private var highlight
    @Environment(\.settingsSearchRows) private var rows
    @Environment(\.settingsSearchRowsFillCard) private var fillsCard

    func body(content: Content) -> some View {
        if let id {
            content
                .id(id)
                .onAppear { rows?.add(id) }
                .onDisappear { rows?.remove(id) }
                // A grouped form ignores `listRowBackground`; a tint just around the row's content shows instead.
                .background {
                    if highlight == id {
                        RoundedRectangle(cornerRadius: PocketRadius.small)
                            .fill(Color.accentColor.opacity(0.14))
                            .padding(.horizontal, fillsCard ? PocketSpacing.xs : -PocketSpacing.s)
                            .padding(.vertical, fillsCard ? PocketSpacing.xxs : -PocketSpacing.xs)
                            // A row that is off for now would gray its mark.
                            .environment(\.isEnabled, true)
                            .background { MarkedRowVisibility().accessibilityHidden(true) }
                    }
                }
        } else {
            content
        }
    }
}

/// Brings the marked row into view when `ScrollViewProxy` could not: it finds no radio group row in a form, and for a
/// form inside a page's scroll view it asks the form, which has nothing to scroll.
private struct MarkedRowVisibility: NSViewRepresentable {
    func makeNSView(context: Context) -> RowView { RowView() }
    func updateNSView(_ nsView: RowView, context: Context) {}

    final class RowView: NSView {
        /// After the proxy's own animated scroll.
        private static let delay = 0.4

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay) { [weak self] in self?.showIfHidden() }
        }

        private func showIfHidden() {
            var ancestor = enclosingScrollView
            while let scrollView = ancestor {
                ancestor = scrollView.superview?.enclosingScrollView
                let clip = scrollView.contentView
                guard let document = scrollView.documentView, document.bounds.height > clip.bounds.height else { continue }
                let middle = convert(bounds, to: document).midY
                guard !(clip.bounds.minY...clip.bounds.maxY).contains(middle) else { continue }
                let lowest = document.bounds.height - clip.bounds.height
                clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(max(middle - clip.bounds.height / 2, 0), lowest)))
                scrollView.reflectScrolledClipView(clip)
            }
        }
    }
}
