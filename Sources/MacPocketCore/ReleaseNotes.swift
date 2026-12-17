import Foundation

/// The release notes bundled with the app (`<lang>.lproj/ReleaseNotes.json`), generated from CHANGELOG.md and
/// CHANGELOG.tr.md at build time by `scripts/site/build-changelog.py --release-notes`. Newest release first;
/// the Unreleased section is never included. Text is plain (no markdown).
public struct ReleaseNotes: Equatable, Sendable {
    /// The language release notes are shown in. Turkish is the one exception: whoever runs MacPocket in Turkish
    /// reads Turkish notes, everyone else (English and any language added later) reads English.
    public enum Language: String, Sendable {
        case english = "en", turkish = "tr"

        /// `appLanguage` is the app's localization, such as `Bundle.main.preferredLocalizations.first` ("tr",
        /// "tr-TR", "en", "de"); nil reads English.
        public init(appLanguage: String?) {
            let code = appLanguage.flatMap { Locale(identifier: $0).language.languageCode?.identifier }
            self = code == "tr" ? .turkish : .english
        }
    }

    /// The one schema this version reads; a different one means the file came from an incompatible build.
    public static let schema = 1

    public let releases: [Release]

    public struct Release: Equatable, Sendable, Identifiable {
        public let version: String
        /// `yyyy-MM-dd`, as written in the changelog heading.
        public let date: String
        public let sections: [Section]

        public var id: String { version }

        public init(version: String, date: String, sections: [Section]) {
            self.version = version
            self.date = date
            self.sections = sections
        }

        /// Only fixes: such a release gets no card of its own; the window opens for it only after the person
        /// restarted into it.
        public var isFixesOnly: Bool { sections.allSatisfy { $0.kind == .fixed } }

        public func items(_ kinds: Set<SectionKind>) -> [Item] {
            sections.filter { kinds.contains($0.kind) }.flatMap(\.items)
        }

        /// The calendar day of `date` in `calendar`'s time zone, so it is never shown as the day before.
        public func day(in calendar: Calendar = .current) -> Date? {
            let parts = date.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { return nil }
            return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        }
    }

    public struct Section: Equatable, Sendable {
        public let kind: SectionKind
        public let items: [Item]

        public init(kind: SectionKind, items: [Item]) {
            self.kind = kind
            self.items = items
        }
    }

    /// The changelog's subheadings, in the order the changelog lists them.
    public enum SectionKind: String, CaseIterable, Sendable {
        case features, improved, changed, fixed, removed, security
    }

    public struct Item: Equatable, Sendable, Hashable {
        /// The area in the file's language ("Başlangıç Öğeleri").
        public let area: String
        /// The English area label, the same in every language; deep links key on it.
        public let areaKey: String
        public let text: String

        public init(area: String, areaKey: String, text: String) {
            self.area = area
            self.areaKey = areaKey
            self.text = text
        }
    }

    public enum DecodingFailure: Error, Equatable {
        case unsupportedSchema(Int)
    }

    public init(releases: [Release]) {
        self.releases = releases
    }

    /// Decodes the generated file. Sections of a kind this version doesn't know are skipped, so a newer
    /// generator can add one without breaking older readers of the same schema.
    public init(data: Data) throws {
        let file = try JSONDecoder().decode(FileFormat.self, from: data)
        guard file.schema == Self.schema else { throw DecodingFailure.unsupportedSchema(file.schema) }
        releases = file.releases.map { release in
            Release(version: release.version, date: release.date, sections: release.sections.compactMap { section in
                SectionKind(rawValue: section.kind).map { Section(kind: $0, items: section.items.map(\.item)) }
            })
        }
    }

    /// The releases after `lastSeen` up to and including `current`, newest first. Without a `lastSeen` (it is
    /// not known which version came before) only `current` itself.
    public func releases(after lastSeen: String?, through current: String) -> [Release] {
        let upToCurrent = releases.filter { ReleaseVersion.compare($0.version, current) != .orderedDescending }
        let range = lastSeen.map { seen in upToCurrent.filter { ReleaseVersion.compare($0.version, seen) == .orderedDescending } }
            ?? upToCurrent.filter { ReleaseVersion.compare($0.version, current) == .orderedSame }
        return range.sorted { ReleaseVersion.compare($0.version, $1.version) == .orderedDescending }
    }

    private struct FileFormat: Decodable {
        let schema: Int
        let releases: [ReleaseFormat]
    }

    private struct ReleaseFormat: Decodable {
        let version: String
        let date: String
        let sections: [SectionFormat]
    }

    private struct SectionFormat: Decodable {
        let kind: String
        let items: [ItemFormat]
    }

    private struct ItemFormat: Decodable {
        let area: String
        let areaKey: String
        let text: String
        var item: Item { Item(area: area, areaKey: areaKey, text: text) }
    }
}

/// Dotted release versions ("1.3.10" after "1.3.9").
public enum ReleaseVersion {
    public static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        lhs.compare(rhs, options: .numeric)
    }
}

extension ReleaseNotes {
    /// One area's changes in a section, so the area is named once above its lines instead of before each.
    public struct AreaGroup: Equatable, Sendable, Identifiable {
        public let area: String
        public let areaKey: String
        public let texts: [String]

        public var id: String { areaKey }
    }

    /// `items` grouped by area, areas in the order they first appear and each area's lines in file order.
    public static func groupedByArea(_ items: [Item]) -> [AreaGroup] {
        var order: [String] = []
        var groups: [String: (area: String, texts: [String])] = [:]
        for item in items {
            if groups[item.areaKey] == nil {
                order.append(item.areaKey)
                groups[item.areaKey] = (item.area, [])
            }
            groups[item.areaKey]?.texts.append(item.text)
        }
        return order.compactMap { key in groups[key].map { AreaGroup(area: $0.area, areaKey: key, texts: $0.texts) } }
    }
}
