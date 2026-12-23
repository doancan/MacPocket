# Architecture decision records

A decision record explains why something is built the way it is. Write one when a
choice is hard to reverse (more than a day of work), picks between two reasonable
alternatives, or is likely to prompt "why is it like this?".

Records are immutable. To change a decision, add a new record that supersedes the
old one and update the old record's status.

| ID | Title | Status |
| --- | --- | --- |
| [0001](0001-vendored-local-packages.md) | Vendor third-party code as local packages | Accepted |
| [0002](0002-sparkle-updates-via-github-releases.md) | Ship updates with Sparkle and GitHub Releases | Accepted |
| [0003](0003-privileged-helper-over-xpc.md) | Isolate privileged work in an XPC helper | Accepted |
| [0004](0004-turkish-source-localization.md) | Turkish literals as localization keys | Accepted |
| [0005](0005-benchmarks-coremark-and-standard-methods.md) | Benchmarks: vendored CoreMark and standard methods | Accepted |
| [0006](0006-separate-development-build-identity.md) | A separate identity for the development build | Accepted |
| [0007](0007-release-helper-requires-a-signing-team.md) | The release helper refuses to serve without a signing team | Accepted |
| [0008](0008-uninstall-deletes-permanently.md) | Uninstalling deletes permanently | Accepted; leftovers superseded by 0031 |
| [0009](0009-require-a-signed-update-feed.md) | Require a signed update feed | Accepted |
| [0010](0010-forgotten-processes.md) | A guard for forgotten processes | Accepted |
| [0011](0011-app-commands-from-the-menu-bar.md) | App commands from the menu bar | Accepted |
| [0012](0012-trackpad-gesture-slots.md) | Trackpad gesture slots | Accepted |
| [0013](0013-holding-back-system-trackpad-gestures.md) | Holding back system trackpad gestures | Accepted |
| [0014](0014-developer-storage-location.md) | Developer storage location | Accepted |
| [0015](0015-changelog-fragments.md) | Changelog fragments | Accepted |
| [0016](0016-one-removal-path-per-developer-data.md) | One removal path for each kind of developer data | Accepted |
| [0017](0017-renewing-expired-claude-sessions.md) | Renewing expired Claude sessions through Claude Code | Accepted |
| [0018](0018-antigravity-quota-through-its-own-oauth-client.md) | Reading Antigravity quotas through its own OAuth client | Accepted |
| [0019](0019-storing-ai-usage-api-keys-in-the-keychain.md) | Storing AI usage API keys in the Keychain | Accepted |
| [0020](0020-settings-listeners-follow-their-own-keys.md) | Settings listeners follow their own keys | Accepted |
| [0021](0021-modules-that-are-off-disappear-and-stop-loading.md) | Modules that are off disappear and stop loading | Accepted |
| [0022](0022-running-homebrew-commands.md) | Running Homebrew commands | Accepted |
| [0023](0023-scroll-direction-per-device.md) | Scroll direction per device | Accepted |
| [0024](0024-recognizing-unrequested-music-launches.md) | Recognizing Music launches nobody asked for | Accepted |
| [0025](0025-text-snippet-insertion.md) | Inserting text snippets: listen-only tap, paste with clipboard restore, Secure Input policy | Accepted |
| [0026](0026-menu-bar-item-parts.md) | Menu bar item parts | Accepted |
| [0027](0027-ai-usage-limit-placement.md) | AI usage limit placement | Accepted |
| [0028](0028-unattended-homebrew-updates.md) | Unattended Homebrew updates | Accepted |
| [0029](0029-stats-bar-icon-slot-and-symbol-size.md) | Stats Bar icon slot and symbol size | Accepted |
| [0030](0030-updates-install-on-request-with-macpocket-ui.md) | Updates install on request, with MacPocket's own update UI | Accepted |
| [0031](0031-application-leftovers-go-to-the-trash.md) | Application leftovers go to the Trash | Accepted |
| [0032](0032-window-switcher-scans-after-the-environment-settles.md) | The Window Switcher rescans after the environment settles | Accepted |
| [0033](0033-feature-modules.md) | Features in their own modules | Accepted |
| [0034](0034-how-app-code-gets-its-dependencies.md) | How app code gets its dependencies | Accepted |
| [0035](0035-the-app-builds-as-a-library.md) | The app builds as a library with a thin executable | Accepted |
| [0036](0036-main-does-not-repeat-passed-tests.md) | Main does not repeat tests that passed on the pull request | Accepted |
| [0037](0037-logitech-buttons-over-hidpp.md) | Logitech buttons over HID++ | Accepted |
| [0038](0038-extracting-rar-archives-from-finder.md) | Extracting RAR archives from Finder | Accepted |
| [0039](0039-the-mac-status-widget-reads-a-snapshot.md) | The Mac Status widget reads a snapshot the app writes | Accepted |
| [0040](0040-accounting-for-the-macs-cpu-use.md) | Accounting for the Mac's CPU use | Accepted |

## Template

```markdown
# NNNN. Title

Status: Proposed | Accepted | Superseded by NNNN

## Context
## Decision
## Consequences
```
