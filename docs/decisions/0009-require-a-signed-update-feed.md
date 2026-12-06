# 0009. Require a signed update feed

Status: Accepted

## Context

Since [0002](0002-sparkle-updates-via-github-releases.md) only the update archive carried an EdDSA signature. The
appcast itself was unsigned, so whoever could change the published `appcast.xml` could change what the update
window says (release notes, version, links), offer an older signed archive as new, or stop updates, without the
signing key. The Settings text already told users the list was signed. Sparkle 2.10 can sign the feed with the
same key and refuse a feed that is not signed (`SURequireSignedFeed`), which also requires
`SUVerifyUpdateBeforeExtraction`: the archive's signature is checked before it is unpacked.

## Decision

`scripts/release/make-appcast.sh` signs `appcast.xml` with the archive key (`sign_update`, the signing block
appended at the end) as its last write, and checks the result against `SUPublicEDKey` before the release can
publish it. `Info.plist` sets `SURequireSignedFeed` and `SUVerifyUpdateBeforeExtraction`. The release workflow's
`verify-published` job checks the published feed's signature again (`scripts/release/verify-feed-signature.swift`,
CryptoKit, reading the block as Sparkle does).

## Consequences

- A changed or unsigned feed stops updates for 1.3.2 and later instead of reaching users.
- Versions before 1.3.2 (1.0.0 to 1.3.1, all on Sparkle 2.10.1) do not read the signature: without
  `SURequireSignedFeed`, Sparkle parses the downloaded feed as it is, and the appended block is an XML comment, so
  they read the signed feed as before and update to 1.3.2. Verified with a throwaway key: Sparkle's own
  `sign_update --verify` and the CryptoKit check accept the feed, a changed byte fails both, and `NSXMLDocument`
  parses the whole signed file.
- A correctly signed feed keeps its release notes; Sparkle drops the `<description>` only when the signature fails.
- Rolling back by deleting the latest release is no longer safe while the previous release's appcast is unsigned:
  1.3.2 and later would refuse it. Fix forward with a patch release instead.
- The private key now protects the feed as well as the archives: losing it stops updates for every install that
  requires a signed feed, so the offline copy in [releasing.md](../development/releasing.md#secrets) matters more.
- Nothing may edit `appcast.xml` after signing; a change needs a new signature.
- Sparkle's key rotation fallback (a failed feed signature tolerated after `SUSignedFeedFailureExpirationInterval`,
  20 days by default) stays at its default.
