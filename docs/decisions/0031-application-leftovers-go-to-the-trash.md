# 0031. Application leftovers go to the Trash

Status: Accepted (supersedes the leftovers part of [0008](0008-uninstall-deletes-permanently.md))

## Context

[0008](0008-uninstall-deletes-permanently.md) made every removal on the Applications page permanent, leftovers
included. An uninstall plan is built from what an installed app proves is its own. A leftover is different: it is a
folder or file in `~/Library` whose bundle ID no installed or registered app claims, and absence from the inventory
is a guess, not proof. Application Support, Preferences, WebKit and HTTPStorages can hold the only copy of someone's
data: an app on a disk that is not mounted, a command-line tool that uses a reverse-DNS folder, a library or a game
save. A guess should not end in a deletion that cannot be undone, and whose confirmation can be turned off.

## Decision

Leftovers chosen in Applications › Leftovers move to the Trash. The button, the confirmation and the result say so.
The inventory is still checked again right before the move, and each item is revalidated as before. Uninstalling an
app (the per-app plan, "remove completely" and the checked-apps batch) and deleting installer files stay permanent
under 0008.

## Consequences

- A mistaken leftover can be put back from the Trash until the Trash is emptied.
- The space comes back only when the Trash is emptied; the result line names the Trash, so this is not hidden.
- The "don't ask again" choice for the leftovers confirmation now skips a recoverable step only.
