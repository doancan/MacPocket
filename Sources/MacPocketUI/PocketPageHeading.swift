import SwiftUI

/// The standard top of every page: icon, title and subtitle (with optional actions on the right), then an
/// optional summary, then the page's sections as a full-width tab bar when the page provides them with
/// `pocketPageSections`. Keeping that order here means no page places its tabs differently.
package struct PocketPageHeading<Accessory: View, Summary: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let icon: String
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let summary: Summary
    @Environment(\.pocketTint) private var tint
    @Environment(\.pocketPageSections) private var sections
    @State private var availableWidth: CGFloat = 1_000

    package init(title: LocalizedStringKey, subtitle: LocalizedStringKey, icon: String,
         @ViewBuilder accessory: () -> Accessory, @ViewBuilder summary: () -> Summary) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.accessory = accessory()
        self.summary = summary()
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            headingRow
            summary
            if let sections {
                GlassTabBar(tabs: sections.tabs, selection: sections.selection, label: sections.label, tinted: sections.tinted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var headingRow: some View {
        Group {
            if availableWidth < 760 {
                VStack(alignment: .leading, spacing: PocketSpacing.m) {
                    heading
                    accessory
                }
            } else {
                HStack(alignment: .center, spacing: PocketSpacing.l) {
                    heading
                    Spacer(minLength: PocketSpacing.m)
                    accessory.fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
    }

    private var heading: some View {
        HStack(alignment: .center, spacing: PocketSpacing.l) {
            PocketIconTile(symbol: icon, tint: tint, size: PocketIconSize.page).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(title).font(.system(.title, design: .default, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                subtitleText

            }
            .settingsSearchPageAnchor()
        }
    }
}

extension PocketPageHeading {
    /// Above a tab bar the subtitle always takes two lines, so the tabs never move when a tab with a longer or
    /// shorter subtitle is chosen; a longer one ends in an ellipsis, with the whole text in the tooltip. Pages
    /// without tabs let it wrap.
    @ViewBuilder fileprivate var subtitleText: some View {
        let text = Text(subtitle).font(.callout).foregroundStyle(.secondary)
        if sections != nil {
            text.lineLimit(2, reservesSpace: true).truncationMode(.tail).help(Text(subtitle))
        } else {
            text.fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension PocketPageHeading where Summary == EmptyView {
    package init(title: LocalizedStringKey, subtitle: LocalizedStringKey, icon: String, @ViewBuilder accessory: () -> Accessory) {
        self.init(title: title, subtitle: subtitle, icon: icon, accessory: accessory) { EmptyView() }
    }
}

extension PocketPageHeading where Accessory == EmptyView, Summary == EmptyView {
    package init(title: LocalizedStringKey, subtitle: LocalizedStringKey, icon: String) {
        self.init(title: title, subtitle: subtitle, icon: icon) { EmptyView() } summary: { EmptyView() }
    }
}

/// A page's sections; choosing one replaces the page's content. `PocketPageHeading` shows them as a
/// full-width tab bar under the heading and summary. The selection is type-erased so it can travel through
/// the environment to a heading that a child view owns (each Ağ tool draws its own heading).
package struct PocketPageSections {
    fileprivate let tabs: [GlassTab<AnyHashable>]
    fileprivate let selection: Binding<AnyHashable>
    fileprivate let label: Text
    fileprivate let tinted: Bool

    package init<ID: Hashable & Sendable>(_ tabs: [GlassTab<ID>], selection: Binding<ID>, label: LocalizedStringKey, tinted: Bool = true) {
        self.tabs = tabs.map { GlassTab(id: AnyHashable($0.id), text: $0.title, symbol: $0.symbol, tint: $0.tint) }
        self.selection = Binding {
            AnyHashable(selection.wrappedValue)
        } set: { erased in
            // Only this page's own tabs can be chosen, so the value is always an `ID`.
            if let id = erased.base as? ID { selection.wrappedValue = id }
        }
        self.label = Text(label)
        self.tinted = tinted
    }
}

extension EnvironmentValues {
    @Entry package var pocketPageSections: PocketPageSections?
}

extension View {
    /// Gives the page heading inside this view its sections. Apply it to the heading itself, or to a child
    /// view that draws its own heading, so headings in sheets or unrelated content don't pick the tabs up.
    package func pocketPageSections<ID: Hashable & Sendable>(_ tabs: [GlassTab<ID>], selection: Binding<ID>, label: LocalizedStringKey,
                                          tinted: Bool = true) -> some View {
        environment(\.pocketPageSections, PocketPageSections(tabs, selection: selection, label: label, tinted: tinted))
    }
}
