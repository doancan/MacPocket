# 0036. Logitech buttons over HID++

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
  given back when the app in front has none, the module or the switch goes off, the Mac sleeps, the session is left or
  MacPocket quits. The divert is the temporary kind: a device that disconnects forgets it. Nothing is written to
  the device's memory.
- **Middle, back, forward and wheel tilt stay with the event tap.** Diverting them too could act twice on one press.
- **The thumb wheel (0x2150) is diverted only when both directions have an action**, because a diverted wheel no longer
  scrolls. With one direction assigned, the event tap handles it as before. Turns are counted in the notches the wheel
  would have scrolled.
- **Assignments are stored per control ID**, as `0x10000 + ID` in the existing button settings. The ID names the same
  button on every model, so profiles, undo, import and export work unchanged. An older MacPocket drops these entries.
- **Devices are opened only when needed**: while the Tuşlar tab is open or an assignment needs them. The device is
  shared, never seized. Opening needs Input Monitoring, asked for on the page when a Logitech device is connected.
- **Logitech's own software keeps what it holds.** A control found diverted while Options+ or G HUB runs is left alone,
  and the page says that the program runs. Without such a program it is a leftover of a MacPocket that did not quit
  cleanly and is taken back.
- **Keyboards are read, not assigned.** The device layer and the device information work for any HID++ 2.0 device; only
  mice offer buttons for now.

The protocol was written from Logitech's published feature specifications, the Linux kernel driver and Solaar.
OpenLogi's documented findings were used to check control IDs and the thumb wheel's units. No code was copied.

## Consequences

- An app switch that changes the assignments sends one request per changed button. Requests run on their own queue, so a
  device that does not answer never blocks the pointer or the main thread.
- A mouse that reports even its back button only over HID++ (MX Vertical, according to OpenLogi) gets no action for it.
- Diverting the scroll mode button turns its own function (switching the wheel between ratchet and free spin) off while
  an action is assigned.
- If Options+ diverts a button after MacPocket did, both may act on it; the page warns about this.
- A thumb wheel's tap is not offered: reporting it would also take its scrolling away.
