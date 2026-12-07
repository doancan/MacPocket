# 0013. Holding back system trackpad gestures

Status: Accepted

## Context

A two-finger pinch or a four-finger horizontal swipe assigned to a MacPocket action (ADR 0012) also does what macOS
does with that motion: the app under the pointer zooms, or the Mac moves to the next Space or full-screen app. The
page so far only warned about it. People who assign the motion want their action instead, in the apps where they
assigned it, and macOS's own response everywhere else.

macOS sends these responses as session events that have no public API. They can be read and dropped by a session
event tap whose mask names their event types, but their types, fields and values are undocumented. MacPocket must
never post input to learn them, so they come from Apple-published sources and are checked against AppKit's own
decoding of constructed (never posted) events.

## Decision

- **Two options, off by default**, one per card, because they fail and are trusted separately: "macOS’in
  yakınlaştırmasını engelle" on the pinch card (two-finger pinch only: the system zoom never uses three fingers) and
  "macOS’in masaüstü geçişini engelle" on the four-finger card (swipe mode only). Each is dimmed while its motion has
  no action anywhere, and says it acts only in apps where both directions have one.
- **Only positively identified events are dropped.** A zoom is a gesture event (type 29) whose HID type is zoom (8),
  which AppKit delivers as magnify. A Spaces swipe is a dock-control event (type 30) whose HID type is dock swipe
  (23) and whose motion is horizontal (1). Rotation, navigation swipes, smart magnify, the gesture start and end
  brackets, vertical dock swipes (Mission Control, App Exposé) and anything else pass.
- **One decision per system sequence.** The first event of a sequence (may-begin or began) decides; the decision
  holds through its ended or cancelled phase, whatever changes in between. The receiver gets the whole sequence or
  none of it, so it is never left with a start waiting for its end. An event outside a started sequence passes. A
  began keeps the verdict of a may-begin only within 0.1 s of it on the same monotonic clock as the finger data;
  any other began decides again, so neither a sequence whose end never arrived nor a may-begin that led nowhere can
  decide the next one.
- **The decision.** Drop only if all hold: the option is on with the main switch, the module runs with Accessibility
  trusted, the frontmost app's bindings for **both** directions of the motion (pinch closed and open, swipe left and
  right; reversing the direction only swaps them) are executable and can run now (profiles and excluded apps as in
  ADR 0012), a trackpad reported within 0.1 s with the motion's fingers (two for zoom, four for Spaces) while the
  gesture arbiter reads that touch as pending or as this gesture, secure input is off, and ⌘ is held neither in the
  first event's flags nor in the session's modifier state. With one direction assigned, holding back would cost
  the person one direction of macOS's motion (zooming in, one Spaces direction) for nothing, so it passes. Secure
  input (a password field anywhere) leaves every gesture alone, as the three-finger click does. A touch read as a
  scroll, a rotation or something else, no fresh finger data, or an unreadable event passes. Secure input and the
  session's ⌘ are system calls, read only at a start and only once the rest says the motion is MacPocket's.
  Freshness is checked only at the start: the end arrives after the fingers lift.
- **The tap.** A session event tap for types 29 and 30, on its own thread, sharing the click tap's thread and
  re-enable code (`TrackpadEventTap`). It reads a context the main actor publishes (settings, frontmost app, which
  actions can run) and the finger monitor, which now also stores the arbiter's reading of each touch. It exists only
  while an option is on with its motion assigned, the module runs, the switch is on and Accessibility is trusted, and
  is removed at once when that ends: a receiver that missed a start waits for nothing. A new or removed tap, and a
  re-enable after the system disabled it, forget every held sequence: the rest of it passes, since its middle may
  already have gone through, and the next start decides afresh.
- **⌘ hands the motion to macOS.** When ⌘ is held at the start of a sequence the option would otherwise hold back,
  macOS's response goes through and MacPocket's gesture of the same kind (pinch for zoom, swipe for Spaces) stays
  silent in the touches that matched, until their fingers lift: the motion does one thing. The verdict is the same
  start decision, so ⌘ changes nothing where no enabled option covers the motion, and the next touch is decided
  afresh. The tap thread tells the gesture arbiter under the relay's lock. A gesture the arbiter already reported
  before macOS started its sequence cannot be taken back; a pinch needs a quarter of spread and a swipe 1.2 cm at the
  normal distance (15 % and 0.8 cm at the short one, ADR 0012), past where macOS begins. That the short steps stay past
  it has not been observed on a live Mac.
- **The full-screen tip.** A held-back Spaces swipe is how people leave a full-screen app, so when one is dropped
  there a short tip says "Masaüstünü değiştirmek için ⌘ basılı tutarak kaydır", at most three times in all (counted
  when shown, stored under its own key like the pause). The tap thread only checks, under the lock it already holds,
  that the tip is armed and that the dropped event is a horizontal Spaces swipe's began (a may-begin can lead
  nowhere), at most once per ten seconds; then it hops to the main actor. There the frontmost app's focused window is
  read once through Accessibility with a short timeout (`SwitcherForegroundWindowReader`); only a full-screen window
  shows the tip, as a `PocketToast`. The main actor disarms the trigger once the third tip was shown or while the
  option is off, so after that the tap does nothing more. Not observed live: it needs the Spaces half to hold a swipe
  back on a real Mac (see Consequences).
- **The warnings.** The zoom warning goes while zoom is held back. The Spaces warning stays: holding back the Dock's
  swipe could not be observed on a live Mac here (see Consequences).

## Sources

- Event types 29 and 30, fields 55 (event type), 110 (HID type), 123 (swipe motion) and 132 (phase), and the phase
  values (1 began, 2 changed, 4 ended, 8 cancelled, 128 may-begin): Apple's WebKit test header
  `Tools/TestRunnerShared/spi/CoreGraphicsTestSPI.h` at commit `2b067ff578ade4f1c1278693ab92fa5e28ac9dd4`
  (`kCGSEventGesture`, `kCGSEventDockControl`, `kCGEventGestureHIDType`, `kCGEventGestureSwipeMotion`,
  `kCGEventGesturePhase`, `CGSGesturePhase`).
- Field 123 carrying the IOHID gesture-motion values below is inferred from the two headers' names, not stated by
  either. If it is wrong, no dock swipe reads as horizontal and the Spaces option holds nothing back.
- HID types (rotation 5, zoom 8, navigation swipe 16, dock swipe 23, "intended for consumption by Dock") and gesture
  motions (horizontal 1, vertical 2): Apple's open-source `IOHIDFamily/IOHIDEventTypes.h`, tag
  `IOHIDFamily-1090.270.6`.
- AppKit's `NSEvent.h` in the macOS SDK: `NSEventTypeGesture = 29`, `NSEventTypeMagnify = 30` (an AppKit type, not
  the dock-control session type of the same number), and the phase bits.
- Checked here without posting: a constructed type-29 event with HID type 8 becomes an `NSEvent` of type magnify
  with the expected phase and ⌘ flag; HID type 5 becomes rotate, 16 swipe, 22 smart magnify. The gesture fields read
  back only once the event's type field is set, as on a real event.

## Consequences

- Zoom works as before in apps without a pinch assigned, with ⌘ held at the start, and with the option off.
- **Neither half has been observed on a live Mac**: nothing here posts input or listens to real gestures. Zoom rests
  on AppKit decoding constructed events the same way; the Spaces half has no such check. If the session tap does not receive the Dock's swipe events, or
  the Dock reacts to something else, the option does nothing: no stuck state, because nothing is ever dropped from
  the middle of a sequence that reached the Dock. The owner verifies it by hand; if it does not hold the swipe
  back, the option is removed rather than kept as a placebo.
- Every gesture event on the Mac passes through one more tap while an option is on; the callback only reads a few
  integer fields under a lock.
- The types and fields may change in a future macOS. A changed value makes events unrecognized, which passes them.
