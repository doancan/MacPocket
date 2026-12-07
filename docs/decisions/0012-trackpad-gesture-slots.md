# 0012. Trackpad gesture slots

Status: Accepted

## Context

The Trackpad tool shipped in 1.3.4 with two taps behind one switch: three fingers (middle click once turned on) and
four fingers. The gesture arbiter now also tells apart two-finger rotation, two- or three-finger pinch and
four-finger horizontal swipes. Each of those motions is already used by someone: the system (rotate, zoom, swipe
between Spaces, three-finger drag), apps that handle them natively, or MacPocket's own Window Switcher. A person who
turned the tool on in 1.3.4 for a middle click must not find their tabs closing on a pinch after updating.

## Decision

- **A gesture acts only when its slot holds an action.** Settings keep one map from slot to binding (the 1.3.4
  key and format, so a 1.3.4 blob loads as is). New slots start absent, and absent or "Değiştirme" means off, so
  neither the update nor the main switch starts a gesture nobody chose. On the page every gesture has an action
  picker, always visible, as on Fare › Tuşlar: "Değiştirme" is its off state. There is no per-gesture switch and no
  action filled in for the person.
- **Profiles and excluded apps work as for mouse buttons**: a missing key inherits the global binding, an explicit
  "Değiştirme" opts out, an excluded app gets nothing. The frontmost app is read on the main actor when a gesture
  fires.
- **Only assigned gestures are recognized.** The arbiter configuration is derived from the slots that hold an
  executable action globally or in the profile of an app that is not switched off; with none the contact stream is
  not subscribed. A switched-off app's profile acts nowhere, so it neither starts a recognizer nor a system hold-back
  nor a conflict warning.
- **One app list, one switch.** Profiles and excluded apps are shown as one list ("Uygulamalar"), searchable by name
  or identifier with the command bar's folding (case, diacritics, dotless ı) and filtered to all, "Özel profil" or
  "Dokunulmayan". An app's switch is its place on the excluded list: off means nothing acts there, not even the
  global assignments, and its profile stays stored, so switching it back on brings the same assignments back. There
  is no third state and no new stored key: a 1.3.4 or current blob loads unchanged, an app excluded before reads as
  switched off, and an older MacPocket reads a switched-off app as excluded. Removing a profile keeps no restorable
  copy: the removal is confirmed and can be undone, and the switch is the way to stop a profile without losing it,
  so a hidden copy would be a second, invisible way to do the same thing.
- **Direction.** Slots are named by physical direction. Content follows the fingers, as with natural scrolling and
  the system's Spaces swipe, so the intended mapping is a swipe to the right for the left sidebar. "Yönü ters çevir" maps a physical
  swipe to the other slot, in every profile at once.
- **Half taps replace, they do not fall back.** Four-finger swipes collide with the system's Spaces swipe, so the
  side gestures can be four-finger taps on the left or right half instead. In that mode the whole-trackpad
  four-finger tap and the swipes are inert; an unassigned half does nothing rather than running the four-finger tap,
  so one tap never means two things and a profile's opt-out stays an opt-out.
- **Rotation sensitivity is three named steps** (45°, 30°, 20° per step), not a free slider.
- **Pinch and swipe distances are three named steps too**: "Kıstırma mesafesi" (spread ratio 1.15, 1.25, 1.4) and
  "Kaydırma mesafesi" (0.10, 0.15, 0.22 trackpad heights, about 0.8, 1.2 and 1.8 cm). Normal is the arbiter's
  default, so settings stored before the option keep today's behaviour; the arbiter configuration clamps both values
  and keeps the short swipe at twice the decision travel, so classifying a swipe never also completes it.
- **Pause is not a setting.** "Duraklat" (15 minutes, an hour, or until resumed) is stored under its own key as an
  end time, not in the settings: it is neither exported, reset nor undone with them. While it lasts nothing is
  subscribed and neither tap exists (a press already converted still gets its release, as when the switch goes off).
  A timed pause ends with one timer at its end while the module runs, checked again on wake and when MacPocket
  becomes active; a stored end more than an hour ahead (a clock set back) is not believed. A Shortcuts action pauses
  and resumes it, also while the module is off.
- **"Kapatılanı aç, yoksa yeni sekme"** (`reopenOrNewTab`) sends ⇧⌘T while the frontmost app has an enabled reopen
  item and ⌘T when it has none or it is disabled. The item is found by the app command resolver's menu walk (ADR
  0011's limits, the Apple menu and ⌥ alternates skipped) against `AppCommandCatalog.reopenClosedTitles`, read from
  the installed apps' resources (Chrome's `locale.pak`, Safari's `MainMenu` strings): one item retitles itself after
  what was closed last (tab, window, group), and ⇧⌘T reopens each, so every variant counts. The item is never
  pressed: only its enabled state is read, again at every use from the item remembered per process; "no item" is
  believed for ten seconds as for commands. Menus that cannot be read to the end, or MacPocket in front, keep ⇧⌘T:
  nothing showed there is nothing to reopen, and ⇧⌘T then does nothing where ⌘T would open a tab nobody asked for.
  The key goes only to the app that was in front when the gesture fired. It is the recommended set's spread. Not
  checked against a live browser: whether Chrome disables its item when nothing is closed is not known here; if it
  stays enabled, the action always sends ⇧⌘T there.
- **Status outside the page.** `TrackpadGestureStatus` is one state, in this order: off (module or switch off),
  paused, waiting for Accessibility, no trackpad, active. The Tools hub's Trackpad tile shows it on its title's free
  second line and opens the page; the menu bar panel shows a row only for a pause or the missing permission, with
  "Göster" (the page) or "İzin Ver" (the Accessibility pane). Everything is derived from published state (the
  service's settings, pause and trust, the module runtime, the device monitor, which the tile holds only while
  shown); trust is read once when the tile appears or the panel opens, and a timed pause's minutes redraw once a minute.
- **Export** writes only these settings as `{"format": "MacPocket.trackpadGestures", "version": 1, "settings": …}`,
  the settings in their stored format. Import is strict: the format and a whole-number version this build reads,
  every value present decodable and in range, at most 1 MiB; a missing key (an older file) takes its default, and
  bindings for unknown slots (a newer version's) and app entries past the stored limits are dropped as on load. A
  refused file changes nothing. The recommended set, a reset, an import and removing or copying a profile can be
  undone; an ordinary edit after them ends that history, since each step restores a whole snapshot.
- **Aspect.** The arbiter keeps its default trackpad aspect (1.6): the driver reports no surface size without
  another private call per device, and the aspect only shifts where rotation and pinch are told apart.
- **Conflicts are warnings.** System preferences are read from both trackpad domains (Look Up tap, `TrackpadPinch`,
  `TrackpadRotate`, three-finger swipes and drag against a three-finger pinch, `TrackpadFourFingerHorizSwipeGesture`
  = 2 against swipes) together with the Window Switcher's four-finger horizontal swipe. A key missing from every
  domain counts as off. Holding back the system gesture is ADR 0013.

## Three-finger click

Pressing the trackpad down with three fingers is its own slot (`threeFingerClick`, in the tap group, absent by
default). It is not a contact gesture: a session event tap on the left button's down, drag and up converts the press.
The tap exists only while the slot holds an executable action (globally or in a profile), the module runs, the main
switch is on, Accessibility is trusted and the system's three-finger drag is off. It runs on its own thread, because every left click on the Mac waits for
it, and reads only a snapshot the main actor publishes (settings, frontmost app, which actions can run) and the
latest finger count per trackpad, which the contact stream stamps with a monotonic clock on arrival.

- **At the press**, with exactly three fingers on a trackpad that reported within 0.1 s, the frontmost app's binding
  decides: a middle click rewrites the event in place to the middle button, a ⌥-click keeps the left button and adds
  ⌥, any other action swallows the press and runs once. Rewritten events carry MacPocket's marker, so its own taps
  (mouse buttons) let them through.
- **The release follows the press.** The decision is remembered and applied to the drags and the release whatever
  changes in between (fingers, settings, the switch); the tap stays until a converted press is released, and
  re-enabling after a system timeout keeps the pairing while the button is still down. A release that slipped
  through while the tap was off is owed: on re-enable (button already up) or at the next press, MacPocket posts the
  marked middle-button up the system still waits for.
- **Fail open.** No or stale finger data, an unreadable frame, secure input, an excluded app, an action that cannot
  run, or the tap being refused all leave the click untouched.
- A converted press also looks like a three-finger tap to the arbiter; the tap's recent-click guard covers it.
- **Not with three-finger drag.** With the system's three-finger drag on (`TrackpadThreeFingerDrag` in either
  trackpad domain, read like the conflicts and again whenever MacPocket becomes active), the drag itself produces
  left-button events while three fingers are on the trackpad, and nothing reliable tells them apart from a press.
  Converting them would turn every drag into a middle drag or an action, so the slot has no effect: no tap, no finger
  counts for it. The row says the gesture does not work while that setting is on and links to System Settings; the
  picker stays usable, and the saved choice takes effect once the drag is turned off.
- **Known limit.** Finger counts come from every multitouch device the stream reads, and the tap sees left clicks
  from every pointing device. A click from a mouse while three fingers rest on the trackpad, or a Magic Mouse click
  with three fingers on its surface, may convert too; telling devices apart needs another private call per device.

## Trial panel

The page's "Dene" card shows the fingers live and the last recognized gesture with what it does in the frontmost
app, resolved by `TrackpadGestureSettings.preview(for:application:)` on top of `command(for:application:)`, so the
panel states no rule of its own. It reads only what the service already recognizes: an unassigned gesture is not
recognized there either.

- **Cost.** The card subscribes to the contact stream as its own owner only while it is expanded on a visible page
  (window not closed, minimized, hidden or fully covered). Frames are thinned on the stream's thread to about 30 a
  second (`TrackpadContactThrottle`), the lift always passing; a dropped frame never reaches the main queue. Closed,
  it has no subscription and no per-frame work.
- **Trial mode** ("Deneme modu") runs nothing: gestures are shown but not performed, the click tap and the motion
  tap read the snapshot as not accepting (the press stays a left click, macOS's zoom and Spaces swipe pass). It lives
  in memory only and ends when the card is collapsed, the page goes away, the window closes or the module stops. A
  window merely covered keeps it: the person tries gestures in another app, which is what the panel describes.
- **What happened** is decided in the service when the gesture fires (ran, held for trial, no permission, action
  off) and shown as such; changing trial mode or a permission later does not rewrite the last gesture.

## Consequences

- Updating never changes what a trackpad does; every new gesture is one picker choice away.
- Settings grew from a few hundred bytes to possibly hundreds of kilobytes with many profiles; the load limit is
  1 MiB, as for mouse buttons.
