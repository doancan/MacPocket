import Foundation

// MARK: - Parts

/// Which text parts a menu bar item draws beside its style's graphic, chosen per item.
///
/// `MenuBarModuleSettings.parts` is nil until the user picks parts for the item; until then the item follows its
/// style exactly as before (`MenuBarModuleSettings.styleParts`), so stored settings render unchanged.
public struct MenuBarItemParts: Codable, Hashable, Sendable {
    public var icon: Bool
    public var label: Bool
    public var value: Bool

    public init(icon: Bool, label: Bool, value: Bool) {
        self.icon = icon
        self.label = label
        self.value = value
    }

    public var isEmpty: Bool { !icon && !label && !value }

    private enum CodingKeys: String, CodingKey { case icon, label, value }

    /// Missing fields read as off; an item with nothing left falls back to its icon (`normalized(for:)`).
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        icon = (try? container.decodeIfPresent(Bool.self, forKey: .icon)) ?? false
        label = (try? container.decodeIfPresent(Bool.self, forKey: .label)) ?? false
        value = (try? container.decodeIfPresent(Bool.self, forKey: .value)) ?? false
    }
}

/// Which side of the item the icon sits on.
public enum MenuBarIconPosition: String, Codable, Sendable, CaseIterable, Identifiable {
    case leading, trailing
    public var id: String { rawValue }
    public var title: String { self == .leading ? String(localized: "Başta") : String(localized: "Sonda") }
}

/// How tightly an item packs its parts. Compact halves the gaps and draws the value in narrow digits, so more
/// items fit in the menu bar.
public enum MenuBarDensity: String, Codable, Sendable, CaseIterable, Identifiable {
    case standard, compact
    public var id: String { rawValue }
    public var title: String { self == .standard ? String(localized: "Normal") : String(localized: "Sıkı") }
}

/// The unit network speeds are written in on the item: bytes (KB/s) or bits (Mb/s), as connection speeds are
/// advertised.
public enum MenuBarRateUnit: String, Codable, Sendable, CaseIterable, Identifiable {
    case bytes, bits
    public var id: String { rawValue }
    public var title: String { self == .bytes ? String(localized: "Bayt (KB/s)") : String(localized: "Bit (Mb/s)") }
}

/// When an item takes room in the menu bar.
public enum MenuBarItemVisibility: String, Codable, Sendable, CaseIterable, Identifiable {
    case always
    /// Only while the rate is above `MenuBarItemVisibility.activityFloor` (network or disk traffic).
    case whenActive
    /// Only while the value is past its warning threshold.
    case onAlert
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .always: String(localized: "Her zaman")
        case .whenActive: String(localized: "Yalnız etkinken")
        case .onAlert: String(localized: "Yalnız uyarıda")
        }
    }

    /// Bytes per second below which a link or disk counts as idle (64 KB/s), the same floor the mini graphs
    /// scale to so background chatter does not count as activity.
    public static let activityFloor: Double = 65_536

    /// How long an item stays after its reason to show has passed, so a brief dip doesn't make it blink.
    public static let hideDelay: TimeInterval = 10

    /// Whether `value` offers this choice: activity needs a rate, alerts need thresholds.
    public func applies(to value: MenuBarValue) -> Bool {
        switch self {
        case .always: true
        case .whenActive: value.isRate
        case .onAlert: value.thresholdUnit != nil
        }
    }
}

extension MenuBarValue {
    /// Transfer rates: network and disk traffic per second.
    public var isRate: Bool {
        switch self {
        case .networkUpDown, .networkCombined, .networkDownload, .networkUpload, .diskActivity, .diskReadWrite: true
        default: false
        }
    }

    /// Network speeds, which can be written in bits.
    public var isNetworkRate: Bool { isRate && self != .diskActivity && self != .diskReadWrite }
}

// MARK: - Layout decision

/// What one item draws, decided from its settings and the reading; the renderer only places these parts.
public struct MenuBarItemLayout: Equatable, Sendable {
    public enum LabelPlacement: Equatable, Sendable { case stacked, beside }

    /// The style draws only the symbol (`MenuBarDisplayStyle.icon`).
    public var symbolOnly: Bool
    public var icon: Bool
    public var label: LabelPlacement?
    public var value: Bool
    /// The style's level graphic (graph, gauge, bar, pie, ring, cores).
    public var graphic: Bool
    public var iconPosition: MenuBarIconPosition
    /// Icon and label take the item's color: nothing else on the item could show an alarm or accent.
    public var tintsMarks: Bool

    public init(symbolOnly: Bool = false, icon: Bool, label: LabelPlacement?, value: Bool, graphic: Bool,
                iconPosition: MenuBarIconPosition = .leading, tintsMarks: Bool = false) {
        self.symbolOnly = symbolOnly
        self.icon = icon
        self.label = label
        self.value = value
        self.graphic = graphic
        self.iconPosition = iconPosition
        self.tintsMarks = tintsMarks
    }
}

extension MenuBarModuleSettings {
    /// Longest custom label, in characters as people count them.
    public static let maximumLabelLength = 6

    /// The parts the style shows when the user has not chosen any (how every item drew before per-item parts).
    public var styleParts: MenuBarItemParts {
        switch style {
        case .icon: MenuBarItemParts(icon: true, label: false, value: false)
        case .value: MenuBarItemParts(icon: showIcon, label: showLabel, value: true)
        case .graph, .gauge, .bar, .pie, .ring, .cores: MenuBarItemParts(icon: showIcon, label: showLabel, value: showValue)
        }
    }

    /// The parts the item shows: the user's choice, or what its style shows.
    public var effectiveParts: MenuBarItemParts { parts ?? styleParts }

    /// Whether the item follows its style's parts (no choice of its own).
    public var followsStyleParts: Bool { parts == nil }

    /// Bindable switches for the three parts. Setting one fixes the item's parts; the last part of an item
    /// without a graphic can't be switched off, so the item never draws nothing.
    public var iconShown: Bool {
        get { effectiveParts.icon }
        set { setPart(\.icon, newValue) }
    }

    public var labelShown: Bool {
        get { effectiveParts.label }
        set { setPart(\.label, newValue) }
    }

    public var valueShown: Bool {
        get { effectiveParts.value }
        set { setPart(\.value, newValue) }
    }

    /// The symbol style draws only its symbol and takes no parts; there a switch sets only the style's own input,
    /// for when the item changes style again.
    private mutating func setPart(_ key: WritableKeyPath<MenuBarItemParts, Bool>, _ isOn: Bool) {
        guard style != .icon else {
            switch key {
            case \.icon: showIcon = isOn
            case \.label: showLabel = isOn
            default: showValue = isOn
            }
            return
        }
        var next = effectiveParts
        next[keyPath: key] = isOn
        guard !next.isEmpty || style.drawsLevel else { return }
        parts = next
    }

    /// Back to what the style shows.
    public mutating func followStyleParts() { parts = nil }

    /// The label the item draws: the user's own text, or the module's short label for the shown value.
    public func label(for module: MenuBarModule) -> String {
        customLabel.isEmpty ? module.shortLabel(for: value) : customLabel
    }

    /// What the item draws for a reading of `lineCount` lines; `offline` keeps the slashed Wi-Fi glyph even when the
    /// icon is hidden. A reading with no text (`valueIsEmpty`, Keep Awake while off) draws no value, so a label
    /// stands beside the icon instead of over an empty line, and an item left with nothing shows its icon. A reading
    /// with no level (`levelIsMissing`: Keep Awake while off, no accessory) has nothing for the graphic to show, so
    /// the item draws as the value style would, with its icon back in the graphic's place.
    ///
    /// A level style's graphic is the item's icon (ADR 0029): it takes the symbol's place, so the icon part counts
    /// only in the value style. The stored choice is left as it is and comes back with the value style.
    public func layout(lineCount: Int, offline: Bool = false, valueIsEmpty: Bool = false,
                       levelIsMissing: Bool = false) -> MenuBarItemLayout {
        if style == .icon {
            return MenuBarItemLayout(symbolOnly: true, icon: true, label: nil, value: false, graphic: false)
        }
        var parts = effectiveParts
        if valueIsEmpty { parts.value = false }
        let twoLines = lineCount > 1
        let stacks = labelPosition != .beside && parts.label && parts.value && !twoLines
        let graphic = style.drawsLevel && !levelIsMissing
        let nothing = parts.isEmpty && !graphic
        return MenuBarItemLayout(
            icon: (parts.icon && !graphic) || offline || nothing,
            label: parts.label ? (stacks ? .stacked : .beside) : nil,
            value: parts.value,
            graphic: graphic,
            iconPosition: iconPosition,
            tintsMarks: self.parts != nil && !parts.value && !graphic)
    }

    /// A label as typed, cleaned for the menu bar: one line, no control characters, at most
    /// `maximumLabelLength` characters.
    public static func sanitizedLabel(_ text: String) -> String {
        let oneLine = String(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) }
            .map(Character.init))
        let trimmed = oneLine.trimmingCharacters(in: .whitespaces)
        return String(trimmed.prefix(maximumLabelLength)).trimmingCharacters(in: .whitespaces)
    }

    /// Keeps the per-item presentation within what the module and value offer.
    func normalizedPresentation() -> Self {
        var copy = self
        let symbol = customSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.customSymbol = MenuBarPreferences.isValidSymbolName(symbol) ? symbol : ""
        copy.customLabel = Self.sanitizedLabel(customLabel)
        if !visibility.applies(to: value) { copy.visibility = .always }
        if let parts, parts.isEmpty, !style.drawsLevel { copy.parts = MenuBarItemParts(icon: true, label: false, value: false) }
        return copy
    }

    /// Whether the item should be in the menu bar for `reading` under its visibility rule (before the hide delay).
    public func wantsToShow(_ reading: MenuBarReading) -> Bool {
        switch visibility {
        case .always:
            return true
        case .whenActive:
            return (reading.magnitude ?? 0) >= MenuBarItemVisibility.activityFloor
        case .onAlert:
            return MenuBarThresholds.alertLevel(reading, settings: self) >= .warning
        }
    }
}

extension MenuBarThresholds {
    /// The level of a reading under the module's thresholds whether or not the item is colored by them.
    public static func alertLevel(_ reading: MenuBarReading, settings: MenuBarModuleSettings) -> MenuBarLevel {
        var colored = settings
        colored.colorMode = .thresholds
        return level(reading, settings: colored)
    }
}

// MARK: - Hiding

/// Which items are in the menu bar right now under their visibility rules. An item shows at once when it has a
/// reason to, and leaves only after `MenuBarItemVisibility.hideDelay` without one, so it doesn't blink.
public struct MenuBarAutoHide: Sendable {
    private var lastWanted: [MenuBarModule: Date] = [:]

    public init() {}

    /// The modules to show among `candidates` (in menu bar order). `wants` says whether a module has a reason
    /// to show now; `pinned` modules (an open panel's) always show. With no grouped item to fall back on, the
    /// first item stays so MacPocket remains reachable.
    public mutating func visible(_ candidates: [MenuBarModule], wants: (MenuBarModule) -> Bool,
                                 pinned: Set<MenuBarModule> = [], hasGroupedItem: Bool, now: Date) -> Set<MenuBarModule> {
        var shown = Set<MenuBarModule>()
        for module in candidates {
            if wants(module) { lastWanted[module] = now }
            let recent = lastWanted[module].map { now.timeIntervalSince($0) < MenuBarItemVisibility.hideDelay } ?? false
            if recent || pinned.contains(module) { shown.insert(module) }
        }
        lastWanted = lastWanted.filter { candidates.contains($0.key) }
        if shown.isEmpty, !hasGroupedItem, let first = candidates.first { shown.insert(first) }
        return shown
    }
}

// MARK: - Apply to all

extension MenuBarPreferences {
    /// Gives every other module the look of `source`: style, parts, positions, size, density, graph and color.
    /// What a module shows (value, volume, device, thresholds, custom symbol and label) stays its own, and an
    /// option a module can't take is left as it was.
    public mutating func applyPresentation(of source: MenuBarModule) {
        let look = settings(for: source)
        for module in MenuBarModule.allCases where module != source {
            var target = settings(for: module)
            if module.styleOptions.contains(look.style) { target.style = look.style }
            target.parts = look.parts
            target.showIcon = look.showIcon
            target.showLabel = look.showLabel
            target.showValue = look.showValue
            target.iconPosition = look.iconPosition
            target.labelPosition = look.labelPosition
            target.textAlignment = look.textAlignment
            target.textSize = look.textSize
            target.density = look.density
            target.graphKind = look.graphKind
            target.graphWidth = look.graphWidth
            target.accent = look.accent
            if target.value.thresholdUnit != nil { target.colorMode = look.colorMode }
            modules[module] = target.normalized(for: module)
        }
    }
}
