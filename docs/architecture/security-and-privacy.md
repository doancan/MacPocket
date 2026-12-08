# Security and privacy

MacPocket works locally. It has no account system and no analytics. Network access
is limited to the features listed below.

## Network access

| Feature | Destination | Data sent |
| --- | --- | --- |
| Updates | GitHub Releases (`appcast.xml`) via Sparkle | Standard update check; system profiling is disabled. The feed and the archive must carry the project's EdDSA signature ([ADR 0009](../decisions/0009-require-a-signed-update-feed.md)) |
| Connection diagnostics, speed test | Public resolvers and test endpoints | Probe traffic only |
| Weather (menu bar) | The forecast provider the user picks: Visual Crossing, MET Norway or Open-Meteo without a key, or WeatherAPI.com, Pirate Weather, OpenWeather or Tomorrow.io with the user's own free API key | Coordinates of the selected city; the user's key goes only to that provider |
| AI usage tracking | Provider usage endpoints (Claude, OpenAI/Codex, xAI/Grok) | The user's own access token, sent to that provider only |
| Application update sources | GitHub releases of apps the user opts to track | Public API requests |

Nothing else leaves the Mac. Clipboard history, window titles, file listings and
network device names stay on the machine.

Benchmark results are stored in `~/Library/Application Support/MacPocket/benchmark-history.json`.
The disk benchmark writes one temporary file (in the user's temporary folder for the
startup disk, in a hidden `.MacPocketBenchmark` folder on other volumes) and deletes
it when the test ends or is stopped; a file left by a crash is removed by the next run on that volume.

Developer storage location ([ADR 0014](../decisions/0014-developer-storage-location.md)) changes settings of
other tools only after the person picks tools and a volume: the `com.apple.dt.Xcode` location keys, Go's
environment file through `go env -w`, the `cache=` line in `~/.npmrc`, a marked block in `~/.zshenv`, a launchd
login job in `~/Library/LaunchAgents` and the session environment through `launchctl setenv`. Every old value is
recorded in `~/Library/Application Support/MacPocket/developer-storage.json` and restored by undo. File contents
are never logged.

## Permissions

MacPocket asks for a permission only when a feature needs it. Usage strings are in
`Resources/Info.plist` (and localized in `Resources/*.lproj/InfoPlist.strings`).

| Permission | Used for |
| --- | --- |
| Accessibility | Window switcher, window layout, menu bar editor, mouse buttons |
| Screen Recording | Window thumbnails, screenshots, screen recording |
| Full Disk Access | Disk analysis and cleanup of protected locations |
| Input Monitoring | Reading battery levels of Logitech devices over HID++ |
| Microphone | Optional audio in screen recordings |
| Audio capture | Per-app volume mixer (audio is not stored) |
| Location | Sunrise and sunset for night mode (stays on the Mac) |
| Local Network | Discovering devices in the Local Network tool |
| Removable Volumes | Writing the disk benchmark's temporary test file to an external drive |
| Automation (Apple Events) | Quick actions via Finder and System Events; opening SSH sessions in the chosen terminal |

Release entitlements are in `Resources/MacPocketRelease.entitlements`. The debug
build adds debugger access (`get-task-allow`); release builds do not.

## Privileged helper

The helper runs as root and exposes a narrow XPC interface. Rules:

- The helper validates the caller's code signature and each request's arguments.
- It never executes arbitrary commands; each privileged operation is a typed method.
- Fan control has a watchdog: if the app stops sending heartbeats, or the machine
  gets hot, the helper hands control back to macOS.
- New privileged features must validate their own input and add tests.

## Credentials

- AI usage tracking reads existing Claude Code, Codex and Grok sign-ins from the
  macOS Keychain or the tools' own credential files. MacPocket does not create
  accounts or copy tokens elsewhere.
- Tokens are held in memory for the request and are never logged.
- Release signing material (Developer ID certificate, notarization and Sparkle
  keys) exists only as CI secrets.

## Destructive operations

Cleanup, uninstall and file removal show exactly what will be deleted and require
confirmation. Items are classified (safe, review, manual) and anything that cannot
be regenerated is called out. Deletion goes through `FileRemoval` so every path is
checked against protected locations first.

The Applications page deletes permanently ([ADR 0008](../decisions/0008-uninstall-deletes-permanently.md));
an item that needs an administrator is deleted as root after one password prompt. Apps that ship
with macOS (in `/System` or carrying SIP's restricted flag) and MacPocket itself are refused with a typed reason;
a running app or helper stops the removal before anything moves. Every candidate is resolved with `realpath`
and must lie inside an application folder or a Library (`UninstallScope`), so a symlinked folder or `..` in a
path cannot widen the reach. To show sizes, last use and signatures, the Applications page reads Spotlight's
last-used date and checks each bundle's code signature locally; it lists disk images and installer packages in
Downloads and on the Desktop (two levels deep), which macOS may ask the user to allow the first time.

## Reporting a vulnerability

See [SECURITY.md](../../SECURITY.md).
