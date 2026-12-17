# 0030. Updates install on request, with MacPocket's own update UI

Status: Accepted

## Context

Until 1.5.2 MacPocket used Sparkle's standard user driver. A scheduled check either downloaded the update in the
background and staged it to install on quit, or (with background downloads off) kept the found update open as a
gentle reminder. Both left Sparkle holding a specific version:

- With a staged update, Sparkle's installer waits for MacPocket to quit. Every later check, scheduled or started
  by the person, finds that installer and resumes it (`resumeInstallingUpdate`) without reading the feed again.
- With a gentle reminder, the update session stays open, and Check for Updates only brings the old window back
  (`showUpdateInFocus`).

So a person who did not restart right away stayed on the version found first: when 1.5.1 and 1.5.2 came out after
1.5.0 had been found, Check for Updates still offered 1.5.0, and the newest release was only found after
installing it and restarting again. The menu also replaced Check for Updates with Install once an update was
ready, and Sparkle's release-notes window stood between the cue and the install.

## Decision

`UpdateService` is Sparkle's user driver (`SPUUserDriver`) instead of `SPUStandardUserDriver`, and background
downloads are off (`SUAutomaticallyUpdate` false, and `automaticallyDownloadsUpdates` set to false at start for
copies that had it on).

- A scheduled find is answered with *dismiss* at once. Sparkle keeps nothing to resume for an update that was not
  downloaded, so the session ends and the next check reads the feed again. MacPocket shows the found version in
  its quiet cue (`UpdatePhase.available`).
- **Update** (the cue, the app menu, Settings) starts a new check that installs whatever the feed lists as newest:
  the download's progress shows in the cue, the update is verified by Sparkle as before (signed feed and archive,
  [0009](0009-require-a-signed-update-feed.md)), and MacPocket relaunches into it at once. When an operation that
  must not be cut short is running, the restart waits with a Restart button, as the cue did before.
- **Check for Updates** stays in the menu and Settings in every phase, reads the feed and answers with an alert:
  up to date, an offer to update, or the problem.
- What's New opens after the relaunch, so the release notes are read after the update rather than before it.

## Consequences

- Check for Updates always reaches the newest release; nothing can be stuck on an older staged version.
- An update is no longer installed silently on quit. Updating is one click and takes the download time, a few
  seconds on a normal connection.
- The update UI (alerts, cue, Settings) is MacPocket's to maintain. The driver leaves out Sparkle's optional
  `showUpdateInFocus`: with it, Sparkle allows a new check while a found update is still being answered, and that
  check only brings the old update forward. `UpdateIndicatorTests` checks it stays out.
- Checked end to end with a test-signed local feed (docs/development/testing.md): a copy that found 1.5.1 and was
  not updated installed nothing on quit, and Update installed 1.5.2 once the feed offered it and opened What's New.
- Copies before 1.5.3 still run the standard driver: the update to 1.5.3 itself behaves as before.
