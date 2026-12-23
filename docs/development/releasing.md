# Releasing

Releases are produced by `.github/workflows/release.yml` when a `v*` tag is pushed
(or the workflow is dispatched manually for a tag).

## Checklist

1. On a clean checkout of `main`, run `scripts/release/prepare.sh <version>` (add `--check` first to validate
   without changing anything). It raises `CFBundleShortVersionString` to the version and `CFBundleVersion` by
   one, folds the [changelog fragments](#changelog-in-pull-requests) of `changelog.d/` into the `## Unreleased`
   sections of `CHANGELOG.md` and `CHANGELOG.tr.md` and deletes them, turns those sections into
   `## <version> — <Month D, YYYY>` (leaving a fresh empty `Unreleased` above each) and regenerates what the public
   site shows of the release: both changelog pages, and the version, date and highlights on the landing pages. It
   stops, before changing anything, if there is nothing to release, if a fragment or entry does not follow the
   [Changelog format](#changelog-format), if `CHANGELOG.tr.md` does not [mirror](#turkish-release-notes)
   `CHANGELOG.md`, if the version is not newer than the current one, if the tag exists, or if the working tree is
   dirty. It never commits, pushes or tags.
2. On a `chore/release-<version>` branch read the new section (entries come in fragment name order; move the ones
   What's New should lead with to the top of their section, in both files), commit everything including the deleted
   fragments as `chore(release): <version>`, open a pull request and merge it once CI is green. Every change in it
   was already tested, and CI skips the build when nothing else changed ([CI](ci.md)); `make verify` locally is not
   needed.
3. Pull `main` and wait for the **CI** run of the merge commit to complete. It does not repeat the app tests when the
   commit before it has passed them ([What a push to `main` skips](ci.md#what-a-push-to-main-skips)); it runs the
   checks and builds the release configuration, so that the next step only packages it. A merge that lands after it
   cancels that run ([Superseded runs](ci.md#superseded-runs)): re-run it. Releasing from the newer commit works too,
   but the release then compiles the app itself.
4. Tag the commit: `git tag -a v<version> -m "MacPocket <version>" && git push origin v<version>`.

The workflow refuses to run if the tag does not equal `v` + the version in
`Info.plist`, if the commit has no passing CI run on `main`, or if the changelog section is empty.
If you tagged before CI finished, wait for it and re-run the workflow.

## Changelog in pull requests

A change users can notice adds one file, `changelog.d/<branch-name>.md`, with its entries in English under `## en`
and in Turkish under `## tr`, in the [format](#changelog-format) below (example in `changelog.d/README.md`). It
does not edit `CHANGELOG.md` or `CHANGELOG.tr.md`: every pull request would change the same lines there, and each
merge would put the others in conflict and restart their CI ([0015](../decisions/0015-changelog-fragments.md)).
`prepare.sh` folds the fragments into both files on release day.

The **PR rules** check (`.github/workflows/pr-rules.yml`, rules in `scripts/check/pr-rules.sh`) enforces it:

- the PR title is a Conventional Commit (`type(scope): summary`), because squash merging makes it the commit message;
- the title does not use project-management words (task, sprint, story, epic, ticket, issue);
- a `feat`, `fix` or `perf` PR adds a fragment in `changelog.d/`. A change users cannot notice (a CI fix, an
  internal correction) carries the `no-changelog` label instead;
- only the release commit (`chore(release): …`) and a correction of published notes (`docs(changelog): …`) edit
  `CHANGELOG.md` or `CHANGELOG.tr.md`.

`make verify` runs the script's self-test, and its site check (`build-changelog.py --check`) folds the fragments
into the changelogs and fails when a fragment is malformed or its Turkish part does not mirror the English one, so
the mistake is caught on the pull request.

## Protection of `main`

`main` only changes through a pull request whose **verify** and **PR rules** checks passed, and only by squash
merge (linear history). Force pushes and deleting the branch are refused, and review conversations must be
resolved. No approval is required, so one maintainer can merge their own change, and the release commit
goes through a pull request like any other change. Administrators are not bound by these rules
(`enforce_admins` is off) so a broken `main` can still be repaired; do not use that for routine work.
How a pull request gets merged, and why it need not be up to date with `main`, is in
[Merging pull requests](../runbooks/merging-pull-requests.md).

## Changelog format

Each release has one section, newest first. The heading shape is fixed because the
release tooling parses it: `## <version> — <Month D, YYYY>` (em dash, no emoji).

Below it, use only these subheadings, in this order, and omit the empty ones:

| Heading | Use for |
| --- | --- |
| `### Features` | A new feature or capability |
| `### Improved` | Better performance, accuracy, polish or accessibility of something that already exists |
| `### Changed` | A behavior or layout change that is neither a fix nor an improvement |
| `### Fixed` | A bug fix, including crashes |
| `### Removed` | A feature or option that was taken out |
| `### Security` | Permissions, credentials, data protection or hardening |

Bullets read `- One short sentence.` that names the feature or page itself, with no area label in front
(`- Homebrew’s Updates section has Check for Updates, …`). Releases before 1.5.4 used `- **Area:** text`; the
tools still read those. One fact per bullet, at most 160 characters (the parity check enforces it); a bigger
change becomes several bullets. Write in the third person, state what changed and what users notice, and
leave out internal task names, commit or issue links and emoji. Items in the
changelog that are visible to users become the GitHub release notes, the notes in the update feed (shown in the
update window by versions before 1.5.3) and the app's What's New window, so write them for users, not for maintainers.

### Turkish release notes

`CHANGELOG.tr.md` is the Turkish twin of `CHANGELOG.md`, for every release. The app shows it to Turkish users
(What's New) and the site publishes it at `/tr/changelog/`. It mirrors the English file exactly in structure:

- the same `## <version> — <Month D, YYYY>` headings, in English: they are machine keys, and the generators write
  the date in Turkish (`6 Aralık 2026`);
- the same `###` subheadings, in English, in the same order;
- the same number of bullets in each section, in the same order, each translating its English twin;
- the app's Turkish name for the tool or page in the sentence (`- Başlangıç Öğeleri …`). In the older labelled
  entries the English label is the entry's key (`areaKey` in the app's release notes), so one English label always
  gets the same Turkish label, and a label is on both twins or on neither.

Write in a calm tone, address the reader as *sen*, keep product names (Finder, Liquid Glass, Thunderbolt) and
symbols (⌘, ⇧) as they are, quote buttons with the app's Turkish text, and use no exclamation marks.

`scripts/site/build-changelog.py --parity` checks the structure, with the pending fragments folded in; the site
check, `prepare.sh` and the release preflight run it, so neither a pull request nor a release can leave the files
out of step.

### What is generated from the changelogs

`scripts/site/build-changelog.py` is the one parser of both files:

| Output | Command | Where it goes |
| --- | --- | --- |
| `site/changelog/`, `site/tr/changelog/`, landing page version, date and highlights, sitemap dates | `make site-changelog` | committed; `scripts/check/site.sh` fails when stale |
| `en.lproj/ReleaseNotes.json`, `tr.lproj/ReleaseNotes.json` | `--release-notes <dir>` | built into the app by `scripts/build/build-app.sh` |

The release notes files hold every released version (never `Unreleased`), newest first, as plain text:

```json
{ "schema": 1,
  "releases": [
    { "version": "1.3.1", "date": "2026-12-06",
      "sections": [ { "kind": "features",
                      "items": [ { "area": "Startup Items", "areaKey": "Startup Items", "text": "…" } ] } ] } ] }
```

`kind` is the subheading in lower case; `area` is the label in the file's language and `areaKey` the English
label in both files, both empty for an entry without a label. Inline markup is removed and intro paragraphs are left out. A change to this shape is a
change to the app's contract: raise `schema` and update the app's decoder in the same pull request.

## What the pipeline does

1. Checks the tag against `Info.plist`.
2. Preflight (`scripts/release/release-checks.sh preflight`): the tagged commit is on `main`, `CHANGELOG.md` and
   `CHANGELOG.tr.md` have entries for the version and mirror each other, and `CFBundleVersion` is higher than the
   previous tag's. These fail in seconds instead of after the build.
3. Checks that the CI run of the push to `main` passed for the tagged commit: its content passed `make verify`, in
   that run or in the earlier one that tested exactly the same content.
4. Imports the Developer ID certificate into a temporary keychain.
5. Builds the signed Apple Silicon app (including the helper, widget and network
   filter) and checks that the app, the helper and every extension are signed by the release team. A
   component without a team would make the privileged helper trust its bundle identifier alone. The app and
   helper executables are stripped of their debug symbols, which `scripts/build/build-app.sh` first writes to
   `.build/dSYMs` (zipped as `MacPocket-<version>-macOS-arm64-dSYMs.zip` for symbolicating crash reports).
6. Notarizes and staples the app.
7. Builds, notarizes and staples the disk image.
8. Signs the update zip with the Sparkle EdDSA key, generates `appcast.xml` with the release notes in English and
   Turkish (`<description xml:lang="…">`; Sparkle shows the app's language), signs the feed itself with the same
   key and checks that signature against `SUPublicEDKey` (`scripts/release/make-appcast.sh`).
9. Creates the GitHub release with the zip, the dSYMs zip, the dmg, a version-less copy of the dmg (the website's download link), `SHA256SUMS` and `appcast.xml`.
10. Deletes the temporary keychain and signing material.
11. A second job (`verify-published`) downloads the published assets and checks the checksums, that the
    version-less dmg equals the versioned one, the appcast version, build, URL and archive length, its release notes
    in both languages, the feed signature against `SUPublicEDKey`, the notarization ticket and Gatekeeper's verdict. A failure leaves the release up but turns the run red.

The app's `SUFeedURL` points at `releases/latest/download/appcast.xml`, so
publishing a release is what ships the update to existing installs.

## Secrets

| Secret | Purpose |
| --- | --- |
| `MACOS_CERTIFICATE_P12`, `MACOS_CERTIFICATE_PASSWORD` | Developer ID Application certificate |
| `APPLE_TEAM_ID` | Team for signing and notarization |
| `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD` | Notarization credentials |
| `MACPOCKET_FILTER_HOST_PROFILE`, `MACPOCKET_FILTER_PROVIDER_PROFILE` | Provisioning profiles for the network filter |
| `SPARKLE_ED_PRIVATE_KEY` | Signs update archives and the appcast; the public key is in `Info.plist` |

Never commit signing inputs; `.gitignore` excludes certificates and profiles.

## Renewing the signing certificate

The Developer ID Application certificate expires. Apps that are already signed and notarized keep working
after that, but new releases cannot be signed until it is replaced. Check the expiry of a published build:

```sh
codesign -d --extract-certificates MacPocket.app && openssl x509 -inform DER -in codesign0 -noout -enddate
```

The 1.0.0 certificate expires on **February 1, 2027**. Renew it at least a month before:

1. The Account Holder of the signing team creates a new *Developer ID Application* certificate
   (a certificate signing request from the Mac that will hold the key) and exports it as `.p12`.
2. In the developer portal, edit both provisioning profiles (the app and the network filter) and tick the new
   certificate. A profile that does not list the signing certificate makes the system extension fail to activate.
3. Update the repository secrets `MACOS_CERTIFICATE_P12`, `MACOS_CERTIFICATE_PASSWORD`,
   `MACPOCKET_FILTER_HOST_PROFILE` and `MACPOCKET_FILTER_PROVIDER_PROFILE` (profiles are base64-encoded).
4. Cut a patch release and check the new build with `spctl -a -vv` and `stapler validate`.

Keep the team the same: the bundle identifiers, the helper's client requirement and installed copies are tied to it.

The Sparkle private key exists only as the `SPARKLE_ED_PRIVATE_KEY` secret. GitHub never shows a secret again, so
keep an offline copy; without it no update can be published to installed copies. From 1.3.2 the app sets
`SURequireSignedFeed` and `SUVerifyUpdateBeforeExtraction`: it refuses an appcast that this key did not sign and
checks an update's signature before unpacking it. Earlier versions (1.0.0 to 1.3.1, all on Sparkle 2.10.1) ignore
the feed signature, so they accept the signed feed and update to a version that requires it.

## Rolling back

Publish a new patch release. Sparkle clients follow whichever appcast `latest` serves, so a fixed patch release
supersedes a bad one.

Do not delete the latest release to fall back to an older one. From 1.3.2 the app requires a signed appcast
([ADR 0009](../decisions/0009-require-a-signed-update-feed.md)); the appcasts of 1.3.1 and earlier are unsigned, so
if `latest` served one of them again, every install of 1.3.2 or later would refuse it and stop finding updates.
Deleting a release is only safe while the release before it also has a signed appcast.
