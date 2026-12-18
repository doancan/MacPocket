# 0023. Scroll direction per device

Status: Accepted

## Context

macOS has one scroll direction setting, `com.apple.swipescrolldirection` in the global domain ("natural
scrolling"), and applies it to every pointing device at once. People who use a trackpad and a mouse often want
natural scrolling on the trackpad and the classic direction on the mouse, or the other way round. MacPocket already
reversed a mouse wheel's vertical scrolling ("Dikey kaydırmayı ters çevir"), but only behind the wheel settings'
main switch, only relative to macOS's setting and never for Magic Mouse, whose scrolling is continuous like a
trackpad's.

Three things have to be settled: how the direction is applied, how a trackpad is told apart from a mouse, and what
an event must look like after the change so every app scrolls the same way.

**Applying the setting live is not possible with public API** (researched, not tried here). Writing the global default changes nothing until the
next login; the call that makes the input system pick it up at once is private. Changing a global setting would
also outlive MacPocket after a crash. So the setting is left as it is, and each event is turned around in a session
event tap when its device's choice differs from the direction macOS gave it.

**Telling the devices apart.** A notched wheel sends non-continuous events: always a mouse. A trackpad and a Magic
Mouse both send continuous events with the same phases and momentum, and no public event field names the device.
Counting fingers from gesture events (two or more on a trackpad, one on Magic Mouse) only guesses: it needs timing
windows between the touch and the scroll, a second tap, and still has to guess when the gesture events arrive late
or not at all. The HID event behind every hardware session event names the registry ID of the HID service that sent
it, and MacPocket already lists those services as trackpads or mice (`PointerHID`, which counts Magic Mouse as a
mouse because it declares mouse acceleration). Reading the sender needs two functions that are exported but not in
the SDK headers: `CGEventCopyIOHIDEvent` and `IOHIDEventGetSenderID`.

**What apps read** (researched, not measured in each app). AppKit's `NSEvent` builds `deltaY` from the fixed-point delta, `scrollingDeltaY` from the point
delta (line delta for a wheel) and `isDirectionInvertedFromDevice` from session event field 137, which has no name
in `CGEventTypes.h`; this was found by toggling each field of a constructed, never posted event and reading it back
through `NSEvent`. Finder, Xcode and other AppKit apps read those through `NSScrollView`, which builds rubber-banding
and momentum from the phases of the whole sequence. WebKit (Safari, Mail, web views) also reads the scroll values of
the HID event itself, to scroll and to continue a page's glide; changing only the session fields leaves it scrolling
the old way.

## Decision

- **Two independent choices, Trackpad and Fare, each "macOS’e uy", "Doğal" or "Standart"**, stored as
  `trackpadDirection` and `mouseDirection` in `MouseScrollSettings` (nil follows macOS, the default). One card shows
  them at the top of Fare › Kaydırma and on the Trackpad page; both edit the same setting of the Fare Kaydırma ve
  İmleç module. The choices work without the wheel settings' switch. The event tap runs only while the module runs,
  Accessibility is granted, and a direction is chosen or the wheel settings are on.
- **Per-event reversal relative to the event itself.** The tap reads field 137 of each event: the direction macOS
  gave it. It turns the event around only when the device's choice differs, so a change of macOS's setting takes
  effect with the next gesture without MacPocket having to notice it. The page reads the global default only to say
  what macOS's setting is, again when the setting's change notification arrives and when MacPocket comes forward.
- **Classification** (`ScrollDirectionPolicy.device`): a non-continuous event is a mouse, also when software that
  shares or forwards a mouse posts it, as the old wheel reversal treated every notch but MacPocket's own. A
  continuous event is a trackpad or a mouse as its HID sender is listed in `PointerHID`; an unknown sender, or a
  system where the sender cannot be read, leaves the event untouched. A continuous event with no HID event behind it
  was posted by an app and is never changed. The sender table is kept by the main actor from `PointerDeviceMonitor`, so the tap never queries IOKit.
- **One decision per gesture** (`ScrollGestureLatch`). The first event of a touch (may-begin or began) decides; the
  decision holds through the touch and its momentum to the momentum's end, whatever changes in between (settings, the
  frontmost app, macOS's setting). Events of a gesture already under way when the tap starts are decided once. Phase
  fields are never touched. Events without phases (a wheel) are decided one by one and do not disturb a gesture.
- **What is turned around:** line, fixed-point and point deltas of both axes, in that order (writing a line delta
  makes the system recompute the point delta, so all values are read first), field 137, and the HID event's own
  scroll X and Y. The excluded apps list of the wheel settings applies to the direction too.
- **Migration.** `reverseVertical` is gone. A user who had it on with the wheel settings on gets
  `mouseDirection` = the opposite of macOS's setting at the time of the update, and `reverseHorizontal` turned
  around, because a direction turns both axes: a wheel then scrolls exactly as before on both axes. A reversal behind
  the switch that was off never applied and is dropped. The migration is saved once.
- **The private functions are looked up at run time** with `dlsym` (`HIDEventAccess`), and each use has a public
  fallback: without them, wheel events are still classified and turned around, continuous events are left alone,
  and WebKit's own values are not changed.

### The double-click filter uses the same origin

A worn mouse switch bounces: one press arrives as press, release, press, release within a few milliseconds, which
apps read as a double click. The filter on Fare › Tuşlar (off by default) drops a press of a chosen button (left by
default) that follows the same button's release within a window (70 ms by default, 30 to 200 ms), together with
its release, so apps never see half a click; drags while such a press is held arrive as pointer movement. It acts
only on events whose HID sender is a mouse (`MouseClickFilter`, `MouseClickFilterService`): trackpad clicks and
taps, clicks posted by apps and MacPocket's own marked clicks always pass, and where the sender cannot be read the
filter does not run at all. Its tap sits at the HID level on a thread of its own, ahead of every session tap, so
button actions never run for a dropped press. macOS gives a press its click count before any tap sees it, so later
presses of the same series are counted down by the dropped presses that moved the count on.

## Consequences

- Nothing persists outside MacPocket: stopping the module, quitting or a crash removes the tap, and scrolling is
  exactly what macOS's setting says.
- Magic Mouse now follows the mouse choice. Users migrated from the old vertical reversal therefore also get their
  Magic Mouse reversed, which the old option never did.
- Continuous scrolling sent by remote desktop, accessibility or automation apps keeps macOS's direction; their
  notched wheel events follow the mouse choice.
- A trackpad or Magic Mouse whose sending HID service is not in `PointerHID`'s list keeps macOS's direction without
  a word; only a Magic Trackpad's service was seen while writing this.
- The tap runs on a thread of its own (`MouseScrollTapHandler`) and decides continuous events there from a snapshot
  of the settings and the frontmost app, so a busy main thread never holds up trackpad or Magic Mouse scrolling nor
  gets the tap turned off in the middle of a gesture. Notched wheel events are decided there too (1.5.5): their
  direction and line rewrite from the same snapshot, and whether a mouse-button assignment claims them from the
  button tap's snapshot (`MouseInputClaims`). Only a smooth glide runs on the main actor, which posts its frames.
- A future macOS that drops field 137 or the HID functions degrades as described above; the tests build events in
  memory and check AppKit's reading of the reversed fields on every run.
- The double-click filter cannot save a drag from a bounce while the button is held: the release reaches apps
  before the next press can show it was a bounce, and holding back every release would delay every click.
- Not verified without real hardware: the click count after a filtered bounce, the HID-level tap with a real mouse, the senders of real trackpad, Magic Mouse and wheel events (including
  momentum events), and the feel of rubber-banding and momentum in Safari, Xcode and Finder after a reversal.
