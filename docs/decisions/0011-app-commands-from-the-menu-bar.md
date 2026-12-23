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
   default shortcut or menu, or a dump of the app's menu bar (app and version, see "Titles checked against menu
   dumps" below). The table holds Visual Studio Code (and its Insiders build): ⌘B, ⌥⌘B, ⌥⌘← and ⌥⌘→; Finder's
   right sidebar as a menu preset, its View > Show Preview / Hide Preview, because Finder has no inspector panel;
   Claude's right sidebar, View > Show Side Panel; and the ChatGPT app's (Codex) tabs, View > Previous Tab / Next
   Tab. New entries are menu presets: a dump's shortcut character is the one on the person's keyboard layout, not
   a key code. Finder's other commands and Xcode use the standard titles, and a menu item beats a key the person
   may have changed.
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

The item found is remembered per process and command, checked again (still enabled, still a primary item with a
known title) before it is pressed, and forgotten when the app quits. Finding nothing is remembered too, for 10
seconds per process and command, so repeated presses in an app without the item go straight to the key instead of
walking every menu; only a walk in which every read answered counts, so a timeout never hides an item. A press that
reports a stale element resolves once more; a press that times out is never retried and never followed by a key,
because the app may already have acted. A key chosen for a command (preset or fallback) is posted only if the app
the action was aimed at is still frontmost; otherwise it would act on another app. MacPocket never reads its own
menus this way.

All Accessibility work and every synthetic key run on one serial background queue, never on the main thread, so
keys keep the order they were pressed in. A request identical to the last waiting one is counted into it instead of
queued again, so the steps of a rotation gesture run; at most 12 repeats per waiting request and eight distinct
waiting requests are kept, and further ones are dropped, so nothing piles up behind a slow app.

**Typing guard.** Only a key that types a character, a letter, digit, punctuation key or Space (with or without
⇧), is at risk; with ⌘, ⌃ or ⌥ it is a command, and ↩, ⌫, ⇥, the arrows, the F-keys and Esc always pass. Such a
key is not posted while secure input is on (a password field anywhere), nor when the focused element (the focused
application from the system-wide element, then its focused element with the same 0.25 s timeout) is a text field,
text area, combo box, search field or editable web content. When focus cannot be read the key is posted: the guard
only prevents typing.

**Preview.** The Trackpad page shows, beside a profile's tab and sidebar rows, what the command would run in that
app while it is open: the menu item's path, the key, or that nothing was found. It is the same resolution without the
press, on its own background queue so a slow app never delays a real command, with no access to the performer's
caches. "Not found" is said only after every read answered. Answers are kept per process for 30 seconds (a title
changes as a sidebar shows and hides) and asked only while a profile is shown.

### Titles checked against menu dumps

Menu bars read once (titles, enabled state and shortcuts, nothing pressed) on macOS 27.2, every app's menus in
English; the minimal fixtures in `Tests/MacPocketAppTests/Fixtures/AppMenus` keep only the menus that matter, without
window lists, open tabs or document names. A dump shows one moment, so the other title of a Show/Hide pair is
inferred, not seen.

| App (version) | Confirmed | Resolution |
|---|---|---|
| Safari 27.2 | View > Show Sidebar; Window > Show Previous Tab / Show Next Tab | generic; no right sidebar |
| Xcode 27.2 | View > Navigators > Show Navigator; View > Inspectors > Show Inspector (singular); Navigate > Show Previous Tab / Show Next Tab | generic |
| Finder 27.2 | View > Show Sidebar, View > Show Preview; Window > Show Previous Tab / Show Next Tab; File > Show Inspector (a window, kept out by the preset) | generic, preview preset |
| Google Chrome 158.0.8127.108 | Tab > Select Previous Tab / Select Next Tab | generic; no side panel or sidebar item |
| iTerm2 3.7.9 | Window > Tab > Select Tab > Select Previous Tab / Select Next Tab, the deepest level the walk reaches | generic; no sidebar |
| Code 1.147.0 | View > Appearance > Primary Side Bar ⌘B / Secondary Side Bar ⌥⌘B; Go > Switch Editor > Previous Editor ⌥⌘← / Next Editor ⌥⌘→ | key preset unchanged |
| Claude 18.35363.2 | View > Hide Sidebar; View > Show Side Panel | generic left, menu preset right ("Hide Side Panel" inferred) |
| ChatGPT 26.1201.41126 (Codex) | View > Toggle Sidebar; View > Previous Tab / Next Tab | generic "Toggle Sidebar", menu preset for tabs |
| Codeyard 0.13.2 | View > Toggle Sidebar (View > Toggle Panel is the bottom panel) | generic left; no right sidebar or tab item |
| Gemini 1.153.4.1690 | View > Toggle Sidebar | generic left; no right sidebar or tab item |
| Antigravity 2.38.0 | no sidebar, panel or tab item in its menus | ⌃⇥ for tabs only; no preset without a source |
| Android Studio 2026.2 | only the app menu was readable | ⌃⇥ for tabs only |

"Toggle Sidebar" joined the generic titles because three apps use it for the same thing. Not confirmed by any dump:
the Turkish titles (no app was read in Turkish), "Show Inspectors" / "Hide Inspectors" (Xcode 27.2 says "Show
Inspector"), and the counterparts no dump showed (Hide Navigator, Hide Inspector, Hide Preview, Hide Side Panel). A live read-only check of Safari's View menu
and Finder's File menu on macOS 27.2 showed every item, ordinary or ⌥ variant, carrying `AXMenuItemPrimaryUIElement`
that points at the item itself. Only a reference to another item now counts as an alternate, so ordinary items are
found again; on macOS 27.2 the attribute cannot tell a ⌥ variant apart, and Finder's preset keeps "Show Inspector"
out.

## Consequences

- Most apps work without a table entry, in any system language whose titles the catalog lists (English and
  Turkish), and follow the person's own shortcut for the item.
- The first command in an app with large menus (Xcode) costs one walk; later ones cost two reads.
- Without the Accessibility permission the menus cannot be read; tabs still work through ⌃⇥, sidebars do nothing.
- An app with custom titles needs either a catalog title or a preset; presets stay few and sourced, because a wrong
  key beats a correct menu item.

## Back and forward (2026-12)

Back and forward joined the commands. They used to post ⌘[ and ⌘], which is not universal: VS Code's Go › Back is
⌃-, and the Codex dump on a Turkish layout shows Back as ⌘Ğ. They now resolve like the other commands, with two
differences:

- Their titles ("Back", "Forward", "Geri", "İleri" and the "Go …" forms) are common words, so they count only in the
  navigation menus (History, Go, Navigate, View and their Turkish names). Mail's Message › Forward never matches.
- With no menu item, a mouse button falls back to the mouse's own back or forward button (Core Graphics buttons 3
  and 4), posted at the pointer and marked as MacPocket's, which apps that support mouse navigation understand.
- A trackpad gesture has no such button to stand in for and falls back to ⌘[ and ⌘], as before. Titles are known only
  in English and Turkish, so in a German Safari (Verlauf › Zurück) the keys are what makes the gesture work.
- A menu item that is there but disabled means there is nowhere to go: neither fallback is sent.
