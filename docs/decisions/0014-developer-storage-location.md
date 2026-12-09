# 0014. Developer storage location

Status: Accepted

## Context

Developer tools fill the internal disk with data they can rebuild or that is rarely read: Xcode's DerivedData,
archives and compilation cache, package and model caches, browser builds for test runners. A fast external drive
often sits next to the Mac with plenty of room. The App Store solves the same problem for large apps with one
choice ("download to a separate disk"); developers get nothing comparable and fall back to symlinks, which break
silently when the drive is unplugged, confuse tools that resolve paths, and are hard to undo.

Each of these tools already has its own documented way to choose where it writes:

- Xcode reads `IDECustomDerivedDataLocation`, `IDECustomDistributionArchivesLocation` and
  `IDECustomCompilationCacheLocation` from the `com.apple.dt.Xcode` preferences. Xcode rewrites its preferences when
  it quits, so a value written while it runs is lost.
- Go reads `GOCACHE` and `GOMODCACHE` from its own environment file, written with `go env -w`.
- npm reads `cache=` from `~/.npmrc`.
- Homebrew, Hugging Face, Ollama, Playwright, PyTorch and Gradle read environment variables (`HOMEBREW_CACHE`,
  `HF_HUB_CACHE`, `OLLAMA_MODELS`, `PLAYWRIGHT_BROWSERS_PATH`, `TORCH_HOME`, `GRADLE_USER_HOME`). Terminal
  sessions get them from the shell; apps started from the Dock or at login get them only from launchd
  (`launchctl setenv`).
- Docker Desktop keeps its disk image location in a settings file without a documented key; the supported way to
  change it is Settings › Resources › Advanced.

## Decision

MacPocket offers one place to choose an external volume for developer data, and moves each supported tool there
through **that tool's own setting**. It never creates symlinks.

### What moves and how

| Tool | Setting written |
| --- | --- |
| Xcode DerivedData, Archives, Compilation Cache | `defaults` keys above, only while Xcode is not running, read back after writing |
| Go build cache, module cache | `go env -w GOCACHE=…` / `GOMODCACHE=…`; revert with `go env -u` |
| npm cache | the `cache=` line in `~/.npmrc`; other lines are kept byte for byte |
| Homebrew, Hugging Face hub, Ollama models, Playwright browsers, PyTorch, Gradle | environment variables, delivered twice: a launchd login job in `~/Library/LaunchAgents` that runs `launchctl setenv` at login, and a block between marker lines in `~/.zshenv` |
| Docker Desktop | not written. MacPocket shows the disk image size, opens Docker's settings and explains the step |

Data goes to `<volume>/MacPocket Developer/<tool>`. The environment block and the login job export a variable
only if that folder exists, so a shell or app started while the drive is away uses the tool's default without
MacPocket running. A file MacPocket edits that is a symlink (dotfiles) is edited at its target; permissions are kept;
contents are never logged. A `~/.zshenv` that MacPocket created and that is empty after undo is removed.

The release and development builds keep separate records but write the same global settings. A build refuses to
change locations while the other build's record has entries, and says which build manages them.

### Not moved

- **pnpm store, uv cache, conda packages.** They hard-link or clone into projects; on another volume every install
  becomes a full copy, which costs more space than it saves.
- **Simulator devices and device support files.** No setting exists; only a symlink would work.
- **Docker's disk image** automatically (see above).

### The volume

Only a local, writable, external APFS volume that is not a Time Machine destination and not a disk image qualifies.
exFAT, FAT and network volumes are refused with the reason (no hard links, clones or Unix permissions; network
volumes disappear without notice). The volume is identified by its UUID, never by its name; the mount path is looked
up from the UUID each time, and a write is refused if the destination is not on that volume (a leftover plain
folder under `/Volumes`). Before a move, free space must be at least twice the data being copied. A short
sequential write measurement (256 MB, removed right after; run once per drive when the Storage Location page
shows it, never in the background) classifies the drive; below 300 MB/s MacPocket recommends moving only archives and
download caches, not DerivedData or the compilation cache.

### Moving

1. The owning tools must not be running (Xcode and `xcodebuild` for Xcode; `go`, `npm`, `brew`, `ollama`,
   `gradle` for theirs). The check reuses `BuildActivity`'s process listing. Xcode's build services are not
   counted: Xcode Service keeps them alive long after Xcode quits, and a build they run mid-copy changes the
   source, which the copy check catches. The check runs again right before the switch and before a deletion.
2. Data the tool cannot rebuild cheaply (Archives, Ollama and Hugging Face models, PyTorch, Playwright, Gradle,
   Go modules) is copied with `ditto --norsrc --extattr --acl --qtn` into a `.partial` folder, verified by file
   count and logical bytes, and only then renamed into place. Plain `ditto` would merge regular files named `._*`
   (Playwright's Core ML bundles ship `._metadata.json`) into their neighbours as AppleDouble metadata; this mode
   copies every name and keeps hard links, permissions, ACLs and extended attributes, leaving out only resource
   forks and Finder info. A failed verification names the first differing path, and a failed copy removes the
   partial copy and the folders it created on the volume. Rebuildable caches (DerivedData, Compilation Cache, Go
   build cache, npm and Homebrew caches) can instead be switched without copying. A source with any part that
   cannot be read is not copied.
   On the volume no link is followed: each folder down to the tool's folder is created one at a time and must be
   a real folder on that volume; the speed measurement uses a uniquely named file opened with `O_EXCL` and
   `O_NOFOLLOW` and checked to be a regular file on the volume.
3. The record is written with the old value **before** the setting changes, then marked applied once the setting
   reads back with the new value. A crash in between is visible on the next launch and resolved by reading the
   setting. A switch that fails, or does not read back, writes the old value back and drops the entry; if even
   that fails the entry stays and the next reconcile settles it.
4. The old copy is removed only after the person confirms, through `FileRemoval`: rebuildable caches are deleted,
   anything else goes to the Trash. It is offered only while the tool uses the volume and never fell back since
   the move, because during a fallback the tool wrote to the old location and that data exists nowhere else. For
   Gradle only its caches are removed; `gradle.properties` and init scripts stay in the original folder. Right
   before deleting, the setting must read back the volume path, the volume copy must be there, and a copied old
   location must still match the fingerprint verified at the move; anything else keeps both copies and says why.
   The confirmation names what is lost per tool (for Archives: the dSYMs, so old crash reports cannot be
   symbolicated, once the drive is gone).
   Until then Disk Cleaner shows the old copy's rows without offering them and links here
   ([ADR 0016](0016-one-removal-path-per-developer-data.md)).
5. Every operation reports each tool as done, skipped with a reason, or failed with a reason. The page shows
   these, and the last 200 are kept in `developer-storage-history.json` next to the record.

Moves, undo, deletions and following the volume run one at a time, so a mount event in the middle of a move
cannot read a half-changed state. A setting that cannot be read is reported and left alone, never taken for
"not set". A tool whose variable the person sets in their own shell files (`~/.zshrc` and the like) is not
offered: that assignment would win over MacPocket's block in their shells. The same holds for the variables that
move a tool's default location while its setting is unset (`HF_HOME`, `XDG_CACHE_HOME`, `GOPATH`), and a shell file
that exists but cannot be read blocks every tool it could affect. Shell files are only read, never written. The
value shown is taken from plain `export NAME=value` lines; an assignment inside a multi-line `if … fi` block is
read as if it always ran, so the shown folder may be wrong there, while the tool stays blocked either way.

### Unplugging

MacPocket observes mounts. When the volume goes away, each moved tool is switched back to its old value and the
entry is marked as a temporary fallback; when it comes back, the recorded new value is applied again. A setting
that cannot be written now (Xcode is open) stays pending and is retried when the owning app quits. A setting that
someone changed outside MacPocket is never overwritten; the entry is marked as changed elsewhere and left alone.
When the volume comes back at another mount path, the stored values (the shell block and the login job) are
rewritten too. The person is notified once per unplug, and the menu bar and Overview show whether the developer disk is connected
and where builds go meanwhile.

### Undo

The record (`developer-storage.json` in MacPocket's Application Support folder) holds, per tool: the old value or
its absence, the new value, the volume UUID and timestamps. "Undo all" and per-tool undo restore the old value
exactly: a key that did not exist is deleted, a variable that was unset is unset, a missing `cache=` line is removed.
Data on the external volume is never deleted by undo; if the old copy was already deleted, undo offers to copy the
data back first. When the old copy was kept, undo copies nothing back: what the tool wrote to the volume after the
move stays only there. Before the confirmation, the volume copy is compared read-only with the kept copy and the
top-level entries it alone holds are listed with sizes; a comparison that cannot finish is reported as not checked.

## Consequences

- No symlinks: every tool keeps working with plain paths, and undo is a settings change.
- Xcode, Go and npm settings fall back on unplug only while MacPocket is running. Shells and apps that were already
  running keep the environment they started with; Ollama must be restarted to pick up a new models folder.
- macOS shows a "background item added" notice the first time the login job is written.
- Docker, simulator devices and the hard-link-based caches stay on the internal disk unless the person moves them
  with the tools' own means.
