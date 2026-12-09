# Changelog fragments

A pull request with a change users can notice (`feat`, `fix`, `perf`) adds its release notes here as one new
file instead of editing `CHANGELOG.md` and `CHANGELOG.tr.md`. Two open pull requests then never change the same
lines, so merging one does not put the others in conflict.

Name the file after the branch, in lower-case letters, digits and dashes: `fix/disk-cleaner-trash` becomes
`changelog.d/fix-disk-cleaner-trash.md`. It holds the English entries under `## en` and the same entries in
Turkish under `## tr`, in the [changelog format](../docs/development/releasing.md#changelog-format):

```markdown
## en

### Fixed
- **Disk Cleaner:** The automatic clean says the files moved to the Trash.

## tr

### Fixed
- **Disk Temizleyici:** Otomatik temizlik dosyaların Çöp Kutusu’na taşındığını söyler.
```

Use the subheadings and the order of the format, one or more bullets under each, and the
[Turkish rules](../docs/development/releasing.md#turkish-release-notes): the Turkish part mirrors the English one
bullet for bullet. `make verify-localizations` checks it. `scripts/release/prepare.sh` folds the fragments into the
release's section of both changelogs, in file name order, and deletes them.
