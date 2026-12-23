# 0039. The Mac Status widget reads a snapshot the app writes

Status: Accepted

## Context

The Mac Status widget shows readings such as processor, memory and temperature, and the person chooses which ones in
Edit Widget. A widget extension is sandboxed and is started by macOS only now and then: it cannot read the sensors, and
it cannot ask the app. macOS also limits how often a widget redraws, to about 40 to 70 times a day.

Edit Widget is built from App Intents metadata. Xcode extracts it in a build step that SwiftPM does not run, and a widget
without it simply has nothing to edit, with no error anywhere.

| Way to the readings | Verdict |
| --- | --- |
| One file, with a read-only sandbox exception | Already used by the System Data widget; no provisioning profile |
| App group | Needs a provisioning profile for the app and the widget |
| XPC to the app | A new channel to protect, and no answer while the app is closed |

## Decision

- **One file, `system-status.json`, next to `system-data-summary.json`.** `SystemStatusSnapshot` in `MacPocketShared`
  is its only definition. It is versioned, replaced atomically and at most 64 KB. The widget treats it as untrusted: a
  damaged file or another version is no snapshot, and an impossible value is left out.
- **Only numbers and levels.** No names, addresses, networks or processes. A test lists every key.
- **Levels come from the app.** `StatusScale` decides what is a warning, and the widget only draws the result.
- **No measurement of its own.** The app passes on the readings it takes anyway, and writes only while such a widget is
  on the desktop. It asks macOS for that once a minute and writes at most every five minutes otherwise.
- **Reloads are spent on changes.** Keep Awake and pausing show at once, a new warning after at least five minutes, any
  other visible change after at least fifteen.
- **The widget is honest about age.** It shows the time of the readings. After 45 minutes, and while MacPocket is closed
  or monitoring is paused, it says so and the colours go.
- **Metadata is a build step.** `scripts/build/app-intents-metadata.sh` serves the app and the widget. The build fails
  when the configuration, its parameters or an English name is missing, and when the widget cannot be embedded.
- **Taps are links, not actions.** A reading opens its page through a URL whose scheme is the app's bundle identifier.
  It only navigates. A Keep Awake button would run inside the sandboxed extension on macOS 26, which cannot reach the
  app; choosing the app as the place where an intent runs needs macOS 27.

## Consequences

- Readings on the desktop are minutes old, not live. The menu bar stays the place for live values.
- A new reading needs a key in the snapshot, the key test and a case in `SystemStatusReading`. A change in the meaning of
  a key needs a new version; the widget ships inside the app, so both change together.
- Slot, look and accent raw values are stored in people's widgets and cannot be renamed.
- A Keep Awake button and Control Center controls can follow once macOS 27 is the minimum.
