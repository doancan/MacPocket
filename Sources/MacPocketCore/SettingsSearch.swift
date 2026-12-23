import Foundation

/// One setting the Settings search and the Command Bar can find. A settings page lists its own items next to its
/// rows, and each row takes its label from its item, so the text found is the text shown.
public struct SettingsSearchItem: Identifiable, Equatable, Sendable {
    /// Unique across all settings pages; also the row's scroll and highlight anchor.
    public let id: String
    public let section: String
    public let title: String
    /// Other words people search with (synonyms, the English name), never shown.
    public let keywords: String
    /// The modules whose rows these are; the item is not offered while all of them are off. Empty: always offered.
    public let owners: Set<PocketModule>
    /// The string table keys of a localizable title and section, to look their translation up.
    public let sourceKeys: [String]
    /// The source (Turkish) text of the title and section: searched, so Turkish finds them in an English app too.
    /// Not the keys, which can be internal names ("Settings.startupSection").
    private let sourceTexts: [String]

    public init(id: String, section: String, title: String, keywords: String = "", owners: Set<PocketModule> = []) {
        self.id = id
        self.section = section
        self.title = title
        self.keywords = keywords
        self.owners = owners
        sourceKeys = []
        sourceTexts = []
    }

    /// An item whose title and section are localizable strings: shown in the app's language, found by either. The
    /// unlabeled id keeps string literals on this initializer, so they are extracted for translation.
    public init(_ id: String, section: LocalizedStringResource, title: LocalizedStringResource, keywords: String = "",
                owners: Set<PocketModule> = []) {
        self.id = id
        self.section = String(localized: section)
        self.title = String(localized: title)
        self.keywords = keywords
        self.owners = owners
        sourceKeys = [title.key, section.key]
        sourceTexts = [title, section].map(Self.sourceText)
    }

    /// A table that does not exist has no translation to offer, which leaves the text written in the source.
    private static func sourceText(_ resource: LocalizedStringResource) -> String {
        String(localized: resource.defaultValue, table: "MacPocket.untranslated")
    }

    /// The Command Bar's entry for the item. `page` is the settings page's title; `translations` are the source
    /// keys in the other language (empty when they are not available), searched but never shown.
    public func searchEntry(page: String, translations: [String] = []) -> CommandSearchEntry {
        CommandSearchEntry(id: Self.entryPrefix + id, title: title, subtitle: Self.path(page: page, section: section),
                           keywords: ([keywords] + sourceTexts + translations).joined(separator: " "), kind: .setting)
    }

    /// Entry ids of settings start with this, so they never collide with tools that have the same name.
    public static let entryPrefix = "setting:"
    /// Between the page, section and setting in a result's path: "Genel › Başlangıç".
    public static let pathSeparator = " › "

    /// "Genel › Başlangıç"; just the page when the section is empty or repeats the page's name.
    public static func path(page: String, section: String) -> String {
        section.isEmpty || section == page ? page : page + pathSeparator + section
    }
}
