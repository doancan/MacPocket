<p align="center">
  <img src="docs/assets/logo.png" width="128" height="128" alt="MacPocket icon">
</p>

<h1 align="center">MacPocket</h1>

<p align="center">
  <b>Monitor your Mac, maintain it, and discover its hidden settings — in one native app.</b><br>
  System monitoring · power management · cleanup · a toolbox of everyday utilities
</p>

<p align="center">
  <a href="https://github.com/doancan/MacPocket/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/doancan/MacPocket"></a>
  <img alt="Platform" src="https://img.shields.io/badge/macOS-27%2B-black?logo=apple">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-blue">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6-orange?logo=swift">
  <img alt="Languages" src="https://img.shields.io/badge/languages-English%20%C2%B7%20T%C3%BCrk%C3%A7e-lightgrey">
</p>

<p align="center">
  <a href="https://github.com/doancan/MacPocket/releases/latest"><b>Download</b></a> ·
  <a href="https://macpocket.app">Website</a> ·
  <a href="#highlights">Highlights</a> ·
  <a href="#tools">Tools</a> ·
  <a href="#building-from-source">Build</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="docs/README.md">Documentation</a>
</p>

<p align="center">
  <picture>
    <source srcset="docs/assets/overview-en-dark.png" media="(prefers-color-scheme: dark)">
    <img src="docs/assets/overview-en-light.png" width="880" alt="MacPocket overview page with live CPU, memory, disk and network tiles">
  </picture>
</p>

---

## Highlights

- **Live system monitoring** — CPU, RAM, disk, network, sensors and a task manager, with the hottest sensor's trend and the indicators you choose in the menu bar.
- **Flexible menu bar** — combined or separate CPU, GPU, RAM, disk, network (ping, Wi-Fi, VPN), power and sensor items, a drag-and-drop editor and per-module threshold colors.
- **Network overview** — opening Network’s Overview tab measures modem, internet and DNS separately and answers "is it Wi-Fi, the modem, my provider or DNS?" in a sentence, next to the Wi-Fi link, addresses, DNS servers and live traffic. Optional outage notifications and history. Also available as `macpocket-probe connection`.
- **Per-app network traffic** — how much each app is uploading and downloading right now, helper processes folded into their app.
- **Wi-Fi analysis** — signal, noise, BSSID, channel congestion and a channel suggestion for your router.
- **USB & Thunderbolt** — every connected device with its link speed and power, and before you unplug one, the disks, open files, TCP/SSH sessions and display or audio devices that depend on its cable.
- **Disk Manager** — drives, space and cleanup on one page with three tabs. Overview: every drive's free space, connection, SSD health and safe eject. Disk Cleaner: caches, the Trash, developer leftovers and macOS's "System Data" bucket, with simulators, Xcode, package managers, Docker, AI models, logs and project build folders measured individually, classified Safe / Review / Manual, and the exact command shown before anything is deleted. Space Map: a folder map with large, old and duplicate files.
- **Benchmark and stress test** — CPU (EEMBC CoreMark, compression, hashing), GPU (TFLOPS, bandwidth, matrix multiplication), memory (STREAM, latency) and disk (CrystalDiskMark profiles, internal and external drives, with the connection and its bottleneck explained) in standard units with a MacPocket Score, history and comparison; a stress test with live temperature, fan and power, a stability figure and automatic safety stops.
- **App maintenance** — uninstall with leftovers, updates from the App Store, Homebrew and the apps' own feeds.
- **Window switcher** — Alt+Tab-style cards with live previews, independent filters, appearance and release behavior for nine shortcuts, and customizable window actions.
- **Developer page** — Storage Location, Simulators and Projects tabs: tool data on an external drive, simulators by runtime with deep links and push notifications, and every git project's branch, changes and running dev servers.
- **Port manager** — each listening process with its project folder and server kind, an Open button, its network address and a QR code for a phone.
- **SSH manager** — lossless `ssh_config` editing, connection and ProxyJump tests, Terminal / iTerm2 / Ghostty launchers, keys, known hosts, backups and a quick-connect shortcut.
- **AI usage tracking** — session and weekly quotas for multiple Claude, Codex/ChatGPT and Grok accounts, with menu bar indicators, a floating panel and threshold alerts.
- **Internet control** — per-app rules for new connections by signed app identity, using a Network Extension.
- **Hidden settings** — Dock, Finder, screenshot and performance options without the Terminal.
- **Automatic updates** — signed updates from inside the app.
- **Bilingual** — the whole interface in English and Turkish.

See the [feature catalog](docs/features/catalog.md) for the permission each module needs and its known limits.

## Download

Signed and notarized builds are on the [Releases](https://github.com/doancan/MacPocket/releases/latest)
page. Open `MacPocket-<version>-macOS-arm64.dmg` and drag **MacPocket** to **Applications**. A ZIP is also
published for updates and as an alternative download. Requires an Apple Silicon Mac running macOS 26 or later.
New versions install from inside the app (Sparkle).

## Tools

| | Group | Tools |
| :-: | --- | --- |
| 🌐 | **Network** | Overview and connection diagnosis · Network traffic · Wi-Fi analysis · Local network · Speed test · Port manager · Hosts file · Internet control |
| 🖥️ | **System** | USB and Thunderbolt · Hidden settings · Maintenance · Quick actions · Startup items · Power schedule · Menu bar organizer |
| 💽 | **Disk and files** | Drive health and safe eject · Disk Cleaner · Space Map (large, old and duplicate files) · App leftovers · RAR extraction from Finder · File shelf |
| 🧑‍💻 | **Developer** | Storage location · Simulators · Projects |
| 🪟 | **Display** | Display settings (hidden HiDPI modes, refresh rate, mirroring) · Brightness · Screenshot · Screen recording · Grab from screen (text, QR, color) · Screen cleaning |
| ⚡ | **Productivity** | Window switcher · Window layout · Dock previews · Command bar · Clipboard history · Close protection · App freezer · Keep awake |
| 🎧 | **Audio and devices** | Audio output · Audio mixer · Mouse · Trackpad · Bluetooth batteries in the Stats Bar (including Logitech HID++) |
| 🧰 | **Utilities** | Case converter (14 formats) · JSON · Base64 and URL encoding · JWT inspector · SHA-256/512 · UUID v4 · Password and token generator · Unix time · Line diff · QR and Wi-Fi QR |

<p align="center">
  <img src="docs/assets/tools.png" width="880" alt="MacPocket Everyday Tools page showing the case converter">
</p>

## Privacy and permissions

MacPocket works locally, has no account and sends no analytics. Each permission
(Accessibility, Screen Recording, Full Disk Access, Location, Local Network and so
on) is requested only when the feature that needs it is used. Details:
[Security and privacy](docs/architecture/security-and-privacy.md).

## Known limits

The modules' known limits (fan control and battery behavior on MacBooks among them) are listed in the
[feature catalog](docs/features/catalog.md#known-limits). No claim of full feature parity with other window
switchers, monitors or cleaners is made.

## Building from source

Requires an Apple Silicon Mac with the macOS and Xcode versions listed in `Package.swift`. `make build` builds
everything and `make verify` runs every check; the other commands and the development build are in
[Getting started](docs/development/getting-started.md). The running app also
exposes the window switcher to the terminal, for example
`.build/MacPocket.app/Contents/MacOS/MacPocket --switcher list --detailed`.

## Contributing

Contributions are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) and the
[documentation index](docs/README.md). Questions and bug reports: [SUPPORT.md](SUPPORT.md), support is best
effort. Security issues: see [SECURITY.md](SECURITY.md).

## License

MacPocket is released under the [MIT License](LICENSE). Third-party components and
data are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
