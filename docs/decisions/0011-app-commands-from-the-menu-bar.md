# 0011. App commands from the menu bar

Status: Accepted

## Context

Mouse buttons (and, later, trackpad gestures) can be assigned actions that mean something different in every app:
the previous or next tab, and the left or right sidebar. No single shortcut does this everywhere. ⌃⇥ moves between
tabs in most apps but opens a recently-used picker in Visual Studio Code; ⌃⌘S toggles Finder's sidebar, ⌘0 Xcode's
navigator, ⌘B Visual Studio Code's side bar, and many apps have no shortcut at all. People also rebind shortcuts, and
an app's key changes between versions.

What apps do share is the menu bar. AppKit gives windows with native tabs "Show Previous Tab" / "Show Next Tab",
split view controllers "Show Sidebar" / "Hide Sidebar" and "Show Inspector" / "Hide Inspector", Chromium
"Select Next Tab", and these titles are translated with the system (Turkish "Kenar Çubuğunu Göster"). A menu item
also knows whether it is enabled and follows whatever key the person assigned to it.

## Decision

An app command is resolved against the frontmost app at the moment it fires, in this order:

1. **A preset**, only for an app whose menus carry no recognisable title. Each preset cites the vendor's published
   default shortcut or menu. The first table holds Visual Studio Code (and its Insiders build): ⌘B, ⌥⌘B, ⌥⌘← and
   ⌥⌘→; and Finder's right sidebar as a menu preset, its View > Show Preview / Hide Preview, because Finder has no
   inspector panel. Finder's other commands and Xcode use the standard titles, and a menu item beats a key the
   person may have changed.
2. **An enabled menu item with a known title**, found through Accessibility: menu bar, its menus and up to two
   nested submenus (Xcode's View > Navigators), the Apple menu skipped, at most 2 500 elements and 300 children per
   menu, every read with a 0.25 s timeout, the walk abandoned after three failed reads. Titles match exactly after
   folding case and diacritics with a fixed locale and dropping a trailing "…", so "Show Sidebar Items" never counts
   as "Show Sidebar". Alternate items (the variant shown while ⌥ is held, which carries
   `AXMenuItemPrimaryUIElement`) never match: Finder's "Show Inspector" behind "Get Info" is a window, not a
   sidebar. A disabled item does not stop resolution: AppKit adds a disabled "Show Next Tab" to windows
   without native tabs while the app's own tabs may still answer ⌃⇥.
3. **The shared key**: ⌃⇥ / ⌃⇧⇥ for tabs. Sidebars have none.
4. Otherwise nothing happens.

The item found is remembered per process and command, checked again (still enabled, still a known title) before it
is pressed, and forgotten when the app quits. Finding nothing is remembered too, for 10 seconds per process and
command, so repeated presses in an app without the item go straight to the key instead of walking every menu. A press that reports a stale element resolves once more; a press that
times out is never retried and never followed by a key, because the app may already have acted. All Accessibility
work runs on one serial background queue, never on the main thread. A request identical to the last waiting one is
counted into it instead of queued again, so every step of a rotation gesture runs; at most eight distinct requests
wait, and further ones are dropped, so nothing piles up behind a slow app. MacPocket never reads its own menus this
way.

**Typing guard.** A synthetic key without ⌘, ⌃ or ⌥ would be typed into a text field. Before such a key is posted,
the focused element is read (the focused application from the system-wide element, then its focused element with
the same 0.25 s timeout); in a text field, text area, combo box, search field or editable web content the key is
not posted. When focus cannot be read the key is posted: the guard only prevents typing.

## Consequences

- Most apps work without a table entry, in any system language whose titles the catalog lists (English and
  Turkish), and follow the person's own shortcut for the item.
- The first command in an app with large menus (Xcode) costs one walk; later ones cost two reads.
- Without the Accessibility permission the menus cannot be read; tabs still work through ⌃⇥, sidebars do nothing.
- An app with custom titles needs either a catalog title or a preset; presets stay few and sourced, because a wrong
  key beats a correct menu item.
