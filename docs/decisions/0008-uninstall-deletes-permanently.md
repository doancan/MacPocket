# 0008. Uninstalling deletes permanently

Status: Accepted; the leftovers part is superseded by [0031](0031-application-leftovers-go-to-the-trash.md)

## Context

Uninstalling followed the app-wide removal preference (Trash or permanent deletion). Moving to the Trash keeps
the bytes on disk until the Trash is emptied, so removing large apps did not give space back, and items under
`/Library` or owned by root could only be removed permanently anyway. Users asked for apps to be removed
completely, not parked in the Trash.

## Decision

Every removal path on the Applications page (the per-app plan, "remove completely", the checked-apps batch, app
leftovers and installer files) deletes permanently and offers no Trash option. Items the user may not delete are
retried once as root after one password prompt. Because nothing can be recovered, the safeguards come before the
deletion: apps that ship with macOS and MacPocket itself are refused, a running app or helper stops the removal,
every candidate is resolved with `realpath` and must lie inside an application folder or a Library
(`UninstallScope`), each item is revalidated immediately before it is deleted, and every confirmation names what
goes and says it cannot be undone.

## Consequences

- Space comes back at once; a mistaken removal can only be undone by reinstalling the app and restoring data
  from a backup.
- Disk cleanup keeps its own removal preference; this decision covers the Applications page only.
