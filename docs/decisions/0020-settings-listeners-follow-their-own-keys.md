# 0020. Settings listeners follow their own keys

Status: Accepted

## Context

`UserDefaults.didChangeNotification` is posted for a write to any key and does not say which. Ten services and
views observed it to apply settings live (menu bar, Dock icon, module availability, Dock previews, menu bar
organizer, window switcher, reduce motion) and reloaded on every post: the menu bar settings decoded the JSON of
every module, the switcher re-read its shortcuts, bindings and exception rules. Brightness and volume sliders write
a key per step and navigation writes the last page, so this work ran many times a second for writes none of them
read. Key-value observing on `UserDefaults` would name the key, but MacPocket's keys contain dots
(`MacPocket.menubar.layout`, `switcher.globalEnabled`), which KVO reads as key paths: it never fires for them.

## Decision

`DefaultsKeyObserver` keeps the one notification observer. A listener subscribes with the keys it reads and the
`UserDefaults` it reads them from; after each post the observer compares those keys' values with the ones it last
saw and calls the listener only when one differs. Delivery is synchronous on the main actor, as the
`addObserver(queue: .main)` listeners had it; a listener that writes its own keys from the callback is called again
after it returns, not from inside itself.

The key list of a stored setting lives next to its `load` in MacPocketCore (`storageKeys`), legacy and migration
keys included, and `SettingsStorageKeysTests` checks that every key a `load` reads is in its list. A new settings
listener subscribes through `DefaultsKeyObserver` instead of observing the notification itself.

## Consequences

- A write that no listener reads costs a few dictionary lookups per listener and calls nothing.
- A setting whose `load` starts reading a new key must add it to the list, or it stops applying live; the test
  catches this for the loads it covers.
- Like the notification, this sees writes made by MacPocket's own process.
