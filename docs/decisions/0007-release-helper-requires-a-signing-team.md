# 0007. The release helper refuses to serve without a signing team

Status: Accepted

Narrows [0003](0003-privileged-helper-over-xpc.md): the helper still checks the caller's code-signing identity,
and this record settles what it does when it cannot pin an Apple team.

## Context

The helper runs as root and accepts XPC calls only from a client that meets a code-signing requirement. A
signed helper pins the requirement to its own Apple team. A helper with no team (an ad-hoc development build)
used to fall back to the bundle identifier alone. Any local process can sign itself with an identifier, so for
a distributed build that fallback would let any process reach a root daemon. Nothing prevented a release from
shipping in that state, for example after a signing step silently produced an ad-hoc signature.

## Decision

- `HelperClientRequirement` builds the requirement. With a valid team identifier it pins the team. Without
  one, only the development build ("MacPocket Dev", `PocketIdentity.isDevelopment`) may fall back to the
  identifier; the release helper gets no requirement, logs a fault and exits, so it serves nobody.
- The release workflow checks, before notarizing, that the app, the helper and every extension are signed by the
  release team (`scripts/release/release-checks.sh signing`), so the state is caught before it ships.

## Consequences

- A release helper that lost its signature is unavailable, not exposed. The app already handles an unreachable
  helper; fan control and LAN discovery are then off until a correctly signed build is installed.
- A local optimized build signed ad hoc cannot talk to its helper. Contributors use the development build, or
  sign with an Apple Development certificate, which carries a team.
- The requirement logic is a pure function with tests, including a check that every string compiles as a
  code-signing requirement.
