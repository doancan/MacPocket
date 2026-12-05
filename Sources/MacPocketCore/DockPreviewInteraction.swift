import Foundation

/// The windows a Dock preview lists for one application, in the order the settings ask for.
public struct DockPreviewProjection: Equatable, Sendable {
    public let windows: [SwitchableWindow]
    /// Minimized windows left out because the settings hide them; lets the panel say why it is empty.
    public let hiddenMinimized: Int

    public init(_ catalog: [SwitchableWindow], settings: DockPreviewSettings) {
        let all = WindowFiltering.apply(catalog, includeWindowless: false, order: settings.windowOrder == .title ? .title : .recent,
                                        currentSpaceOnly: settings.currentSpaceOnly)
        let ordered = settings.windowOrder == .creation ? Self.byOpening(all) : all
        windows = settings.showMinimized ? ordered : ordered.filter { !$0.minimized }
        hiddenMinimized = ordered.count - windows.count
    }

    /// WindowServer hands out window numbers in increasing order, so a lower number was opened earlier. Windows
    /// without a number keep their place after the numbered ones.
    private static func byOpening(_ windows: [SwitchableWindow]) -> [SwitchableWindow] {
        windows.enumerated().sorted { a, b in
            switch (a.element.windowID, b.element.windowID) {
            case let (left?, right?) where left != right: left < right
            case (.some, nil): true
            case (nil, .some): false
            default: a.offset < b.offset
            }
        }.map(\.element)
    }
}

public enum DockPreviewSelection {
    /// Keeps the selected window; when it disappeared, selects the window that followed it (or preceded it when it
    /// was last), so closing with the keyboard walks through the list instead of jumping back to the top.
    public static func retained(_ selected: String?, previous: [String], current: [String]) -> String? {
        guard let selected, !current.contains(selected) else { return selected ?? current.first }
        guard let index = previous.firstIndex(of: selected) else { return current.first }
        let surviving = Set(current)
        return previous[(index + 1)...].first(where: surviving.contains)
            ?? previous[..<index].last(where: surviving.contains)
            ?? current.first
    }
}

/// One key press as the panel sees it. `characters` ignores modifiers.
public struct DockPreviewKey: Equatable, Sendable {
    public let keyCode: UInt16
    public let characters: String
    public let command: Bool
    public let control: Bool
    public let option: Bool
    public let shift: Bool
    public let isRepeat: Bool
    public init(keyCode: UInt16, characters: String, command: Bool, control: Bool, option: Bool, shift: Bool, isRepeat: Bool) {
        self.keyCode = keyCode
        self.characters = characters
        self.command = command
        self.control = control
        self.option = option
        self.shift = shift
        self.isRepeat = isRepeat
    }
}

public enum DockPreviewCommand: Equatable, Sendable {
    case dismiss, move(Int), activateSelected, activate(index: Int), closeSelected, toggleMinimizeSelected
}

public enum DockPreviewKeyMap {
    private enum Code {
        static let escape: UInt16 = 53, returnKey: UInt16 = 36, enter: UInt16 = 76
        static let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126
        /// Top-row 1–9 and keypad 1–9. Digits match by key code: AZERTY types them only with Shift.
        static let digits: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8,
                                            83: 0, 84: 1, 85: 2, 86: 3, 87: 4, 88: 5, 89: 6, 91: 7, 92: 8]
    }

    /// Closing and minimizing ignore key repeat, so a held ⌘W closes one window, not one after another.
    public static func command(for key: DockPreviewKey, windowCount: Int, columns: Int) -> DockPreviewCommand? {
        if key.keyCode == Code.escape { return .dismiss }
        guard windowCount > 0, !key.control, !key.option else { return nil }
        let letter = key.characters.lowercased()
        if key.command {
            return letter == "w" && !key.shift && !key.isRepeat ? .closeSelected : nil
        }
        switch key.keyCode {
        case Code.left: return .move(-1)
        case Code.right: return .move(1)
        case Code.down: return .move(max(1, columns))
        case Code.up: return .move(-max(1, columns))
        case Code.returnKey, Code.enter: return key.isRepeat ? nil : .activateSelected
        default: break
        }
        if let index = Code.digits[key.keyCode] {
            return !key.isRepeat && index < windowCount ? .activate(index: index) : nil
        }
        if letter == "m", !key.shift, !key.isRepeat { return .toggleMinimizeSelected }
        return nil
    }
}

/// A middle click closes a card only when the button went down and came up on the same card.
public struct DockPreviewMiddleClick: Equatable, Sendable {
    public static let middleButton = 2
    private var pressed: String?
    public init() {}

    public mutating func press(button: Int, card: String?) {
        pressed = button == Self.middleButton ? card : nil
    }

    public mutating func release(button: Int, card: String?) -> String? {
        defer { pressed = nil }
        guard button == Self.middleButton, let pressed, pressed == card else { return nil }
        return pressed
    }

    public mutating func cancel() { pressed = nil }
}

/// What a hover over a Dock icon should do, given the preview on screen.
public struct DockHoverPolicy: Equatable, Sendable {
    public enum Decision: Equatable, Sendable {
        /// Do nothing and drop a pending open.
        case ignore
        /// The open preview already shows this application.
        case keep
        /// Another application's preview is open: replace it without the open delay.
        case switchNow
        /// Nothing is open: open after the hover delay.
        case schedule
    }

    /// An icon whose preview was just dismissed (a click, Escape, a chosen window) stays closed until the pointer
    /// leaves it; otherwise the next pointer move on the clicked icon reopened the preview.
    private var suppressed: URL?
    public init() {}

    public mutating func decide(hovered: URL?, shown: URL?) -> Decision {
        guard let hovered else { suppressed = nil; return .ignore }
        if hovered == suppressed { return .ignore }
        suppressed = nil
        guard let shown else { return .schedule }
        return shown == hovered ? .keep : .switchNow
    }

    public mutating func dismissed(_ application: URL?) { suppressed = application }
}
