# 0019. Storing AI usage API keys in the Keychain

Status: Accepted

## Context

AI usage tracking has so far only read sign-ins that the provider CLIs created; MacPocket never held a credential
of its own ([ADR 0017](0017-renewing-expired-claude-sessions.md)). The GLM coding plan of Z.ai has no CLI sign-in to
read: its quota endpoint (`/api/monitor/usage/quota/limit` on `api.z.ai`, or `open.bigmodel.cn` in China) takes the
account's API key. The key has to be entered once and kept somewhere.

| Option | Risk |
| --- | --- |
| A generic password in the login Keychain, one per account | None beyond the Keychain's own; the login Keychain never syncs to iCloud, and the item's access list names the app that created it |
| The settings in UserDefaults | The key lands in a plain property list and in backups |
| Read `ANTHROPIC_AUTH_TOKEN` from a Claude profile's `settings.json` routed to Z.ai | Works only for users who set Claude Code up that way, and ties the account to another tool's file |

## Decision

- The key the user types in the add-account sheet is stored as a generic password with service
  `MacPocket AI Usage`, account = the account's UUID, in the login Keychain, which never syncs to iCloud. The item's access list is
  tied to the signature of the app that created it, so a build with another signature (such as an ad-hoc Dev
  build) can show one Keychain prompt. The settings hold only the source `zaiKey(reference:region:)`.
- The key is read for each request with interaction not allowed (MacPocket created the item, so no prompt is
  expected; a refusal shows as Keychain access needed), sent as `Authorization: Bearer <key>` (and once
  more as the bare key if that is refused with 401, since clients disagree on the scheme) to the chosen region's
  quota URL only (both are on the HTTP client's allow list), and never logged.
- Removing the account deletes the item (a failed delete is logged with its status code only); an account that cannot be added deletes the key it just stored.
- A Claude profile whose `settings.json` sets `env.ANTHROPIC_BASE_URL` to a Z.ai or BigModel host is not a Claude
  account: discovery skips it and renewal never runs for it. Only that URL is decoded from the file; its token is
  not read.

## Consequences

- MacPocket now writes one kind of credential, and only the one the user gave it.
- The endpoint is undocumented and not yet verified against a live key. The window codes (unit 3 = hours,
  6 = weeks, 5 = months) are read from one published sample response, and clients disagree on whether the key is
  sent with `Bearer` or bare, so both are tried (`ZAIUsageProvider.authorizations`). An unknown shape shows
  an error, never 0%.
- An older MacPocket cannot decode settings that contain a GLM account and starts with an empty account list.
