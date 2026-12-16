# 0027. AI usage limit placement

Status: Accepted

## Context

Providers report more limits than one person may care about. Antigravity reports a five-hour and a weekly limit
per model group, including a "Claude and GPT models" group; Claude reports a weekly limit per model (Opus, Sonnet,
Fable). The set changes over time: a provider adds a model limit, or stops reporting one for a while. Removing an
account is too coarse, and a fixed list of limits to hide would miss every limit added later.

## Decision

- **A limit is named by its account and the reply.** `AIUsageLimitKey` is the account's UUID and the
  `UsageLimit.id` the provider mapping builds from the reply (`session`, `weekly_scoped#Fable`,
  `antigravity_weekly#3p-weekly`). Nothing is listed in advance, and the id stays the same from one refresh to the
  next.
- **Two surfaces.** The menu bar item, and the panels: the menu bar popover, the floating panel and the AI Usage
  page's overview. A limit off both is hidden. The page lists what the panels leave out under Hidden Limits,
  where each one can be shown again.
- **Only exceptions are stored.** `AIUsageSettings.limitPlacements` holds an entry only for a limit taken off a
  surface, with its last label so it keeps its name while it is not reported. A limit without an entry shows
  everywhere: a new limit is never hidden by default, and settings saved before this change show exactly what they
  showed. Entries stay while a provider stops reporting the limit; they go with their account. At most 512 entries
  are kept.
- **Accounts reuse what they had.** `showInMenuBar` is the account's menu bar switch. A new `showInPanel` is its
  panel switch. `enabled` still pauses tracking; hiding never stops the polling. An account whose reported limits
  are all off a surface leaves that surface. An account without limits yet (loading, signed out, an error) stays,
  so its status shows.
- **The menu bar value.** By default the account shows the headline of the limits on the menu bar: the most used
  provider-wide limit, with per-model limits counted only when they are alone. This is the same rule as before,
  applied to the visible limits. `AIUsageAccount.menuBarLimitID` pins one limit instead. A pin the provider does not
  report falls back to the headline, and taking the pinned limit off the menu bar removes the pin.
- **Alerts.** A limit shown on one surface still alerts. A hidden limit, off both surfaces by its own placement or
  its account's switches, alerts only when "Also alert for hidden limits" is on, which is off by default. This
  covers the reset notice too. Hidden limits are still evaluated, and only their notices are
  dropped. A limit shown again therefore doesn't alert for a crossing already recorded in the current window.
- **Model groups.** An Antigravity limit's group is its server label. "Hide group" sets every reported limit of
  that account with the same label. Antigravity has a single sign-in per Mac, so a group never spans accounts, and
  no rule outside the account is needed.
- **Storage.** Everything lives in `AIUsageSettings`, so export, import, reset and the settings reload need no new
  keys. A damaged placement value decodes as empty (every limit shown) rather than failing the whole settings.

## Consequences

- A provider that renames a limit id makes it a new limit, which shows by default. The old entry stays under Hidden
  Limits as "not reported now" until it is shown again or the account is removed.
- The floating panel's strip still shows the session and weekly limits; the panel switches decide which of them
  appear.
