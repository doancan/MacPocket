# 0016. One removal path for each kind of developer data

Status: Accepted

## Context

Two pages remove developer data. Disk Cleaner (Disk Manager › Disk Cleaner) measures the "System Data" bucket
row by row and removes rows through one engine: ratings, a re-check right before removal, automation for Safe rows,
and history. The Developer page manages the tools themselves: where their data lives (Storage Location,
[ADR 0014](0014-developer-storage-location.md)), the simulator devices, and the git state of projects.

Before this decision some data could be removed from both pages, each with its own rules:

| Data | Disk Cleaner | Developer | Engine |
| --- | --- | --- | --- |
| Unavailable simulator devices (runtime removed) | `simulator.unavailable`, rated Safe: `simctl delete unavailable` | "Delete Unavailable" button: `simctl delete <udid>` per device | two |
| Data of available simulator devices | `simulator.devices`: `simctl erase all` | per-device Erase and Delete in the device menu | two |
| Old copy of a tool moved to the developer disk | the rows at the tool's default location (DerivedData, npm, Homebrew, Go, Gradle, Hugging Face, Playwright, PyTorch caches), some Safe and so open to automation | "Delete Old Copy", after proving the tool uses the drive's copy | two |

The rest was already removed in one place only:

| Data | Removed in | Developer page |
| --- | --- | --- |
| Simulator runtimes, simulator caches, device support files, SwiftUI preview devices | Disk Cleaner | – |
| Xcode DerivedData, compilation cache, superseded archives | Disk Cleaner | Storage Location moves them; it does not delete them |
| Project build folders, including those of quiet projects and merged, clean worktrees | Disk Cleaner (Projects tab) | Projects shows each project's build size, read from Disk Cleaner's last scan |
| Docker, toolchains, package and app caches, logs | Disk Cleaner | Storage Location only explains Docker's own setting |
| Merged worktrees themselves | nowhere: MacPocket never removes a checkout | Projects copies the `git worktree remove` command |
| Moved tool settings | – | Storage Location's Undo and Undo All restore settings; they delete nothing |

## Decision

Each kind of data has exactly one removal path. The other page shows the same data, measured from the same source,
and links to that path.

**Disk Cleaner removes disposable data**: everything a tool rebuilds or downloads again, rated and re-checked by
one engine, with automation and history. This now includes unavailable simulator devices: the Developer page's
"Delete Unavailable" button is gone. Its place in the Simulators heading is a link, "Unavailable (N)", that opens
Disk Cleaner searched to that row; an unavailable device's menu offers the same link instead of "Delete Device".
The row is listed at any size, since it is the only way MacPocket removes these devices. It is confirmed by hand,
never automated: installing the runtime again would make the devices usable with their app data, so the
confirmation names the devices whose data is lost. The command is `simctl delete unavailable`, Apple's own rule for
unavailable devices, so a device that became unavailable after the scan is removed too; the confirmation shows the
command before it runs.

**The Developer page removes what is state, not cache**:

- *Simulator devices.* Erasing or deleting a device is a device action, chosen one device at a time with its
  name and size in the confirmation. Disk Cleaner keeps measuring the devices' data, so its totals stay true, but
  the row is shown only, with "Open in Simulators". The "erase every simulator" command is removed.
- *Old copies of moved tools.* Storage Location deletes an old copy only after proving the tool uses the drive's
  copy, and its undo relies on the copy being kept until then; after a fallback the old folder may hold the only
  copy of new data. While a record entry keeps an old location (the old copy was not deleted, or the tool fell
  back to it since the move, and the setting was not changed outside MacPocket), every Disk Cleaner row that is,
  holds or sits inside it is shown only, with "Open in Storage Location". Both builds' records are read, because
  both write the same settings. A record that exists but cannot be read keeps every location a tool can be moved
  from: without it nobody can tell which of them holds an old copy.

The rewrite to "shown only" is one function (`SystemDataDeveloperManaged.shownOnly`) used by the scan and by a
restored saved report, so a report written before this decision cannot bring back a removable row. Removing,
archiving and compressing read the old copies again at that moment and refuse a row that reaches one, because a
tool may have been moved after the scan.

The Projects tab keeps showing build sizes from Disk Cleaner's scan and links to Disk Cleaner's Projects tab
searched to that project. Its merged-worktree badge and copied `git worktree remove` command stay: they concern
the checkout, which MacPocket never removes, not the build folders Disk Cleaner removes.

## Consequences

- One sentence answers "where do I free this space?" for every kind of developer data, and no rule exists twice.
- Disk Cleaner's automation and Free Up never touch simulator device data or a kept old copy; their sizes still
  count in the totals and are shown with the page that removes them.
- While a Storage Location record cannot be read, Disk Cleaner offers none of the movable tools' default folders;
  the Storage Location page reports the error.
- After a fallback, the old location is offered by neither page: Storage Location asks the person to look through
  it in Finder, because it may hold data that exists nowhere else.
- Disk Cleaner measures the tools' default locations. After a move it does not follow the new location on the
  drive except for the Xcode compilation cache, which it already reads from Xcode's setting.
- The Developer page's merged-worktree check and Disk Cleaner's quiet-project check read git separately: the first
  lists merged branches, the second also requires a clean worktree before a build folder counts as unused. They
  answer different questions and neither deletes the checkout.
