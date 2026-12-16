# 0026. Menu bar item parts

Status: Accepted

## Context

A Stats Bar item draws up to four things: its symbol, a short label (CPU, DİSK), the value and the style's graphic
(graph, gauge, bar, pie, ring, cores). Each item stored `showIcon`, `showLabel` and `showValue`, but the style
decided how far they counted: the value style always drew the value, whatever `showValue` held, and the symbol style
drew only the symbol. An item could therefore not show only its label, or its icon and label without the value.

Stored settings can hold `showValue: false` on the value style (a gauge user who hid the value and later switched to
the value style, or the old "gauge only" option carried over by the first migration). Honoring the switch from now
on would take the value away from those items without anyone asking.

## Decision

- **An optional set of parts per item.** `MenuBarModuleSettings.parts` (icon, label, value) is nil until the user
  switches a part of that item. Nil means the item follows its style exactly as before (`styleParts`); a set means
  the switches count in every style that draws text. The symbol style stays a symbol whatever the parts. Choosing a
  part copies what is drawn now and changes one switch; the old three fields are left as they were, so "Stile Göre"
  (parts back to nil) returns to exactly what the style drew, and an older version reading the file draws that too.
  In the symbol style a switch (from Stats Bar › Tüm öğeler) sets only the old field.
- **One pure decision.** `MenuBarModuleSettings.layout(lineCount:offline:)` in Core decides what is drawn (icon,
  label beside or stacked, value, graphic, icon edge, whether icon and label take the item's color); the renderer
  only places it. A test compares it with the old renderer's rules for every style and switch combination.
- **Never empty.** The last part of an item without a graphic can't be switched off, and stored empty parts on such
  an item read as the icon.
- **Own symbol and label.** `customSymbol` replaces the module's symbol, including its state symbols (battery level,
  weather, accessory kind); only the slashed Wi-Fi glyph of an offline network still wins. Core accepts only names
  shaped like SF Symbols; the renderer draws the module's symbol when this macOS lacks the name. `customLabel` is at
  most six characters, one line, kept as typed (no forced upper case, which would turn "i" into the wrong capital in
  Turkish).
- **Visibility rules hide the status item, they don't remove it.** An item shown only while active or on an alert
  sets `NSStatusItem.isVisible`, so the other items, their order and an open panel are untouched (removing items
  rebuilds them all). An item shows at once and leaves after 10 s without a reason; the item whose panel is open
  stays; in the separate layout one item always stays so MacPocket can be reached.
- **Everything is per item, inside the module's stored JSON.** Export, import and reset carry it without new keys;
  decoding falls back to the defaults for missing or unknown values.

## Consequences

- Existing items render exactly as before until their parts are changed, except that a level style no longer draws
  the icon beside its graphic ([ADR 0029](0029-stats-bar-icon-slot-and-symbol-size.md)).
- `showIcon`, `showLabel` and `showValue` remain as the style's inputs; the parts are the truth once set. An older
  version ignores the parts and draws what the style drew.
- A custom symbol hides state the module's own symbol carried (battery level, weather). Keep Awake keeps its own
  symbol pair and offers no custom symbol.
- Hidden items keep their place. macOS remembers an item's visibility under its position name, and unnamed items
  get names in the order they are created ("Item-N"), so a name can pass to another item after a relaunch or a
  layout change. Every unnamed status item MacPocket creates (the Stats Bar's, the muted microphone, System Data)
  is therefore made visible when it is created, and a Stats Bar item is made visible again before it is removed.
