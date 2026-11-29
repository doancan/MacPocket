# 0006. A separate identity for the development build

Status: Accepted

## Context

The maintainer uses MacPocket daily and develops it on the same Mac. Debug builds shared the release app's bundle
identifier, so they shared its preferences, Application Support data, privacy grants, privileged helper and update
feed. Switching between the two reset grants, a debug build could replace the installed helper, and a newer data
format written by a debug build could break the installed release.

## Decision

Debug builds are packaged as **MacPocket Dev** (`com.doancan.MacPocket.dev`) with a black, DEV-badged icon and no
update feed. Every installation-bound identity — preferences domain, Application Support folder, helper label and
Mach service, widget identifier — derives from `PocketIdentity` in `MacPocketShared`, which recognizes only the
release and development identifiers. The helper and extensions read the variant from their enclosing bundle.
`MACPOCKET_VARIANT` overrides the default per configuration. The app bundle keeps its `.build/MacPocket.app` path so
existing scripts and the release workflow are unchanged.

## Consequences

- The release app's identities are byte-for-byte what they were; existing installations keep their data and grants.
- The Dev build needs its own privacy grants and helper approval once.
- The internet control filter is not embedded in the Dev build (its provisioning profiles name release identifiers).
- Code that stores files must use `PocketIdentity.supportDirectory`, not a literal folder.
