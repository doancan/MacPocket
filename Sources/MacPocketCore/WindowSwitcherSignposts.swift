import os

/// Instruments intervals for the window switcher: opening, choosing, the catalog scan and thumbnail captures.
/// An interval costs next to nothing unless a trace is recording. Metadata carries process ids and counts only,
/// never application names or window titles.
public enum WindowSwitcherSignposts {
    public static let signposter = OSSignposter(subsystem: "com.doancan.MacPocket", category: "WindowSwitcher")
}
