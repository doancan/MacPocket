# Localization

MacPocket ships Turkish and English. Both are complete: the release pipeline fails
when an English translation is missing.

## How it works

- **Turkish is the source language.** User-facing strings in code are Turkish
  literals (`Text("…")`, `String(localized: "…")`), and the literal is the key.
- `Resources/tr.lproj/Localizable.strings` holds the Turkish table and
  `Resources/en.lproj/Localizable.strings` the English translations, keyed by the
  Turkish literal. Plural forms live in `Localizable.stringsdict`.
- Structured keys (for example `SSH.keys.addToAgent`) are used where a literal
  would be ambiguous.
- The SSH shortcut recorder package ships its own translations inside
  `Packages/KeyboardShortcuts`.

## Which language the app uses

A fresh install follows the macOS language order. Settings can pin Turkish or English, which writes the app's
own `AppleLanguages` default; choosing *System* again removes it. When none of the user's languages is
supported, the app falls back to English (`CFBundleDevelopmentRegion` in `Resources/Info.plist`).

## Adding or changing text

1. Write the Turkish string in code.
2. Add the English translation to `Resources/en.lproj/Localizable.strings`.
3. Run `scripts/check/localizations.sh`. It builds the app, reads every
   localizable literal the compiler saw and reports keys without an English
   translation, plus format-specifier mismatches.
4. `make verify` runs the same check.

The keys come out of the ordinary debug build, so the check takes seconds after a build or a test run.
`--stub FILE` writes the missing keys as an English stub to translate.

## Release notes

The changelog is translated too: every entry in `CHANGELOG.md` has its Turkish twin in `CHANGELOG.tr.md`. A pull
request writes both in its fragment in `changelog.d/`, which the release folds into the two files. The app's What's New window reads the language's `ReleaseNotes.json`, generated from the two
files at build time. The build compares only the released versions: `## Unreleased` is not in the JSON, so a local
build works while the two files' `Unreleased` sections or a fragment are out of step; the pull request check,
`scripts/check/site.sh` and the release preflight still require them to mirror each other. See [Turkish release notes](releasing.md#turkish-release-notes) for the format and the checks.

## Rules

- Never concatenate translated fragments; use format strings so word order can change.
- Keep format specifiers (`%@`, `%d`) identical between languages.
- Remove translations of deleted features in the same change.
- Numbers, percentages and sizes follow the app language with the user's region (`AppLocale.current`, called
  `pocketLocale` in the app): format them with `MenuBarFormatter`, `pocketPercent` or a `FormatStyle` with that
  locale, never with `String(format:)` or a translated separator.
