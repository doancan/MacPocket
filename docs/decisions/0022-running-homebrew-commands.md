# 0022. Running Homebrew commands

Status: Accepted

## Context

Geliştirici › Homebrew upgrades, removes, pins and cleans Homebrew packages and starts and stops their services.
These commands change software the person relies on, can run for many minutes, and some of them (casks that ship
an installer package, launch daemons) call `sudo`. The Applications page already upgrades and removes casks through
brew. Homebrew has its own lock, but a second command started while one runs only fails with a lock message, and a
destructive maintenance command (`cleanup`, `autoremove`) removes files the person did not see listed.

## Decision

- **A password is asked only through Homebrew's own askpass, and only for a change the person started.** brew runs
  with an environment of its own: no terminal and `NONINTERACTIVE=1`. For a change started in the tab, MacPocket adds
  `SUDO_ASKPASS`, set to its own executable, and `HOMEBREW_MACPOCKET_PROMPT_RUN`, a random 256-bit run identifier;
  brew then calls `sudo -A`, and sudo starts that executable with its prompt. Started that way, the executable only
  forwards the run identifier to the running app over a local message port, prints the answer for sudo and exits; it
  never starts the app. The app answers only for a run it started and that is still running; it shows a standard
  alert with a secure field, names the step, and hands the password to sudo without storing, logging or passing it in
  an argument or a variable. Cancel ends the step as stopped, and further prompts of that run are refused without
  asking again. The identifier ends with the run. MacPocket Dev asks the same way for a change started in its tab
  (only bundled builds can; `swift run` and tests have no helper and report the step as needing a password). Unattended updates never get these variables
  ([ADR 0028](0028-unattended-homebrew-updates.md)). The variable name avoids "token", "key", "auth" and "password",
  which brew hides while it evaluates formulae and casks. A process of the same user that reads brew's environment
  during a run could ask the app for a prompt for that run; that user's processes can already show their own
  dialogs, so this is not guarded further.
- **Bakım asks the same way.** Its administrator steps (DNS cache, Free Memory, Spotlight) run as one
  `sudo -A /bin/sh -c …` batch with the same helper and run identifier, so the prompt is MacPocket's own alert,
  sudo stays the parent of the root shell, and Stop or the 10-minute limit reaches the steps: sudo passes the signal
  to the shell, whose trap ends the running step. A build without the helper does not run those steps and says so.
- **MacPocket never runs brew under sudo.** A service that runs as root changes only with `sudo brew services`, which
  `SUDO_ASKPASS` does not cover; such a step is not run, and its command is shown under Ayrıntılar to copy.
  When sudo refuses the password three times, or the account may not use sudo, the step ends with a sentence that
  says so.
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
  `--force` are never passed. Names are checked before they reach brew's arguments.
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
  from them, never with `--force`. Doctor repairs run in MacPocket like any other change when they are `brew link`,
  `brew install` or `brew reinstall` of checked names with at most `--formula` or `--cask`; `xcode-select --install`
  opens macOS's own installer. Any other suggested command (deleting, redirecting, `sudo`) is only shown to copy.
- **Install from search.** `brew search` and `brew info --json=v2` read what Homebrew already has (no network
  request of MacPocket's own); a name is checked and passed with `--formula` or `--cask`, under the same gate,
  output and password prompt as every change.

## Consequences

- A cask whose installer needs administrator rights is upgraded in MacPocket after the person types the password
  into its prompt; a system service still has to be changed in a terminal.
- A long upgrade blocks every other Homebrew change in MacPocket until it ends or is stopped.
- Data loads when the tab is shown and is kept for the session; it is read again on Refresh and, for the parts a
  change can affect, after each change.
