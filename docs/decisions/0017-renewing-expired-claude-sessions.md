# 0017. Renewing expired Claude sessions through Claude Code

Status: Accepted

## Context

AI quota tracking reads the sign-ins that Claude Code and Codex already created and sends the access token only to
the provider's usage endpoint. A Claude access token lasts about eight hours, and only Claude Code renews it. An
account that is not in use therefore showed "Token expired" until its user opened Claude Code with that profile,
which defeats tracking several accounts (one per `CLAUDE_CONFIG_DIR`) on one Mac. The vendored `AIUsageKit` already
had a renewer that runs Claude Code headlessly, but MacPocket did not start it: the integration promised that no
prompt is ever started.

Options considered:

| Option | Cost | Risk |
| --- | --- | --- |
| Run Claude Code for that profile with one short reply; it renews its own token and writes its own Keychain item | One small Haiku request per idle account, at most every 8 h (measured: 2 s, about 3.8 k input tokens, mostly cached, 4 output tokens) | None to the sign-in; the reply may open a five-hour window on an account that has none |
| Use the refresh token in MacPocket | No quota | Claude rotates the refresh token: MacPocket would have to write Claude Code's Keychain item, racing a running `claude`, or leave the profile logged out |
| Leave expired accounts stale | None | The reading is hours old for every idle account |

## Decision

- When a Claude token has expired, MacPocket runs that account's Claude Code once with
  `-p "Reply with OK" --model haiku --tools "" --no-session-persistence --strict-mcp-config
  --disable-slash-commands --setting-sources ""`, in the temporary directory, at most once an hour per account
  (the gap survives provider rebuilds), with a 90 s limit. No user settings, hooks, plugins or `CLAUDE.md` load.
- A profile runs with `CLAUDE_CONFIG_DIR` set to its folder exactly as written, and only when its Keychain entry is
  the one named after that folder; the default sign-in runs with `CLAUDE_CONFIG_DIR` removed. `ANTHROPIC_API_KEY`,
  `ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CODE_OAUTH_TOKEN`, `ANTHROPIC_BASE_URL` and the Bedrock and Vertex switches are
  removed so the reply cannot succeed without a renewal. The folder of the located `claude` and the usual tool
  folders lead `PATH`, so a Claude Code installed with npm finds `node`.
- The stored token decides the outcome, not the exit status: a renewed token is used even if the reply failed (a
  full quota). A token that did not change shows "Couldn't renew" and is tried again after the hourly gap; it is
  never taken as a sign-out, because Claude Code also fails offline or during an outage.
- A 429 from the usage endpoint does not start Claude Code; only an expired token does.
- MacPocket never writes a credential. The setting "Renew expired Claude sessions" (on by default) turns it off.
- Codex is not renewed: its token lasts ten days and Codex renews it whenever it runs.

The same change adds the signed-in Claude profiles and Codex homes of this Mac automatically. A folder counts only
with proof of a sign-in (its own Keychain entry or credential file); an account the user removes is remembered
and never added again unless added by hand.

## Consequences

- Idle accounts show current quotas without opening Claude Code: about three tiny replies a day per idle account
  while renewals succeed, and never more than one an hour.
- `AIUsageKit`'s local changes grow: `ClaudeUsageProvider` decides from the stored token and can skip renewing on
  429, `ProcessRunner` accepts an environment, and the renewer's hourly gap can be shared
  (`Packages/AIUsageKit/UPSTREAM.json`).
- A Claude Code release that renews differently, or refuses `--setting-sources ""`, makes the renewal report
  "Couldn't renew"; the account then behaves as before this decision.
