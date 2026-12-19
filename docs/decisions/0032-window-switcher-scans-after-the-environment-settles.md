# 0032. The Window Switcher rescans after the environment settles

Status: Accepted

## Context

The switcher opens with the window list from its last scan and starts a fresh scan at the same time. A list scanned
before a Space, display or window change is not trusted for choosing on release: a quick ⌥⇥ tap then waits for the
fresh scan before it switches (`SwitcherCatalogWarmer.isPreparedForCurrentEnvironment`).

While the switcher was closed, the catalog was scanned only when the module started and shortly after another
application came to the front (at most every 5 seconds). A Space, display or window change only marked the list
stale; the code stated that a closed switcher does no new Accessibility scan for these events. So the first opening
after switching Spaces, closing a window or waking the Mac always paid for a full scan on the way to the switch:
about 66 ms median (77 ms p90) for 11 applications on an M1 Max debug build, more with many windows or a slow app.

## Decision

After a Space change, a display change, a window being created or destroyed (which covers apps launching and
quitting), or the Mac waking, the closed switcher schedules one catalog scan 3 seconds later
(`SwitcherCatalogWarmer.settleDelay`):

- Each further change restarts the wait, so a burst of notifications ends in one scan.
- The scan runs at utility priority. A session opening while it runs joins the same scan, which raises its
  priority; a session opening before it starts makes it skip, and a session's own finished scan cancels it.
- It runs only while a switcher shortcut is registered, like the scan after an application activation.
- It reads windows over Accessibility and WindowServer only. Thumbnails are never captured while the switcher is
  closed.
- There is no periodic scan. A scan does not create or destroy windows, so it cannot trigger another one.

## Consequences

- The first opening after such a change finds a list prepared for the current environment: release chooses at once
  instead of waiting for the scan.
- MacPocket does one Accessibility scan in the background per settled change, also when the switcher is not opened
  afterwards. A constant stream of window changes keeps postponing the scan, which then happens at summon as before.
- Window titles read by the scan stay in memory, as they did for the existing background scans.
