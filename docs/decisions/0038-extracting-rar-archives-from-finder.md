# 0038. Extracting RAR archives from Finder

Status: Accepted

## Context

macOS opens ZIP and 7-Zip archives with Archive Utility but knows no app for RAR. Extracting one should feel like a
part of macOS: a double-click or a context menu item in Finder, no window of MacPocket's, and nothing to switch on
first. Two choices follow: how Finder hands the file over, and what reads it.

| Integration | Double-click | Context menu | Needs from the person | Cost |
| --- | --- | --- | --- | --- |
| Document type | Yes | Open With only | Nothing | Info.plist |
| `NSServices` with file types | No | Its own item, under Services when there are several | Nothing | Info.plist and one method |
| Finder Sync extension | No | Its own item, at the top level | Turning the extension on | A sandboxed extension to build, sign and notarize; meant for folders an app syncs |
| Action extension | No | Under Quick Actions | Turning the extension on | The same |

| Reader | Verdict |
| --- | --- |
| `/usr/bin/bsdtar` (libarchive 3.7.4) | Part of macOS, updated with it, runs in a process of its own. Reads RAR4 and RAR5 without a password |
| libarchive linked or loaded | macOS ships the library without headers, and untrusted input would be parsed inside MacPocket |
| UnRAR source bundled | Reads everything, but adds a dependency with its own licence terms and security updates |

## Decision

- **A document type and a service.** The document type has the handler rank *Alternate*: MacPocket opens RAR archives
  when no other app claims them, and an archive app that is installed keeps them. Settings › General offers to make
  MacPocket the default. Only RAR is declared; Archive Utility already opens 7-Zip.
- **It is not a module.** Modules have a runtime and a page ([0021](0021-modules-that-are-off-disappear-and-stop-loading.md)).
  This is idle until macOS hands over a file, and the person would first have to find what the double-click depends on.
- **A launch for an archive shows no window.** The main window ignores files opened from outside; a launch whose Apple
  event opens documents or serves a service shows nothing, and the welcome and What's New wait for the first window the
  person opens. The menu commands, which exist in every launch, supply the actions that open windows.
- **The system's reader, with its gaps closed.** `ArchiveExtractor` in `MacPocketCore` runs bsdtar. MacPocket reads the
  RAR block headers itself first, because bsdtar reports success for an archive whose next part is missing, extracts a
  reference to an identical file as an empty file, and does not compare the checksum of RAR5 files stored without
  compression. Parts are found by name and streamed to bsdtar one after the other, followed by padding: libarchive
  needs 512 bytes after the start of a RAR5 part to find it.
- **Nothing partial, nothing outside.** The archive is extracted into a temporary folder on the destination's volume
  and moved with one rename that never replaces anything. Before that, absolute paths, `..` and links that lead out are
  refused, the listed size is checked against the free space and the archive's own size, and the written size against
  the listed one. What came out is compared with the list. Names the volume does not tell apart (letter case, Unicode
  form) are found by trying them out on it and refused, because bsdtar lets the later one replace the earlier. The
  archive's quarantine mark goes on everything that comes out.
- **Nothing left running or lying around.** The reader ends when a pipe MacPocket holds open closes, so it does not
  outlive a crash. A lock file marks each temporary folder; the next extraction to the same volume removes those whose
  lock is free.
- **No modal session.** Errors are standard alerts shown as ordinary windows, so quitting, an update's restart and a
  logout never wait for an answer.
- **MacPocket Dev does not claim the type**, so it never competes with the installed release; its menu item and its
  service port carry its own name. `MACPOCKET_DEV_OPENS_RAR=1` builds one that does, to try a double-click.

## Consequences

- Password-protected archives, solid RAR4 archives, RAR 7's newer compression and dictionaries over 64 MB cannot be
  extracted. The alert says so. Reading them needs UnRAR, which would supersede the choice of reader here.
- A file stored without compression that carries only a BLAKE2 checksum is extracted without being compared.
- Several archive apps with the rank *Alternate* leave the choice to macOS.
- macOS asks once for access to Desktop, Documents or Downloads when an archive there is extracted.
