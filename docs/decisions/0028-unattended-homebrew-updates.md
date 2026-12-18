# 0028. Unattended Homebrew updates

Status: Accepted

## Context

Geliştirici › Homebrew upgrades packages when the person asks ([ADR 0022](0022-running-homebrew-commands.md)). Some
packages are worth keeping current without a visit to the tab: a CLI used every day, an editor. An upgrade that
nobody watches must not surprise anyone: it must not ask for a password, close an app in use, fight a change the
person started, or touch MacPocket itself. Casks also come in two kinds that `brew outdated` treats differently:
apps that update themselves (`auto_updates`) and apps whose version is `latest`, which brew cannot compare.

## Decision

- **Opt-in per package, off by default.** Nothing runs until the person chooses packages, from the Updates section
  or a package's menu. The choice is kept by kind and name; a package that is no longer installed is skipped and
  said so, not removed from the choice.
- **Schedule.** Daily or weekly. While the Developer module is on, the schedule is looked at every 15 minutes; the
  first run waits 10 minutes after the module starts (after login, MacPocket's own start). A run is due when the
  interval has passed since the last attempt, measured by the wall clock, so sleep does not postpone it; a clock set
  back makes it due. Turning the Developer module off or quitting stops the loop and a running brew gets SIGINT.
- **What a run does.** `brew update`, then the inventory, then `brew upgrade --formula|--cask <name>` per chosen
  package that is outdated, one at a time. brew upgrades a chosen formula's outdated dependencies with it, as it
  always does. Skipped, with the reason kept: pinned packages, a cask whose app is
  running (matched by the `.app` names in its artifacts), MacPocket's own cask (it updates through its own updater),
  and a step whose output shows that sudo wanted a password (an unattended run never gets the password helper of
  ADR 0022, so it never asks; the person upgrades that package from the tab, where it is asked).
- **One change at a time.** Each step of a run takes the same `HomebrewOperationGate` as every change. When Homebrew
  is busy at the first step (the tab, the Applications page, another brew holding its lock) the run ends without a
  record and the next check tries again; a package whose step finds Homebrew busy later in the run is skipped and
  says so. While a run holds Homebrew, the tab's change buttons wait and quitting is held back as for any change.
- **Logout, restart and shutdown are not held back.** That hold applies to the person's quit (⌘Q, the menu, an
  update restart). When the system quits MacPocket (the quit event's `kAEQuitReason` is a logout, restart or
  shutdown), nobody may be there to answer, and refusing cancels the logout. The running brew command gets up to
  10 seconds, the same time a stopped command gets to exit, and then the quit goes on and brew gets SIGINT as on
  any quit; the next scheduled run starts over. Other operations are handled the same way, and a benchmark or a
  recording is stopped at once (`TerminationBlockers.plan`).
- **Where results go.** A run that upgraded something, failed, or left a step to the person (a password, a busy
  Homebrew) is kept in a history of the last 20 such runs in the tab; a run whose only news would repeat every day
  (pinned, an open app, a package no longer installed) is not, so it cannot push failures out. A notification
  follows such a run when the person turned notifications on (off by default); failures are shown in the history
  either way.
- **Builds that never run unattended.** Only the packaged release build (`com.doancan.MacPocket`) runs on its own.
  The development build (`com.doancan.MacPocket.dev`), tests and unpackaged runs keep the choices but never upgrade,
  unless the debug default `MacPocket.developer.homebrew.autoUpdate.allowInDevelopmentBuild` is set.
- **Casks that update themselves are always listed.** `brew outdated --greedy-auto-updates` is used for every read,
  so the Updates list shows them and Upgrade All upgrades them. Upgrade All names each listed package
  (`brew upgrade --formula …` and `--cask …`), so it upgrades exactly what the list shows; pinned packages are left
  out. The former choice to include them is gone and its stored value removed.
- **Casks without a version are not listed.** A cask whose version is `latest` has no version to compare: plain
  `--greedy` would list it every time and reinstall it on each upgrade. It is left out of the list, Upgrade All and
  unattended runs, and the Updates section says how many there are; the app's own updater keeps it current.

## Consequences

- A cask whose upgrade needs an administrator password is never upgraded unattended; the history says so each time.
- A chosen app that is always open is skipped until it is closed at the scheduled time, or upgraded by hand.
- In the development build the auto-update card explains that runs are off; the release build is needed to see one
  happen without the debug default.
