# 0029. Stats Bar icon slot and symbol size

Status: Accepted

## Context

Stats Bar items drew their symbol in two ways that did not match the menu bar around them:

- **Two icons on level styles.** A graph, gauge, bar, pie, ring or cores item drew the module's symbol next to its
  graphic when the icon part was on, so a Disk gauge showed a drive glyph and a capsule side by side.
- **Stretched symbols.** `drawSymbol` scaled every glyph to fill a square: 18 pt in Icon only, 16 pt beside a value.
  The same glyph therefore showed at two sizes ("Icon only" read as a bigger copy of "Value"), and wide glyphs came
  out small. Measured at 1x, the Keep Awake cup was 9 px tall beside a value and 11 px in Icon only, the battery
  6 and 7 px; macOS draws them 13 and 9 px tall in a status item.
- **Gaps that grew with the reserve.** A single-line value was right-aligned in the width kept for its longest form,
  so the spare room opened between the symbol and the text (18 px between a sun and "22°"; macOS leaves 5 px).

How macOS draws a status item was measured from AppKit itself: an `NSStatusItem` button given a symbol image with
no configuration, drawn off screen with `cacheDisplay(in:to:)`. It draws the symbol at the menu bar font's size
(`NSFont.menuBarFont(ofSize: 0)`, 13 pt) and regular weight, at the symbol's own size, and starts the title 4 pt
after the symbol's image (5 px between the inks of `sun.max.fill` and "22°" at 1x). Spacing between status items is
the system's own button padding; an item's image adds none.

## Decision

- **The graphic takes the icon's place.** `MenuBarModuleSettings.layout` draws no icon on a level style, whatever the
  parts or the style's inputs say. The stored choice is not rewritten: a 1.5.0 item that chose the icon part on a
  level style keeps its label and value choices, draws its graphic alone in the icon's place, and gets its icon back
  when it returns to the value style (an older version reading the file draws what it drew before). Stats Bar offers
  neither the icon switch nor a custom symbol on those styles (the symbol picker stays while "Yalnız simgeler" draws
  every item as its symbol). Two exceptions keep a symbol: the slashed Wi-Fi glyph
  of an offline network (a state, not decoration), and a level style with no level to draw (Keep Awake while off,
  Bluetooth with no accessory), which draws as the value style would so the item still says what it is.
- **One symbol style.** Every symbol an item draws comes from `SymbolStyle`: the icon at the menu bar font's size
  times the item's text size, regular weight; the badge before a value (VPN lock, charging bolt) at the label text's
  size, medium weight. A symbol is drawn at its own width and centered on the item's middle, and is only shrunk,
  never grown, when it would come within a point of the item's top or bottom. Icon only and the value style draw
  the same glyph; the grouped item's symbol and value styles use the same style. The symbol inside the grouped ring is
  part of that graphic and is sized to the ring's hole.
- **Parts sit next to each other.** A single-line value starts right after the part before it (or ends at a trailing
  icon), and the room kept for longer values goes to the item's far edge. A reading with no text draws no value
  slot. An item is exactly as wide as what it draws.
- **Spacing default.** The standard gap between parts stays 4 pt, which is the gap macOS leaves between a status
  item's symbol and its title once the symbol is measured by its own width; compact stays 2 pt. `density` keeps its
  stored values, so no setting is migrated: an item on Normal gets the system spacing, an item set to Sıkı keeps it.

## Consequences

- Items change width when their symbol changes width: weather conditions (15–20 pt), Bluetooth accessory kinds
  (a mouse 13 pt, a keyboard 20 pt), the offline Wi-Fi glyph (17 pt against 19 pt) and a custom symbol. These change rarely, unlike values, which keep a reserve.
  Battery levels (23 pt, with or without the bolt) and the Keep Awake pair (21 pt) keep one width. System metrics (CPU, GPU, memory, disk, network, power) keep
  their graphic before their first sample, so they don't change shape at launch.
- The contact sheets (`MACPOCKET_MENUBAR_GALLERY`) are no longer byte-identical to 1.5.0's; renderer tests check the
  symbol size against AppKit's natural size, Icon only against Value pixel for pixel, the symbol-to-value gap, and
  that no symbol leaves the item.
- This amends [ADR 0026](0026-menu-bar-item-parts.md): items without chosen parts render as before except for the
  icon beside a level graphic.
- The AI Usage value style keeps its own renderer (`AIUsageMenuBarImage`) and its own type sizes.
