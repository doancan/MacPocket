# Feature catalog

What each module does today, the permission it needs, and its known limits. The
source of truth for behavior is the code and its tests; this page is the map.

## Modules

Settings › Modules switches 27 modules on and off, grouped by category, each with its summary, the permissions it
uses and whether it runs in the background. A module that is off disappears from the whole app (sidebar, Tools hub,
search, command bar, Overview, Stats Bar, main menu) and is not loaded: its shortcuts are unregistered and its
services are not created, or are stopped and give back their memory. Links and App Intents to it open
Settings › Modules with the module highlighted. Presets switch many at once and can be undone in one step: Her Şey
(everything), Temel (monitoring, clipboard and files, windows and Dock) and Geliştirici (Temel plus developer,
network and AI). Overview, System monitor, Power, Disk, Applications, the Stats Bar and Settings are always on
([ADR 0021](../decisions/0021-modules-that-are-off-disappear-and-stop-loading.md)). Settings › General › About shows what
MacPocket itself uses: its memory footprint, its processor use averaged since launch and how many modules are on.

| Category | Modules |
| --- | --- |
| İzleme | Bluetooth Pilleri, Hava Durumu, Performans, Unutulan süreçler |
| Pencereler ve Dock | Menü Çubuğu Düzenleyici, Pencere Geçişi, Pencere Yerleşimi, Kapatma Koruması, Uygulama Dondurucu, Dock Önizlemeleri |
| Giriş Aygıtları | Fare Tuşları, Fare Kaydırma ve İmleç, Trackpad, Komut Çubuğu |
| Pano ve Dosyalar | Pano Geçmişi, Dosya Rafı, Metin Kısayolları |
| Ekran ve Ses | Ekran ve Gece Modu, Ses Çıkışı, Ses Mikseri |
| Ekran Yakalama | Ekrandan Al, Ekran Görüntüsü, Ekran Kaydı |
| Ağ | SSH Yöneticisi, Ağ Yönetimi |
| Geliştirici | Geliştirici |
| AI | AI Kullanımı |

## Monitoring and power

| Module | Description | Needs |
| --- | --- | --- |
| Overview | Twelve tiles: CPU (per-core load, performance and efficiency cores colored apart), GPU, memory, disk (fullness ring colored by level, live read and write), network (download blue and upload orange side by side, the same pair on every page, session totals), connection (link, internet, VPN, Wi-Fi signal), power and heat (hottest sensor, fans, battery, power draw), system (one health verdict shared with the menu bar), Keep Awake (also shows other apps holding the Mac awake), clipboard history, applications and quick settings (stats bar modules, hidden files, window layout, quick actions). Reading tiles open their page, controls act in place, and a tile says when a reading failed, monitoring is paused or readings stopped | – |
| System monitor | Tabs: Overview (memory and swap with what to do under pressure, disk, thermal state, sensors), Compute (CPU and GPU history, load per core, GPU and Metal counters), Task Manager (moved here from Tools; groups processes by application, lists root's and other accounts' processes under System without their usage, which macOS withholds, shows each process's type, shows memory growth and, as an optional column, each process’s working folder; Quit asks an app to quit so it can offer to save, Force Quit ends it at once; Notify When Finished posts a notification when a chosen process exits). Network, uptime | – |
| Sensors and fans | Hottest-sensor trend; fan profiles (a manual one is applied again at launch) with automatic hand-back to macOS; the menu bar panel and Overview say when the fans are set manually, with a button to return them to the system | Helper (root, one-time install) |
| Security status | Tools › System: FileVault, System Integrity Protection, Gatekeeper, the firewall and its stealth mode, automatic updates, the XProtect version and its age, Remote Login, Screen Sharing, Remote Management, File Sharing, Time Machine (destination, automatic backups, age of the last backup; no destination is reported as such) and MacPocket's helper, each good, needs attention or unknown with one line on what it means. Read with macOS's own tools, without root; a row that needs attention opens its System Settings pane, nothing is changed. Refreshes on open and with Refresh | Full Disk Access for the age of the last backup |
| Power center | Power source, battery health and details, power schedule | – |
| Menu bar | Combined or separate CPU, GPU, RAM, disk, network (ping, Wi-Fi, VPN), power and sensor items; drag-and-drop editor, per-module thresholds; per item: any mix of icon, label and value (following the style until chosen; a graph, gauge, bar, pie, ring or cores graphic takes the icon's place), symbols drawn at the menu bar font's size like macOS's own items, icon before or after, its own SF Symbol (searchable grouped picker, module suggestions, any typed name that exists) and short label (up to 6 characters), compact spacing with narrow digits, network speeds in bytes or bits, shown always, only while active (network or disk above 64 KB/s) or only past the warning threshold (hidden after 10 s; one item always stays without the grouped icon), and one item's look applied to all; icons-only mode (items and panel tabs), a custom grouped symbol, and panel options (tab style, height, opening tab, visible tabs). Modules whose page has its own alert level (AI usage, Bluetooth batteries) take their colors from it. Bluetooth batteries live entirely in the Stats Bar: battery levels of connected accessories (including Logitech HID++ devices and AirPods left, right and case), the lowest or a chosen accessory in the menu bar with a charging bolt, per-accessory hiding, and the low-battery alert and its threshold. While monitoring is paused, items that show live readings are dimmed. Right-clicking an item opens a menu that also pauses or resumes monitoring and opens that item’s options. Popovers add detail beside the item: the Power popover shows battery maximum capacity and cycle count on laptops; the Network popover shows the Wi-Fi network name (with Location access), channel, band and link rate, and, when turned on, the public IP address from api.ipify.org; the Disk popover lists the processes reading and writing the most (the user's own processes: macOS withholds system processes' disk use). Settings › Monitoring can send a notification, at most once an hour, when the hottest sensor (or the Power item's sensor, when it shows a temperature) reaches the critical temperature | Input Monitoring (Bluetooth: Logitech only) |
| Menu bar organizer | Three groups per app: visible, hidden (shown while expanded) and always hidden (only opened from MacPocket's list). An optional control item (eye, ellipsis, chevron or dot symbol, hidden-icon count) toggles on click and lists every item on right click; a global shortcut, "Show All Temporarily" and the menu bar panel's list work without it. Revealed icons hide again after 5 s to 1 min (or never), the collapsed choice survives relaunch, and opening a hidden item reveals it only for that delay. Items are reordered on the real menu bar (drag on macOS 27, move buttons, VoiceOver actions) by a synthetic ⌘-drag that restores the pointer and checks the result. Limits: hiding is per app; Apple items and MacPocket can't be hidden; while any app is hidden macOS also hides some system indicators (Focus, Live Activities) | Accessibility |
| Weather | Temperature and forecast panel in the menu bar | – |
| Keep awake | Prevent sleep manually or conditionally (power source, apps, schedule). The Power page and the menu bar share one control: the same durations, +15 min and +1 hr to extend a running timed session in place (Overview too), and a display choice that applies to the running session, "until a time of day", battery protection, a menu bar item with a choice of symbol and right-click toggle, optionally resuming the last session (same settings, the time left) after a quit or restart, and Shortcuts actions to start it (for a number of minutes or until stopped) and stop it. Turning the display off when idle warns, with a button to release it, while the display is held | – |
| Benchmark | CPU (CoreMark, LZFSE, SHA-256; single and all cores), GPU (FP32/FP16 TFLOPS, bandwidth, SGEMM), memory (STREAM, latency) and disk (CrystalDiskMark profiles on the internal and any external drives) in standard units, with a MacPocket Score, history and comparison. Each drive's connection (Thunderbolt/USB, enclosure, negotiated vs supported PCIe link, theoretical ceiling) and bottleneck is shown. Also `macpocket-probe benchmark` and `disk-connection` | Removable Volumes (asked the first time an external drive is tested); the disk test writes a temporary file of up to 4 GiB to each chosen volume |
| Forgotten processes | Finds work nobody looks at that keeps a core busy (booted simulators, headless browsers, dev servers, build daemons, Jupyter kernels, local model servers, container engines) and names it in Task Manager, on Overview, in the menu bar panel and in a notification. Notifies by default; automatic stopping is opt-in per category and announced first, and some kinds always ask ([ADR 0010](../decisions/0010-forgotten-processes.md)) | – |
| Stress test | Sustained CPU, GPU and memory load with live rates, temperature, fan and power, a stability figure and automatic stops on critical heat, memory pressure or low battery. Also `macpocket-probe stress`. The memory check covers only the allocated memory and is not a memtest | – |

## Network

All network tools live on one page with tabs.

| Tool | Description | Needs |
| --- | --- | --- |
| Overview | The tab Network opens on. Measures modem, internet and DNS separately and states where the problem is, by itself on the first visit of a session, when the last result is older than 5 minutes and on another network; shows the link (Wi-Fi network, channel, signal and rate, or Ethernet), local and public IP address (public only when asked for), router, DNS servers, live download and upload with a short history, quick links to the other tools, and optional outage notifications and history (with notifications on, a reachability check also notices "Wi-Fi joined, internet down"; sleep and wake are not outages) | – |
| Network traffic | Per-app upload and download, helper processes grouped under their app; traffic between programs on this Mac (loopback) is left out | – |
| Wi-Fi analysis | Signal, noise, BSSID, channel congestion, channel suggestion | Location (macOS requirement for SSIDs) |
| Local network | Device discovery with manufacturer lookup from offline databases; new-device notifications count each network separately (its first scan is the baseline) and unnamed devices unseen for 30 days are forgotten | Local Network; Helper for MAC discovery |
| Speed test | Download and upload measurement | – |
| Port manager | Listening ports and owning processes, with each process's project folder and the server it runs (Vite, Next.js, Rails, Ollama and others). Page servers get an Open button; a server reachable from the network shows its address on the network and a QR code. Stopping checks that the PID still belongs to the same process and says what stops with it (a container engine's containers, a loaded model). A port Docker Desktop or OrbStack holds for a container is listed under that container (name, compose project, image, engine, from one bounded `docker ps` per refresh); its Stop and Restart act on the container only, after a confirmation, and stopping the whole engine moves to the context menu. When docker is missing or does not answer, the engine's own row stays | – |
| Hosts file | Edit `/etc/hosts`; unsaved edits survive switching tabs, and saving never overwrites lines another app added after the page read the file (it asks to load them or save over them) | Administrator approval on save |
| Internet control | Per-app rules for new connections by signed app identity | Network Extension approval |
| SSH manager | Lossless `ssh_config` editing, connection and ProxyJump tests, keys, known hosts, backups, quick-connect shortcut, full SSH backup and restore to a new Mac (config, Include files, keys, known_hosts) with a verification report, permission check and fix | Automation (for the chosen terminal) |

## Disk and files

| Tool | Description | Needs |
| --- | --- | --- |
| Disk Manager | One page for drives and space. **Overview:** every drive with free space, connection and bottleneck, SSD health (NVMe SMART: wear, data written, temperature, errors), safe eject with the apps holding a drive, and the startup disk's categories. **Disk Cleaner:** caches, logs, the Trash, developer leftovers and the "System Data" bucket item by item, classified Safe / Review / Manual with the exact command shown before deletion; tabs for items, project build folders, history and automation. It removes every kind of disposable data; simulator device data and the old copies Storage Location keeps are shown with their size and a link to the Developer page, which removes them ([ADR 0016](../decisions/0016-one-removal-path-per-developer-data.md)). **Space Map:** one scan of a folder or drive feeds a treemap and lists of large, folder, old and duplicate (SHA-256) files, with one selection and one removal tray | Full Disk Access for protected areas |
| Applications | A summary (app count and total size, updates, apps unused for 90 days, leftovers and installer files in Downloads and on the Desktop, each with a review and a primary action) and a manager: Uninstaller, Updater and Leftovers sections; filters with counts (all, unused, suspicious signature, selected, store, vendor), search and sort by name, size or last use; a checklist that removes the ticked apps and everything their bundle IDs prove is theirs; folders matched only by name, and data another copy of the same app uses, are listed in the plan but never removed unasked. Removal is permanent, except leftovers, which go to the Trash ([ADR 0031](../decisions/0031-application-leftovers-go-to-the-trash.md)). Sizes are measured in parallel and cached until a bundle changes | Administrator password for items in /Library or owned by root; Downloads and Desktop access for installer files |
| USB & Thunderbolt | Connected USB devices and Thunderbolt ports with their link speed and allotted power, and a warning when storage runs at USB 2 speed. Selecting a device or port opens **What happens if I unplug it?**: the disks, open files, network sessions and displays that depend on its cable, with eject handed to Disk Manager. Updates on plug and unplug without polling | – |

## Developer

| Tool | Description | Needs |
| --- | --- | --- |
| Developer | One page for everyday developer tools, one tab per job: **Storage Location**, **Simulators**, **Projects**, **Containers**, **Toolchain** and **Homebrew** | – |
| Storage Location | Moves Xcode DerivedData, archives and compilation cache, Go, npm, Homebrew, Hugging Face, Ollama, Playwright, PyTorch and Gradle data to one external APFS drive through each tool's own setting; falls back to the internal disk while the drive is unplugged and back again when it returns; Undo All restores every old setting. The old copy left on the internal disk is deleted only here, once the tool demonstrably uses the drive's copy. Docker is a guided step. Not moved: pnpm store, uv cache, conda packages and simulator devices ([ADR 0014](../decisions/0014-developer-storage-location.md)) | Removable Volumes for the write speed check |
| Simulators | iOS, watchOS, tvOS and visionOS simulators grouped by runtime with their data size: boot and shut down, open a deep link, send a push notification, open an app's data folder, reset privacy permissions, a clean status bar for screenshots, a screenshot or a screen recording saved to the Desktop (stopped with SIGINT so simctl finishes the movie; 30-minute limit; stopped when MacPocket quits), light or dark appearance, a simulated location, and erase or delete one device at a time. Unavailable devices (runtime removed) are removed in Disk Cleaner; the tab links to that row | Xcode |
| Projects | Every git repository under the usual project folders and the folders the person added (each shown missing, unreadable or followed when it is a symlink): branch, ahead/behind, changes, branches not on any remote, stashes and merged worktrees (with the `git worktree remove` command to copy), build folder sizes from Disk Cleaner's last scan with a link to its Projects tab, the commit email and whether commits are signed (`user.email` and `commit.gpgsign` only), and the development servers running now with their local and network addresses; a server can be stopped after a confirmation, the same checked way as Network › Ports. Nothing is removed here | – |
| Containers | The containers of the engine the `docker` command line tool points at (Docker Desktop, OrbStack, Colima), grouped by compose project (`com.docker.compose.project`) with standalone ones last: state (running, unhealthy, paused, restarting, exited), image, published ports, CPU and memory from `docker stats --no-stream`. Start, Stop and Restart per container and for a whole compose project (`docker start|stop|restart` with the listed container IDs; Stop and Restart are confirmed first), Recent Logs shows the last 200 lines (`docker logs --tail 200`, standard output and error together, read-only) and published TCP ports open in the browser. When docker is missing or the engine is not running it says so, and opens Docker Desktop or OrbStack and waits for it. Nothing is removed here: images and volumes are cleaned in Disk Cleaner ([ADR 0016](../decisions/0016-one-removal-path-per-developer-data.md)) | Docker Desktop, OrbStack or Colima |
| Toolchain | Installed Xcodes with version, build and size, the folder `xcode-select` points at, the command line tools, the selected compiler's `swift --version`, and a copy-only `sudo xcode-select -s` command (MacPocket never runs sudo). The PATH a new login shell gets, worked out from `/etc/paths`, `/etc/paths.d` and the shell's start-up files read as text, never run: repeats and missing folders are marked, lines only running could explain are listed, and swift, git, node, python3, ruby and java are resolved along it. Homebrew, nvm, asdf, mise, pyenv and rbenv are detected by their files | – |
| Homebrew | Homebrew without a terminal, in six sections that open where you left off. **Overview:** brew version, last `brew update`, outdated count with Upgrade All, the last `brew doctor` result, space `brew cleanup` would free, services running or failed and automatic update status at a glance, with package counts, standalone formulae (`brew leaves`), the download cache, maintenance (update, Doctor with repairs run in place (link, install, reinstall, the command line tools installer) and other suggested commands to copy, cleanup and autoremove after a dry run) and a Brewfile export (`brew bundle dump`). **Discover:** the 50 most installed formulae and the 50 most installed casks of the last 30, 90 or 365 days (a period menu next to the filter, remembered) from formulae.brew.sh (cached for a day per period, shown offline from the cache), each with its description, a Formula or Cask badge, install count, an Installed or Update Available badge and Install or Update in the row; a formula/cask filter and `brew search` from a search field in the page; details from `brew info` (description, version, homepage, dependencies, caveats); copy the install command, open the homepage or the formulae.brew.sh page. Homebrew has no categories, so none are shown. **Updates:** outdated formulae and casks with installed and latest version (the new one in an accent capsule), casks that update themselves included, casks without a version left out and counted, pinned ones marked and skipped, Upgrade per package or Upgrade All for exactly the listed set; automatic updates for chosen packages, daily or weekly, skipping pinned packages, open apps, steps that need a password and MacPocket itself, with a history of runs and an optional notification ([ADR 0028](../decisions/0028-unattended-homebrew-updates.md)). **Installed:** a table of formulae and casks with a search field in the page, requested, dependency or standalone filter, description, details in the inspector, homepage, pin and unpin, automatic updates, and removal that first asks `brew uses --installed --recursive` and refuses when installed packages need it. **Services:** a table with status, start, stop and restart. **Configuration:** `brew config`, Homebrew settings (auto-update and its interval, cleanup after install and cache age, setting hints, the cask app folder, analytics) written to `~/.homebrew/brew.env` only after the line is shown, taps added and removed, and a check of the login shell's PATH with the `brew shellenv` line to copy. One change at a time with its progress, a sentence on how it ended and brew's output under Details, and a Stop button; a step that needs an administrator password asks in MacPocket through Homebrew's askpass, for changes the person started only ([ADR 0022](../decisions/0022-running-homebrew-commands.md)) | Homebrew |

## Productivity

| Tool | Description | Needs |
| --- | --- | --- |
| Window switcher | Alt+Tab-style switcher with live previews, per-shortcut filters, appearance and release behavior, window actions, CLI control | Accessibility, Screen Recording |
| Window layout | Snap the focused window to halves, quarters and thirds by shortcut; exact sizes (1280 × 800, 1440 × 900, 1920 × 1080 or your own, in points) with their own shortcuts, keeping the top-left corner or centered | Accessibility |
| Clipboard history | Searchable history with preview. Recording pauses for 15 minutes, 1 hour or the next copy from the page, the menu bar list, the panel or Shortcuts. Copied keys and tokens (GitHub, OpenAI, Anthropic, AWS, Slack, JSON Web Tokens, private keys, `.env` secrets) are shown masked, kept only in memory and removed after 2 minutes; one setting turns this off | – |
| Command bar | Global search over pages and tools | – |
| Keyboard shortcuts | Settings › Shortcuts lists every shortcut that works everywhere, as registered right now, grouped by the tool that sets it with a way there, and marks keys two MacPocket shortcuts share, a macOS shortcut already uses (`AppleSymbolicHotKeys`) or macOS refused; then the main window's menu shortcuts, from the same table the menus use | – |
| Quick actions | Common Finder and system actions in one place | Automation |
| Close protection | Require a hold or a double press before ⌘Q or ⌘W reaches the app. Close behavior: chosen apps quit when their last window is closed (after a short wait and a recount; minimized windows and windows on other Spaces count, panels and sheets do not; not in the first seconds after the app starts; the app may still ask to save). Finder, MacPocket and menu bar or background apps are never quit | Accessibility |
| Text snippets | Off until turned on. Typing a trigger (`;mail`) anywhere replaces it with its text, pasted with the clipboard put back afterwards; `{date}` in the app's language, `{time}` (24-hour), `{clipboard}` and `{cursor}`. Triggers are case-sensitive, at least two characters, unique, and none may sit inside another; the longest trigger ending the text wins. Never acts while Secure Input is on, in a password field, in password managers or in excluded apps (tool-wide or per snippet). List with search, editor, a try-it field that works without permission, usage counts, JSON import and export; snippets are in `text-snippets.json`, not in the settings export ([ADR 0025](../decisions/0025-text-snippet-insertion.md)) | Accessibility |
| App freezer | Pause chosen background apps, helper processes included, until they come forward or are thawed | – |
| Dock previews, file shelf | Window previews on the Dock in three sizes, sorted by recent use, name or opening order, with keyboard (1–9, ⌘W, M) and middle-click actions and app actions (new window, hide, quit, exclude); drag-and-drop shelf | Accessibility, Screen Recording |

## Display, audio and devices

| Tool | Description | Needs |
| --- | --- | --- |
| Display settings | Hidden HiDPI modes, refresh rate, mirroring; brightness control | – |
| Screenshot and recording | Region, window and scrolling capture; screen recording with optional microphone | Screen Recording, Microphone |
| Grab from screen | Read on-screen text, decode QR codes, pick colors as HEX, RGB, HSL or SwiftUI | Screen Recording |
| Audio output and mixer | Output selection; preferred output and microphone order followed when devices connect or disconnect, and microphones never to use; per-app volume; a microphone mute for the default input (global shortcut, button, Shortcuts action, optional menu bar indicator while muted) that uses the device's mute control or else sets its input volume to zero, follows a change of default input, and restores the device when the module stops, on quit and after a crash; optionally quitting Apple Music when macOS opens it by itself (play key, headphones, Bluetooth), recognized by the absence of a click or key press around the launch ([ADR 0024](../decisions/0024-recognizing-unrequested-music-launches.md)) | Audio capture |
| Mouse | Scroll direction chosen apart for trackpads and mice (Magic Mouse counts as a mouse), see [ADR 0023](../decisions/0023-scroll-direction-per-device.md); button remapping (Mission Control, tabs, media keys, middle click and ⌥-click; previous/next tab and left/right sidebar, found in the frontmost app's menus, see [ADR 0011](../decisions/0011-app-commands-from-the-menu-bar.md)), an optional double-click filter for worn buttons (mice only), per-axis scroll speed with ⌥ and ⇧ modifiers, pointer speed and acceleration off | Accessibility (buttons and scrolling) |
| Trackpad | Its own scroll direction, apart from the mouse's (the same setting as on the Mouse page, [ADR 0023](../decisions/0023-scroll-direction-per-device.md)); actions for three- and four-finger taps (middle click by default), two-finger rotation steps, two- or three-finger pinch, four-finger left/right swipes or half taps; each gesture off until turned on, per-app profiles and excluded apps, warnings when a system gesture or the Window Switcher uses the same motion, optionally holding back macOS’s own zoom and Spaces swipe where the motion is assigned, pause for a while (also from Shortcuts), optional haptic feedback, pinch and swipe distances, recommended settings and reset with undo, a profile overview with copying, previews of the menu command a tab or sidebar action runs in an open app, JSON import and export, see [ADR 0012](../decisions/0012-trackpad-gesture-slots.md) and [ADR 0013](../decisions/0013-holding-back-system-trackpad-gestures.md) | Accessibility |
| Night mode | Sunrise/sunset schedule | Location |

## Utilities

Offline helpers in Tools: case converter (14 formats, Turkish and English casing
rules), JSON format and minify, Base64 and URL encoding, JWT inspection, SHA-256 and
SHA-512, UUID v4, secure password and token generator, Unix time, line diff, and
QR / Wi-Fi QR with PNG export.

## AI usage tracking

Tracks session and weekly quotas for Claude, Codex/ChatGPT, Grok, Antigravity and GLM (Z.ai
coding plan) accounts, with several accounts per provider, menu bar indicators, a floating
panel, threshold alerts and an optional notice when a critical limit resets. Each limit
shows the time until it resets and whether the average pace so far lasts until then. Quotas are read again
right after a limit resets and within a minute or two of a network failure; each account's reading shows as soon as
it arrives. Every limit a provider
reports (session, weekly, weekly per model, each Antigravity model group) and every account can be kept off the
menu bar item, off the panels (popover, floating panel, overview) or both, by right-clicking it or from Customize
Limits; new limits show everywhere, and hidden ones stay listed under Hidden Limits on the page. Each account's
menu bar value shows its most used visible limit or a pinned one. Hidden limits alert only when asked to
([ADR 0027](../decisions/0027-ai-usage-limit-placement.md)). MacPocket reads sign-ins that the provider CLIs already created (Keychain or
their credential files) and sends the token only to that provider's usage endpoint.
Each Claude profile uses its own configuration directory. Signed-in Claude profiles and
Codex homes are added automatically, and an expired Claude session is renewed by running
that profile's Claude Code once ([ADR 0017](../decisions/0017-renewing-expired-claude-sessions.md)). A signed-in
Antigravity account is added too; its 5-hour and weekly limits per model group are read with Antigravity's own
sign-in, renewed in memory when expired ([ADR 0018](../decisions/0018-antigravity-quota-through-its-own-oauth-client.md)). A GLM
account uses an API key the user enters, kept in the Keychain
([ADR 0019](../decisions/0019-storing-ai-usage-api-keys-in-the-keychain.md)). See
[Security and privacy](../architecture/security-and-privacy.md).

## Known limits

- Fan control, battery charge limiting and battery hardware behavior are developed
  and verified on a desktop Mac; they are not validated on MacBook hardware.
- Advanced power automation is incomplete.
- Internet control needs the user to approve the system extension; enforcement on
  a clean install has not been signed off end to end.
- Physical keyboard and trackpad acceptance of the window switcher (haptics,
  gestures) depends on attached hardware and is checked manually.
- Saving the hosts file requires administrator approval from macOS.
