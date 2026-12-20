import MacPocketCore
import MacPocketHomebrew
import MacPocketUI
import SwiftUI

/// A titled group of rows on a card that spans the page, as on the other Geliştirici tabs. Rows are separated by
/// hairlines; `LabeledContent` rows put their label on the leading side and their values and buttons on the trailing
/// side, switches sit on the trailing edge.
struct HomebrewCard<Accessory: View, Content: View>: View {
    let title: LocalizedStringKey
    let icon: String
    var footer: Text?
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringKey, icon: String, footer: Text? = nil, @ViewBuilder accessory: () -> Accessory,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.footer = footer
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(spacing: PocketSpacing.m) {
                PocketSectionHeader(title, icon: icon)
                accessory
            }
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider() }
                        row.padding(.vertical, PocketSpacing.s)
                    }
                }
            }
            if let footer {
                footer.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .labeledContentStyle(HomebrewRowStyle())
        .pocketSwitchRow()
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}

extension HomebrewCard where Accessory == EmptyView {
    init(_ title: LocalizedStringKey, icon: String, footer: Text? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, icon: icon, footer: footer, accessory: { EmptyView() }, content: content)
    }
}

/// A card row: the label takes the room it needs on the leading side, the value and buttons line up on the trailing
/// edge, as in a grouped form.
struct HomebrewRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: PocketSpacing.l) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: PocketSpacing.s) {
                configuration.content
            }
            .multilineTextAlignment(.trailing)
        }
    }
}

/// A row's title with a secondary line under it, and optionally the file a value comes from.
struct HomebrewRowLabel: View {
    let title: Text
    var systemImage: String?
    var detail: Text?
    /// A path or a command, in a smaller monospaced line.
    var source: String?

    init(_ title: LocalizedStringKey, systemImage: String? = nil, detail: LocalizedStringKey? = nil, source: String? = nil) {
        self.title = Text(title)
        self.systemImage = systemImage
        self.detail = detail.map { Text($0) }
        self.source = source
    }

    /// A detail that is already localized or comes from brew.
    init(title: LocalizedStringKey, systemImage: String? = nil, detail: String) {
        self.title = Text(title)
        self.systemImage = systemImage
        self.detail = Text(verbatim: detail)
    }

    var body: some View {
        if let systemImage {
            Label {
                lines
            } icon: {
                // Every row's symbol takes the width of the same square, so the titles line up whatever the symbol.
                Image(systemName: "square").hidden().overlay { Image(systemName: systemImage).foregroundStyle(.secondary) }
            }
        } else {
            lines
        }
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            title.foregroundStyle(.primary)
            if let detail {
                detail.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let source {
                Text(verbatim: source).font(.caption.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(source)
            }
        }
        .multilineTextAlignment(.leading)
    }
}

extension HomebrewPackageKind {
    /// One package's kind ("Formül" alone is the count of formulae on the overview).
    var singularName: String {
        switch self {
        case .formula: String(localized: "Homebrew.kind.formula", defaultValue: "Formül")
        case .cask: String(localized: "Homebrew.kind.cask", defaultValue: "Cask")
        }
    }
}

/// Formula or cask, each in a colour of its own (neither is a state, so neither uses a status tone).
struct HomebrewKindBadge: View {
    let kind: HomebrewPackageKind

    /// Brown for formulae, after Homebrew's own; purple for casks. Both kept clear of the state badges (green, accent).
    static func tint(_ kind: HomebrewPackageKind) -> Color { kind == .formula ? .brown : .purple }

    var body: some View {
        PocketStatusBadge(Text(verbatim: kind.singularName), tint: Self.tint(kind))
            .fixedSize()
    }
}

/// Installed, or installed with a newer version waiting; nothing for a package that is not installed.
struct HomebrewStateBadge: View {
    let state: HomebrewDiscoverState

    var body: some View {
        switch state {
        case .notInstalled:
            EmptyView()
        case .installed:
            PocketStatusBadge(text: "Kurulu", systemImage: "checkmark", tone: .success).fixedSize()
        case .updateAvailable(let item):
            PocketStatusBadge(text: "Güncelleme var", systemImage: "arrow.up", tone: .accent)
                .fixedSize()
                .help(Text("\(item.installedVersions.joined(separator: ", ")) sürümünden \(item.latestVersion) sürümüne"))
        }
    }
}
