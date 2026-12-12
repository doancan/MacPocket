# 0018. Reading Antigravity quotas through its own OAuth client

Status: Accepted

## Context

Google Antigravity (the app and its `agy` CLI) shows a 5-hour and a weekly quota per model group. Both keep one
Google sign-in in the login Keychain (service `gemini`, account `antigravity`, a go-keyring value holding an OAuth
token with a refresh token). The quota comes from Cloud Code (`loadCodeAssist`, then `retrieveUserQuotaSummary`)
with that sign-in's access token, which lasts one hour; Antigravity renews it only while it runs.

Renewing needs the OAuth client the refresh token was issued to: the consumer sign-in client id (public) and its
secret. Antigravity ships both inside its binaries (the Homebrew `agy` binary and the app's `language_server`),
next to other Google clients. The binaries keep the strings in a shared pool, so which secret belongs to which id is
not visible from their position.

Options considered:

| Option | Cost | Risk |
| --- | --- | --- |
| Read the client from the installed binary at run time; try each secret found (at most eight) with the consumer id, keep the one Google accepts | One extra token request per wrong secret, once per installed binary version | Google answers a wrong secret with `invalid_client`, so a wrong pairing never reaches the quota endpoints |
| Decode the machine code that stores each id and secret pair | No extra request | Breaks with any compiler or architecture change of the binary; hard to review |
| Copy the client id and secret into MacPocket | None | Ships another product's secret in MacPocket's source and goes stale when Antigravity changes client |
| Run `agy` to renew | No client needed | Starts a full agent session; no headless renew command exists |

## Decision

- MacPocket reads the Keychain item through `/usr/bin/security`, as for Claude Code, so no prompt appears; it uses
  the stored access token while it is valid.
- An expired token is renewed at `oauth2.googleapis.com/token` with the consumer client id and the secrets found in
  the installed Antigravity binary. `invalid_client` moves to the next secret; `invalid_grant` means the sign-in is
  gone and the account asks for `agy login`. The accepted secret is remembered per binary path, size and date.
  A binary whose secrets Google all refuses is not tried again until it changes, and a revoked sign-in is not
  sent again until the Keychain item changes.
- Requests name the installed client as Antigravity does (`antigravity/cli/<version>` for `agy`,
  `antigravity/hub/<version>` for the app): Cloud Code leaves the Gemini model group out of the summary for any
  other User-Agent. Without an installed binary the account shows an error.
- The renewed access token and the Cloud project stay in memory only. Google does not rotate the refresh token, so
  MacPocket never writes the Keychain item.
- Each quota bucket becomes one limit, named after its window and the server's group name. A bucket without a
  remaining fraction is left out, and a reply with no usable bucket is an error, never 0 %.
- The three URLs are on `AIUsageHTTPClient`'s allowlist, which now also sends POST requests with a 16 KB body cap.

## Consequences

- A signed-in Antigravity account is tracked without setup, even when Antigravity is not running.
- An Antigravity release that drops the consumer client or moves its binaries makes the account show an error until
  MacPocket learns the new location; the sign-in itself is never changed.
- `AIUsageKit` gains a `ProviderID.antigravity` case and a public `RetryAfter`
  (`Packages/AIUsageKit/UPSTREAM.json`).
