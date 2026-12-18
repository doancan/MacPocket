# 0025. Inserting text snippets

Status: Accepted

## Context

Text Snippets replaces a typed trigger (`;mail`) with its text in whatever app has the caret. That needs three
things macOS does not offer as one API: seeing what is typed system-wide, removing the trigger, and putting text at
the caret of another app. Each choice decides what can go wrong on someone's machine: typing that lags, a password
that is read, a clipboard that is lost, a message that is sent half-written.

## Decision

**Watching.** A listen-only `CGEventTap` appended at the tail of the session level, on its own thread
(`KeyEventTap`), for key-down and mouse-down events; at the tail it never sees a key another MacPocket tap swallows. A listen-only tap cannot delay or drop a key press, so a slow MacPocket never slows typing. The
match runs on the tap thread against `TextSnippetMatcher` (indexed by the trigger's last character), with a buffer
as long as the longest trigger. Only a match goes to the main thread. The tap exists only while the module runs,
expansion is switched on, at least one snippet can expand and Accessibility is granted; otherwise no event is seen.

The buffer holds the characters each key produced. After a dead key the event carries the base letter while the
field shows the composed one, so the reader follows dead-key state with the selected layout's `UCKeyTranslate`
data and uses the composed character (a dead key adds nothing; ⌫ right after it only cancels the accent); with no
key data (an input method) the dead key and the next key are boundaries. Clicks, arrow and navigation keys, Return, Tab, Escape, ⌥⌫, any ⌘ or ⌃ combination and switching apps
empty the buffer, so a trigger only expands when its characters were typed in one run at the caret; so does a tap
macOS switched off for a moment, since keys were missed. A key or click that arrives between a match and the
insertion has already reached the app after the trigger, so that expansion is abandoned rather than deleting the
wrong characters; this is checked after the clipboard is copied (the slow step) and before the first key is sent.
A window or field change inside one app is noticed through the click, Tab or shortcut that causes it.

**Matching rules.** Triggers are matched case-sensitively and by canonical equivalence (a decomposed `ş` equals the
precomposed one), never case-folded, because folding confuses the Turkish `I/ı` and `İ/i`. A trigger expands as
soon as its last character is typed. A trigger that appears inside another before its last character would always
expand first, so such pairs, and duplicates, are errors and neither expands until fixed. A trigger that ends another
(`il;` and `;mail;`) is allowed: the longest one ending the text wins.

**Where it never acts.** At the moment of acting, on the main thread: not while `IsSecureEventInputEnabled()` (a
password field or a terminal's secure keyboard entry turns it on, and then the tap sees nothing anyway); not when
the frontmost app's focused element has the subrole `AXSecureTextField` (read with a 0.1 s timeout set on that
app's element only; an app that does not answer is treated as not a password field, since Secure Input covers the
fields that enable it); not in password
managers (one list of bundle identifiers, `TextSnippetPolicy.passwordManagerBundleIDs`); not in apps the person
excludes for every snippet or for one; and not in MacPocket itself, including its panels (Command Bar, Clipboard)
that take keys while another app stays frontmost, whose page has its own try-it field that
expands in place with the pure matcher, without the tap, the clipboard or synthetic keys.

**Inserting.** The expansion is written to the clipboard first, so a failed write deletes nothing; then backspaces
for the trigger (one per character the buffer holds), then ⌘V, then left
arrows for `{cursor}` (at most 1,000). Paste is the main path: it inserts any length at once, and a line break
arrives as text, where typing it would be a Return key press that sends a chat message or submits a form. Typing
with `CGEvent` Unicode strings is the fallback, only for single-line text of up to 500 characters and only when the
clipboard cannot be kept whole.

**The clipboard.** Before pasting, every pasteboard item is copied with every type's data. When that is not possible
(more than 64 MiB, a type whose data is only promised and cannot be produced now, or a concealed item such as a
copied password, whose clearing by its source app a rewrite would defeat) the clipboard is left alone: the
text is typed if it can be, otherwise nothing is inserted and the trigger stays. The expansion is written marked
`org.nspasteboard.TransientType` and `org.nspasteboard.ConcealedType`, so clipboard histories, MacPocket's own
included, skip it. 0.6 s after ⌘V the copy is written back, marked transient as well (the content was recorded when
the person copied it), unless the clipboard's change count shows something else was copied meanwhile. A waiting
restore also runs before the next expansion and when the module stops or MacPocket quits; a restore that fails
shows a message instead of passing silently.

**Synthetic events.** Every event comes from a private-state event source with explicit flags, so a modifier the
person still holds (⌥ for a character on a Turkish layout) cannot turn ⌫ into delete-word or ⌘V into another
shortcut. ⌘V uses the key that types `v` on the selected layout. Every event carries `PocketSyntheticKey.marker`,
which MacPocket's other taps already let through and the snippet tap does not read as typing.

**Permission.** Accessibility only, the permission posting events needs anyway; the tap is created only when it is
trusted. The page asks for it when expansion is switched on. Onboarding lists it only when a module that uses it is
on, which includes Text Snippets turned on from the wizard's tools page.

## Consequences

- Typing never waits for MacPocket, and nothing typed outside a trigger is kept: at most the longest trigger's
  length, in memory, emptied constantly.
- An app that reads the pasteboard more than 0.6 s after ⌘V pastes the person's own clipboard instead; one that
  ignores the transient marker records the expansion. If MacPocket crashes inside the 0.6 s, the clipboard keeps
  the expansion and the copy is lost; it is never written to disk.
- Text typed through an input method (Japanese, Chinese) reaches the tap as raw keys, so triggers there are not
  reliable; dead-key composition is followed only on layouts that have key data.
- A focused field that is a password field but neither enables Secure Input nor reports `AXSecureTextField` is not
  recognised; password managers are excluded by bundle identifier for that reason.
- Snippets live in `text-snippets.json` in the support folder, written atomically, and have their own import and
  export; the settings export (preferences only) carries the switch and the tool-wide exclusions, not the snippets.
  A file that cannot be read is renamed aside, never overwritten; if it cannot be moved, or a newer version wrote it,
  the library stays read-only.
- The project asks for system state to be restored after a crash. The clipboard copy is deliberately kept only in
  memory: writing someone's clipboard to disk to survive a crash would be a privacy cost larger than the 0.6 s
  window it covers.
