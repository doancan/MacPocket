# Security and privacy

MacPocket works locally. It has no account system and no analytics. Network access
is limited to the features listed below.

## Network access

| Feature | Destination | Data sent |
| --- | --- | --- |
| Updates | `SUFeedURL` in `Resources/Info.plist`: the latest GitHub release's `appcast.xml`, checked daily by Sparkle; an update downloads only when the person chooses Update ([ADR 0030](../decisions/0030-updates-install-on-request-with-macpocket-ui.md)) | Standard update check; system profiling is disabled. The feed and the archive must carry the project's EdDSA signature ([ADR 0009](../decisions/0009-require-a-signed-update-feed.md)) |
| Connection diagnosis, menu bar ping | The router, `1.1.1.1`, `captive.apple.com` and, only when `1.1.1.1` is silent, `8.8.8.8`; the system resolver, asked for a random name that does not exist. The diagnosis runs when the user presses Diagnose, runs the Diagnose Connection action, and by itself when Network › Overview opens with the window on screen: on the first visit of each app session and again once the last result is older than 5 minutes or the Mac is on another network (`ConnectionAutoDiagnosis`) | Ping and DNS probe traffic: three pings each to the router and `1.1.1.1`, one DNS lookup, and one plain HTTP request for `http://captive.apple.com/hotspot-detect.html` (the page macOS uses to detect sign-in networks; redirects are not followed). When `1.1.1.1` gives no echo, one TCP connection to `8.8.8.8` port 443 is opened and closed without sending data |
| Outage notifications (Network › Overview, off by default) | `1.1.1.1` and `8.8.8.8` on TCP port 443, only while the notifications are on and the Mac has a link: every 30 seconds, every 10 seconds while the internet is down, and when the link comes back | A TCP connection that is opened and closed; no data is sent |
| Public IP address (Stats Bar › Network setting, off by default; or Show on Network › Overview) | `https://api.ipify.org?format=json`, only while the Network popover or Network › Overview is on screen, at most once every 10 minutes (once a minute after a failed try) and again when the network changes. Without the setting, Network › Overview asks only after the user presses Show, then on the same schedule while it stays on screen | A plain HTTPS request; the service sees the Mac's public IP address |
| Speed test | Apple's test servers, through macOS's `networkQuality` | Probe traffic only |
| Local network | Devices on the local network | Port probes and a request for each device's web page title; nothing goes to the internet |
| Ports and Projects › Localhost | This Mac's own loopback (`localhost:<port>`), only for a listener of the user's that runs in a project folder and whose command line names no known server; once per process start and port | One `GET /` with no cookies or credentials; only the response headers are read, and the connection is given up after 300 ms; nothing leaves the Mac |
| Weather (menu bar) | The forecast provider the user picks: Visual Crossing, MET Norway or Open-Meteo without a key, or WeatherAPI.com, Pirate Weather, OpenWeather or Tomorrow.io with the user's own free API key | Coordinates of the selected city; the user's key goes only to that provider |
| AI usage tracking | Provider usage endpoints (Claude, OpenAI/Codex, xAI/Grok); for Antigravity, Google's token endpoint (`oauth2.googleapis.com/token`) and Cloud Code (`cloudcode-pa.googleapis.com/v1internal:loadCodeAssist`, `daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary`); Z.ai's quota endpoint (`api.z.ai` or, for the China region, `open.bigmodel.cn`, `/api/monitor/usage/quota/limit`) | The user's own access token or Z.ai API key, sent to that provider only; for an expired Antigravity token, its refresh token and Antigravity's own OAuth client, sent to Google only ([ADR 0018](../decisions/0018-antigravity-quota-through-its-own-oauth-client.md)) |
| Homebrew › Discover | `https://formulae.brew.sh/api/analytics/install-on-request/<period>d.json` and `https://formulae.brew.sh/api/analytics/cask-install/<period>d.json`, where `<period>` is the 30, 90 or 365 days the user picks (30 by default), when Discover opens and the copy for that period in `~/Library/Caches/<bundle identifier>/` is older than a day; the cached copy is shown when the site cannot be reached | A plain HTTPS GET with the User-Agent `MacPocket`, no cookies, no stored responses; nothing about the Mac or its packages |
| Applications › Updater | The App Store lookup service (`itunes.apple.com`), the update feed each installed app declares (`SUFeedURL`), and Homebrew | Bundle identifiers of installed App Store apps and the chosen country; plain requests for the other apps' feeds; Homebrew contacts its own servers |

Nothing else leaves the Mac. Clipboard history, window titles, file listings and
network device names stay on the machine.

## Data on this Mac

MacPocket keeps what it writes for itself in its support folder (`PocketIdentity.supportDirectory`:
`~/Library/Application Support/MacPocket`, or `MacPocket Dev` for the
[development build](../development/getting-started.md#development-build-macpocket-dev)) and in its preferences
(`UserDefaults`). Nothing in either is sent anywhere.

| Data | Where |
| --- | --- |
| Settings, Keep Awake's state for resuming after a restart, the simulator panel's recent links and push payloads | Preferences |
| Clipboard history, file shelf | `Clipboard/`, `Shelf/` |
| Metric history and system events, benchmark, stress test, power, storage and screenshot history | `metric-history.json`, `system-events.json`, `benchmark-history.json`, `stress-history.json`, `power-history.json`, `storage-overview.json`, `screenshot-history.json` |
| Disk Cleaner history, last report, archive list and the widget's summary | `system-data-*.json` |
| Latest readings and their last three hours for the Mac Status widget | `system-status.json` |
| Developer storage location: every old setting it changed, and its moves | `developer-storage.json`, `developer-storage-history.json` |
| AI usage: last quota readings (no tokens), per-profile Claude configuration folders and sign-in scripts | `AIUsage/accounts.json`, `AIUsage/ClaudeProfiles/`, `AIUsage/Login/` (folders `0700`) |
| SSH manager backups | `SSH/Backups/` |
| Logitech buttons MacPocket took over, so they are given back after a crash | `LogitechDiverts.json` |
| Text snippets: triggers, texts, per-snippet excluded apps and usage counts (the on/off switch and the tool-wide exclusions are preferences) | `text-snippets.json` |

The widgets are sandboxed and may read only `system-data-summary.json` and `system-status.json`. The second holds numbers
and levels only, no names, addresses or processes, and is written only while a Mac Status widget is in use
([ADR 0039](../decisions/0039-the-mac-status-widget-reads-a-snapshot.md)). A tap on that widget opens a page through a URL
that can only navigate.

The disk benchmark writes one temporary file (in the user's temporary folder for the startup disk, in a hidden
`.MacPocketBenchmark` folder on other volumes) and deletes it when the test ends or is stopped; a file left by a
crash is removed by the next run on that volume. A simulator push payload is written to a temporary file and
deleted after `simctl push` reads it.

### Settings of other tools

Developer storage location ([ADR 0014](../decisions/0014-developer-storage-location.md)) changes settings of
other tools only after the person picks tools and a volume: the `com.apple.dt.Xcode` location keys, Go's
environment file through `go env -w`, the `cache=` line in `~/.npmrc`, a marked block in `~/.zshenv`, a launchd
login job in `~/Library/LaunchAgents` and the session environment through `launchctl setenv`. Every old value is
recorded in `developer-storage.json` and restored by undo. File contents are never logged.

## Permissions

MacPocket asks for a permission only when a feature needs it. Usage strings are in
`Resources/Info.plist` (and localized in `Resources/*.lproj/InfoPlist.strings`).

| Permission | Used for |
| --- | --- |
| Accessibility | Window switcher, window layout, menu bar editor, mouse buttons, text snippets |
| Screen Recording | Window thumbnails, screenshots, screen recording |
| Full Disk Access | Disk analysis and cleanup of protected locations |
| Input Monitoring | Logitech devices over HID++: reading battery levels, and actions for the extra buttons of mice |
| Microphone | Optional audio in screen recordings |
| Audio capture | Per-app volume mixer (audio is not stored) |
| Location | Sunrise and sunset for night mode (stays on the Mac) |
| Local Network | Discovering devices in the Local Network tool |
| Removable Volumes | Writing a temporary test file to an external drive (Benchmark's disk test, Storage Location's write speed check) and copying moved developer data to it |
| Desktop, Documents and Downloads folders | Extracting a RAR archive opened there next to it; scans of these folders in Disk Manager |
| Automation (Apple Events) | Quick actions via Finder and System Events; opening SSH sessions in the chosen terminal |

Release entitlements are in `Resources/MacPocketRelease.entitlements`: Apple events, audio input and location.
The debug build adds debugger access (`get-task-allow`); release builds do not. When the network filter is
embedded, `scripts/build/embed-network-filter.sh` adds the content-filter and system-extension install entitlements
that its provisioning profiles grant. The filter (`Resources/NetworkFilter/Provider.entitlements`) and the widget
(`Resources/Widget/MacPocketWidget.entitlements`) run sandboxed.

### Logitech devices

macOS allows opening a mouse or keyboard only with Input Monitoring. An opened device also delivers its ordinary reports,
a Bluetooth keyboard's key presses included. MacPocket keeps such a keyboard open only while it reads the features, a
few seconds, drops everything except HID++ reports before copying it, and never stores or logs any of them. The device information a person can copy lists features and buttons, no serial number or address
([ADR 0037](../decisions/0037-logitech-buttons-over-hidpp.md)).

### Text snippets

While text snippets are on, a listen-only keyboard tap reads key presses in every app to spot a trigger. Only as many
characters as the longest trigger are kept, in memory, and they are dropped on every click, arrow key, shortcut and
app switch; nothing typed is logged, stored or sent. Nothing is read or inserted while Secure Input is on, in a
password field or in a password manager. The expansion is pasted through the clipboard marked as transient and
concealed, so clipboard histories skip it, and the person's clipboard is put back right after
([ADR 0025](../decisions/0025-text-snippet-insertion.md)).

## Privileged helper and administrator prompts

The helper (`MacPocketFanHelper`, launch daemon `com.doancan.MacPocket.FanHelper`) runs as root and exposes a
narrow XPC interface (`MacPocketHelperProtocol`): fan status, fan targets, release to macOS, a heartbeat and LAN MAC
discovery. Rules:

- The release helper accepts only a caller signed as MacPocket by the same Apple team (`HelperClientRequirement`),
  and refuses to serve without a team ([ADR 0007](../decisions/0007-release-helper-requires-a-signing-team.md)).
  Only the development build's helper, when built without a team, falls back to the bundle identifier. The helper
  validates each request's arguments.
- It never executes arbitrary commands; each privileged operation is a typed method.
- Fan control has a watchdog: if the app stops sending heartbeats, or the machine
  gets hot, the helper hands control back to macOS.
- New privileged features must validate their own input and add tests.

Everything else that needs root asks for the administrator password through macOS's own prompt, for one fixed
operation at a time: saving `/etc/hosts`, power settings and the Power Schedule through `pmset`, the Maintenance
tasks marked as needing an administrator (one prompt per run), removing an application item in `/Library` or owned
by root, and Disk Cleaner removals of items that need root: a command marked to run as administrator, files the user
cannot remove, and a command shown with an administrator fallback, which asks only if the normal attempt fails.

## Credentials

- AI usage tracking reads existing Claude Code, Codex, Grok and Antigravity sign-ins from the
  macOS Keychain or the tools' own credential files. MacPocket does not create
  accounts, copy tokens elsewhere or write those credentials.
- A GLM (Z.ai) account uses an API key the user types in. MacPocket keeps it in its
  own login Keychain item (service `MacPocket AI Usage`, account = the account's
  identifier; the login Keychain never syncs to iCloud); the settings hold only that identifier, and
  removing the account deletes the item, and so does a settings reset or import that leaves the account out
  ([ADR 0019](../decisions/0019-storing-ai-usage-api-keys-in-the-keychain.md)).
- A Claude profile whose `settings.json` sends Claude Code to Z.ai
  (`ANTHROPIC_BASE_URL`) is neither added nor renewed as a Claude account; only that
  URL is read from the file.
- Accounts are found by folder names and Keychain attributes only; a credential is
  read only to send it to its provider.
- An expired Claude token is renewed by Claude Code itself: MacPocket runs that
  profile's `claude` once with a one-line reply, no user settings and no API keys
  in its environment ([ADR 0017](../decisions/0017-renewing-expired-claude-sessions.md)).
- An expired Antigravity token is renewed with the OAuth client found in the installed
  Antigravity binary; the new access token stays in memory and the Keychain item is never
  written ([ADR 0018](../decisions/0018-antigravity-quota-through-its-own-oauth-client.md)).
- Tokens are held in memory only (for the request, or for a renewed Antigravity token until it
  expires) and are never logged.
- Release signing material (Developer ID certificate, notarization and Sparkle
  keys) exists only as CI secrets.

## Destructive operations

Cleanup, uninstall and file removal show exactly what will be deleted and require
confirmation. Items are classified (safe, review, manual) and anything that cannot
be regenerated is called out. Deletion goes through `FileRemoval` so every path is
checked against protected locations first. A Disk Cleaner row that is Safe because of evidence beyond its own files
(a tool's "unused" answer, a project left alone, a device no longer attached) is decided again right before it is
removed (`SystemDataReproof`): a saved report can be days old, so the row is skipped when its rule no longer holds
or when that cannot be told.

Uninstalling an app and deleting installer files on the Applications page are permanent
([ADR 0008](../decisions/0008-uninstall-deletes-permanently.md)); leftovers move to the Trash, because no
installed app proves whose they are ([ADR 0031](../decisions/0031-application-leftovers-go-to-the-trash.md)).
In an uninstall, an item that needs an administrator is deleted as root after one password prompt. Apps that ship
with macOS (in `/System` or carrying SIP's restricted flag) and MacPocket itself are refused with a typed reason;
a running app or helper stops the removal before anything moves. Every candidate is resolved with `realpath`
and must lie inside an application folder or a Library (`UninstallScope`), so a symlinked folder or `..` in a
path cannot widen the reach. To show sizes, last use and signatures, the Applications page reads Spotlight's
last-used date and checks each bundle's code signature locally; it lists disk images and installer packages in
Downloads and on the Desktop (two levels deep), which macOS may ask the user to allow the first time.

### Extracting archives

RAR archives opened from Finder are untrusted input. macOS's own `bsdtar` reads them in a separate process, into a
temporary folder. Paths and links that lead outside, sizes that do not fit the archive or the disk, and contents that
fail their checksum stop the extraction before anything reaches the destination; nothing there is replaced, and the
archive's quarantine mark is kept on every file
([ADR 0038](../decisions/0038-extracting-rar-archives-from-finder.md)).

### Reading repositories

Features that look inside a person's git repositories (the Developer page's Projects tab, Disk Cleaner's project
rules) use `SafeGit`. A repository's own configuration can name programs git starts, so `SafeGit` refuses, before
git runs, a repository whose configuration sets such a key (filters, hooks named in config, an fsmonitor, a pager,
credential helpers, includes, promisor remotes and the like), one that belongs to another user, one on a volume
that ignores ownership, and one whose configuration cannot be read. Allowed commands run read-only, with no
system configuration, hooks, prompts, optional locks, transports or lazy fetches.

The Projects tab also shows who each repository's next commit is made as: `SafeGit.identity` reads only
`user.email` and `commit.gpgsign`, in one `git config --get-regexp` with a fixed pattern. The email is shown on
screen and kept in memory with the rest of the status; it is never logged, stored or sent anywhere.

## Reporting a vulnerability

See [SECURITY.md](../../SECURITY.md).
