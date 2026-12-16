# 0022. Running Homebrew commands

Status: Accepted

## Context

Geliştirici › Homebrew upgrades, removes, pins and cleans Homebrew packages and starts and stops their services.
These commands change software the person relies on, can run for many minutes, and some of them (casks that ship
an installer package, launch daemons) call `sudo`. The Applications page already upgrades and removes casks through
brew. Homebrew has its own lock, but a second command started while one runs only fails with a lock message, and a
destructive maintenance command (`cleanup`, `autoremove`) removes files the person did not see listed.

## Decision

- **MacPocket never starts sudo and never asks for a password.** brew runs with an environment of its own: no
  terminal, `NONINTERACTIVE=1`, no `SUDO_ASKPASS`, so a sudo that brew starts itself cannot prompt (it can only
  succeed without a password where the system's sudo settings allow that). When the output shows that sudo wanted a password (no terminal,
  no askpass), the step is reported as needing a password and handed over: the exact command is copied, or opened
  in Terminal through a private script that holds only that command. A service that runs as root is handed over
  before anything runs.
- **One change at a time.** `HomebrewOperationGate` admits one Homebrew change across MacPocket; the Applications
  page's cask upgrade and removal take the same gate. A second request is refused with the name of the running one.
  When another brew (a terminal, another app) holds Homebrew's lock, the change is reported as busy with a retry.
- **A dry run before destructive maintenance.** Cleanup shows `brew cleanup -n` and autoremove shows
  `brew autoremove -n`; the real command runs only after the person confirms that list. Any change drops a list
  shown before it, so a confirmed list is never older than the last change; brew still decides again when it runs.
  `HOMEBREW_NO_AUTOREMOVE=1` is always set, so `uninstall` and `cleanup` never remove dependencies on their own:
  unneeded dependencies go only through Autoremove and its dry run (`brew autoremove` ignores the variable).
  An upgrade still removes the old versions of what it upgraded, as brew does by default.
- **Removal never breaks dependents.** Before `brew uninstall`, `brew uses --installed --recursive` is asked at the
  moment of removal; a formula that installed packages need is not removed, and `--ignore-dependencies` and
  `--force` are never passed. Names are checked before they reach brew's arguments or a Terminal script.
- **Output streams and stopping is gentle.** Changes run through `BoundedProcess.stream`: output is shown line by
  line, the time limit is generous (30 minutes for upgrades), and Stop sends SIGINT first, as Ctrl-C does, then
  SIGTERM after a grace period. Quitting is held back while a change runs; at quit a running brew gets SIGINT.
- **Reads stay read-only.** Reads set `HOMEBREW_NO_AUTO_UPDATE=1` so they never start `brew update`; changes may.
  The person's analytics and other Homebrew settings are left as they are unless changed in the Configuration
  section; settings in Homebrew's own `brew.env` files apply, variables exported only in a shell's start-up files
  do not reach brew. `HOMEBREW_CACHE` set by Storage Location
  ([ADR 0014](0014-developer-storage-location.md)) is passed on.

- **Settings change only where the person sees the line.** The Configuration section writes `HOMEBREW_*` settings
  only to the person's own `~/.homebrew/brew.env`, one `KEY=value` line, after a confirmation that shows the file and
  the exact line added or removed; the other lines stay as they are. Values are checked before they are shown
  (flags, numbers, `--appdir` without shell characters). Shell start-up files are never edited: the matching
  `export` line, or `brew shellenv` for a login shell that misses Homebrew's folder, is offered to copy. A shell that
  sets `XDG_CONFIG_HOME` is pointed out, since brew in that shell reads another user file. Analytics go through
  `brew analytics on|off`; taps are added only as `owner/repo` and removed only when no installed package comes
  from them, never with `--force`. A doctor warning about unlinked kegs offers `brew link` in MacPocket; any other
  suggested command is copied or opened in Terminal, and one with `sudo` only in Terminal.
- **Install from search.** `brew search` and `brew info --json=v2` read what Homebrew already has (no network
  request of MacPocket's own); a name is checked and passed with `--formula` or `--cask`, under the same gate,
  output and password hand-off as every change.

## Consequences

- A cask whose installer needs administrator rights is upgraded in Terminal, not in MacPocket.
- A long upgrade blocks every other Homebrew change in MacPocket until it ends or is stopped.
- Data loads when the tab is shown and is kept for the session; it is read again on Refresh and, for the parts a
  change can affect, after each change.
