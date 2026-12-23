# 0037. Logitech buttons over HID++

Status: Accepted

## Context

macOS reports the middle, back and forward buttons of a Logitech mouse as ordinary mouse events, and MacPocket's event
tap gives them actions. The gesture button, the scroll mode button and the MX Master 4's haptic panel never become an
event: the device reports them only over HID++ 2.0, Logitech's vendor protocol, and only after a program *diverts* them
with REPROG_CONTROLS_V4 (feature 0x1B04). MacPocket already spoke HID++ to read batteries.

## Decision

- **One codec.** `HIDPP.swift` in Core frames reports, tells answers from errors and events, and reads the features
  every device shares. The battery reader and the button layer both use it, each with its own software ID, over one
  connection type (`HIDPPConnection`). Core never touches IOKit; tests script the device in bytes.
- **Divert only what needs it.** A control is diverted while it has an action that can run in the app in front, and
  given back when the app in front has none, secure input is on, the module or the switch goes off, the Mac sleeps, the
  session is left or MacPocket quits. Quitting ends a read in progress first. The divert is the temporary kind: a device that disconnects forgets it. Nothing is written to
  the device's memory.
- **Middle, back, forward and wheel tilt stay with the event tap.** Diverting them too could act twice on one press.
- **The thumb wheel (0x2150) is diverted only when both directions have an action**, because a diverted wheel no longer
  scrolls. With one direction assigned, the event tap handles it as before. Turns are counted in the notches the wheel
  would have scrolled.
- **Assignments are stored per control ID**, as `0x10000 + ID` in the existing button settings. The ID names the same
  button on every model, so profiles, undo, import and export work unchanged. An older MacPocket drops these entries.
- **Devices are opened only when needed**: while the Tuşlar tab is open or an assignment needs them. A device without
  anything to assign is closed once it was read: an open Bluetooth keyboard delivers every key press. The device is
  shared, never seized. Opening needs Input Monitoring, asked for on the page when a Logitech device is connected.
- **Other programs keep what they hold.** MacPocket writes down each divert before it asks for it and takes back only
  those after a crash; anything else found diverted belongs to Options+, OpenLogi or a second MacPocket and is left
  alone. It looks again when MacPocket comes to the front and when Logitech's software starts or quits, and the page
  says when that software runs. The record is a file in Application Support and
  counts until the Mac restarts.
- **A device is read when it shows itself.** The first question may take 4 seconds to be answered. After that only the
  device's own events and a receiver's connection notice lead to another read, five times at most, never a late
  answer. A receiver is recognised with a short report, and a slot is read again after it reconnects, because
  another device may be paired there.
- **Keyboards are read, not assigned.** The device layer and the device information work for any HID++ 2.0 device; only
  mice offer buttons for now.

The protocol was written from Logitech's published feature specifications, the Linux kernel driver and Solaar.
OpenLogi's documented findings were used to check control IDs and the thumb wheel's units. No code was copied.

## Consequences

- The profile that acts is the frontmost app's, not that of the window under the pointer: a button pressed over a
  background window still does what the frontmost app's profile says.
- An app switch that changes the assignments sends one request per changed button. Requests run on their own queue, so a
  device that does not answer never blocks the pointer or the main thread.
- A mouse that reports even its back button only over HID++ (MX Vertical, according to OpenLogi) gets no action for it.
- Diverting the scroll mode button turns its own function (switching the wheel between ratchet and free spin) off while
  an action is assigned.
- If Options+ diverts a button after MacPocket did, both may act on it; the page warns about this.
- A thumb wheel's tap is not offered: reporting it would also take its scrolling away.
