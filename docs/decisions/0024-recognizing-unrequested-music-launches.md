# 0024. Recognizing Music launches nobody asked for

Status: Accepted

## Context

macOS opens Apple Music by itself: the play key with no player open, or headphones or a Bluetooth audio device
connecting. Ses Çıkışı can quit Music when that happens, but quitting a Music the person opened from the Dock,
Spotlight, Finder or Launchpad would be far worse than missing an automatic one.

Nothing public says who asked for a launch. `NSRunningApplication` has no launch reason, the workspace launch
notifications carry only the app, and whether Music comes to the front proves nothing either way. LaunchServices
keeps the requesting application in private launch information; reading it would tie the feature to undocumented
keys that change between releases.

What is public is the input history: `CGEventSource.secondsSinceLastEventType` reports the time since the last key
press or mouse button press and needs no permission (an app bundle without any privacy grant read the same values as
a terminal process). Media keys are expected to arrive as system-defined events, not key presses; this is to be
confirmed on a real keyboard (the log line below shows it), and a keyboard that sent a key press instead would only
make Music stay open. Every way a person opens Music starts with a click, a tap or a key press a moment before the launch; the
automatic launches start with none.

## Decision

`MusicAutoLaunchRules` judges each Music launch reported by `NSWorkspace.didLaunchApplicationNotification` while the
option is on:

- a key press or mouse button press (any button) from 1.5 s before the process started until the report counts as
  the person asking: Music stays;
- no such input in that window: Music is asked to quit with `terminate()`, never forced, and a short message says so;
- every doubt keeps Music: an unknown launch time, a report more than 15 s late, an unreadable input age, and any
  launch in the first 30 s after MacPocket starts (macOS reopens apps at login, before the person does anything);
- a Music already running when the option is turned on is never touched; only launches seen live are judged.

Input after the launch also counts, so the person clicking around while Music starts only ever keeps it open. Each
verdict is logged at notice level (category `MusicLaunch`) with the input age and report delay, no personal data, so
the 1.5 s and 30 s thresholds can be checked against real launches.

Sending the play key on to another player was considered and left out: it needs posting synthetic media key events,
which the rest of the feature does not.

## Consequences

- A Music opened with no click or key press around it is quit: by Siri, by a scheduled shortcut or script, or by an
  app opening a music file in the background. The option's description names the play key, headphones and Bluetooth;
  people who launch Music this way leave it off.
- Pressing a key or clicking within about 1.5 s of an automatic launch keeps that Music open. This errs on the safe
  side.
- The media key and Bluetooth paths cannot be produced by the test suite; the decision logic is tested with recorded
  input ages, and the live paths need a person to press the key and connect headphones.
