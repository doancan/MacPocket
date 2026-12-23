# 0021. Modules that are off disappear and stop loading

Status: Accepted

## Context

Settings › Modules switched 20 modules on and off, and a module that was off stopped its shortcuts and background
services. The rest of the app still showed it: its page stayed in the sidebar and the Tools hub with a "module is
off" placeholder, Overview kept its tile, search and the command bar listed it, and several heavy areas (AI usage,
weather, SSH, Developer, Performance, Ağ Yönetimi, forgotten processes) were not modules at all, so they could not
be turned off. Some of them, and some module services, were created at launch by code that only wanted to read a
value, so turning a module off did not make the app lighter.

## Decision

**What is a module.** Seven areas join the 20 modules: AI Kullanımı, Hava Durumu, SSH Yöneticisi, Geliştirici,
Performans, Ağ Yönetimi and Unutulan süreçler. Each has background work, a large page or memory of its own. The core
app stays on and has no switch: Overview, System monitor, Power, Disk, Applications, the Stats Bar and menu bar
panel, and Settings. Not modules, on purpose:

- USB ve Thunderbolt keeps its state on its page and does nothing in the background.
- The Stats Bar's network reading is the system sampler of the core app; only Ağ Yönetimi's page, the outage log and
  its alerts belong to the module.
- `DeveloperStorageService` stays outside Geliştirici: it keeps moved developer data pointing to its new place
  ([ADR 0014](0014-developer-storage-location.md)), and that must hold while the page is off.

Every module has a category (İzleme, Pencereler ve Dock, Giriş Aygıtları, Pano ve Dosyalar, Ekran ve Ses, Ekran
Yakalama, Ağ, Geliştirici, AI), a symbol, a one-line summary, the permissions it uses (from `PermissionUsageMap`)
and whether it runs in the background. These live in MacPocketCore (`ModuleCatalog.swift`), with the presets
(Her Şey, Temel, Geliştirici) and the pure visibility rules, so they are tested without the app.

**Off means gone.** Each page, tool, catalog entry, search item, command bar entry and Stats Bar item names its
owning modules (`PocketModuleOwnership.swift`). `ModuleVisibility` keeps an item while any owner is on (Fare has two
modules) and an item with no owner always. Lists filter through it; a link inside the app, an App Intent or
`--open-tool` to an item whose owners are all off opens Settings › Modules with the module highlighted instead. When
the page on screen loses its module, the window goes to Overview. `DisabledModuleView` stays only as a fallback for
a page that is reached in another way. The Settings search is that way: a setting on a tool page is found whether or not
its module is on, because people look for a setting by name without knowing the module; its result opens the page
(`PocketNavigation.showingOffModules`), where that view offers to turn the module on. No service is created for it.

**Off means not loaded.** A module's services are created by its start binding in `ModuleLifecycle`, never at
launch or by a view or a menu item that only reads them. Shared code reads them lazily and only for their own
module (`MenuBarSharedThresholds`, the status item, the menu bar settings). Services that are created by their page
track whether they exist (`created`), so stopping a module never creates one. On a stop, a service gives back the
memory it owns: caches, histories, findings, providers and samplers.

**Storage.** Availability stays at `MacPocket.modules.<id>.available`. A missing or unreadable value means on, so
existing installs keep every module, including the seven new ones. The keys use the `MacPocket.` prefix, so settings
import, export and reset carry them unchanged.

## Consequences

- A new page, tool or Stats Bar item must name its owning modules, or it stays visible while its module is off;
  `ModuleNavigationTests` checks every catalog entry resolves and the ownership of the shared ones.
- SSH's configuration model and file watchers live in the vendored SSHConfigKit; turning SSH off stops its
  shortcut, panel and work, but that model is freed only at the next launch.
- A busy module (a recording, a running test, unsaved SSH changes) refuses to stop and says why; a preset applies
  the rest and leaves it on.
- The menu bar tab design is unchanged; a tab or item disappears with its module and comes back in its place.
