#!/usr/bin/python3 -I
"""Generates what depends on the release notes, from CHANGELOG.md and its Turkish twin CHANGELOG.tr.md.

The two changelogs are the single source for release notes; what is generated from them is committed (the site)
or built into the app (the release notes files), and scripts/check/site.sh fails when the two disagree. Only
released versions are published: `## Unreleased` never reaches the site or the app, so the site can be updated
without cutting a release. The format contract is the one documented in docs/development/releasing.md:
`## <version> — <Month D, YYYY>`, `### <Section>`, `- **Area:** sentence` bullets. CHANGELOG.tr.md mirrors
CHANGELOG.md: the same headings (in English, they are machine keys), the same subheadings and the same number of
bullets in each, with translated text; the parity check below enforces it.

Generated:
  - site/changelog/index.html and site/tr/changelog/index.html, the whole pages;
  - the version, the release date, the minimum macOS version and the release highlights on the landing pages,
    between `<!--release:NAME-->` and `<!--/release:NAME-->` markers (NAME: version, date, macos, highlights,
    jsonld), and the `lastmod` elements of the changelogs in site/sitemap.xml (marker: lastmod);
  - with --release-notes, <dir>/en.lproj/ReleaseNotes.json and <dir>/tr.lproj/ReleaseNotes.json, which
    scripts/build/build-app.sh copies into the app bundle (schema: release_notes below);
  - with --appcast-notes, one release's notes as HTML in both languages, as JSON {"en": …, "tr": …}, for the
    Sparkle feed that scripts/release/make-appcast.sh writes.

Pending entries live in changelog.d/ fragments until a release (see "changelog fragments" below). Every check
that reads `## Unreleased` folds them in first; `--fold` writes the folded changelogs for scripts/release/prepare.sh.

usage: build-changelog.py                                 write the site files
       build-changelog.py --check                         fail when a site file is out of date
       build-changelog.py --parity [<en.md> <tr.md>]      fail when the Turkish changelog (with the fragments next to
                                                          the English one) does not mirror the English one
       build-changelog.py --fold <en.md> <tr.md> <dir>    write both changelogs with the fragments folded in into <dir>
                                                          and print the fragment paths, one per line
       build-changelog.py --release-notes <dir>           write the app's release notes files
       build-changelog.py --appcast-notes <version> <repository URL>   print one release's notes for the feed
       build-changelog.py --self-test
"""
import collections
import datetime
import html
import json
import pathlib
import plistlib
import re
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
SOURCES = {"en": ROOT / "CHANGELOG.md", "tr": ROOT / "CHANGELOG.tr.md"}
PAGES = {"en": ROOT / "site" / "changelog" / "index.html", "tr": ROOT / "site" / "tr" / "changelog" / "index.html"}
INFO_PLIST = ROOT / "Resources" / "Info.plist"
LANDING = {"en": ROOT / "site" / "index.html", "tr": ROOT / "site" / "tr" / "index.html"}
SITEMAP = ROOT / "site" / "sitemap.xml"
HEADING = re.compile(r"^## (\d+\.\d+\.\d+) — (\w+ \d{1,2}, \d{4})$")
# A line that reads like a bullet or its continuation: another list marker, "-" without a space, indentation.
BULLET_LOOKALIKE = re.compile(r"^(\s|[-*+•])")
ENTRY = re.compile(r"^\*\*(.+?):\*\*\s*(.+)$")
MARKER = re.compile(r"<!--release:(\w+)-->(.*?)<!--/release:\1-->", re.S)
UNRELEASED = "Unreleased"
SECTIONS = ("Features", "Improved", "Changed", "Fixed", "Removed", "Security")
MONTHS = {
    "en": ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"],
    "tr": ["Ocak", "Şubat", "Mart", "Nisan", "Mayıs", "Haziran", "Temmuz", "Ağustos", "Eylül", "Ekim", "Kasım", "Aralık"],
}
DOWNLOAD = "https://github.com/doancan/MacPocket/releases/latest/download/MacPocket-macOS-arm64.dmg"
HIGHLIGHT_SECTIONS = ("Features", "Improved")
HIGHLIGHT_LIMIT = 4
RELEASE_NOTES_SCHEMA = 1
# The longest an entry's text (after its area label) may be. Entries are read as one line in What's New, the
# update dialog and the GitHub release; a longer change is split into several entries with the same area.
ENTRY_LIMIT = 160


def inline(text):
    """Escapes, then renders the only inline markup the changelog uses: **bold** and `code`."""
    text = html.escape(text, quote=False)
    text = re.sub(r"`([^`]+)`", r"<code>\1</code>", text)
    return re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", text)


def plain(text):
    """The text without its inline markup: links keep their label, **bold** and `code` their content."""
    text = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", text)
    text = re.sub(r"`([^`]+)`", r"\1", text)
    return re.sub(r"\*\*([^*]+)\*\*", r"\1", text)


def parse(markdown, include_unreleased=False):
    """The releases, newest first. With include_unreleased the `## Unreleased` section is kept as a release whose
    version is "Unreleased" and whose date is None, so the parity check can compare it too."""
    releases = []
    for number, line in enumerate(markdown.splitlines(), start=1):
        if line.startswith("## "):
            match = HEADING.match(line)
            # Only the section being collected for the next release may be left out of the page. Any other
            # heading that does not read "## X.Y.Z — Month D, YYYY" would drop a release from the site while
            # every check stayed green.
            if not match and line.strip() != f"## {UNRELEASED}":
                raise ValueError(f'unrecognised heading {line!r}; use "## X.Y.Z — Month D, YYYY" (em dash) or "## Unreleased"')
            if match:
                releases.append({"version": match[1], "date": match[2], "intro": [], "sections": []})
            else:
                releases.append({"version": UNRELEASED, "date": None, "intro": [], "sections": []} if include_unreleased else None)
        elif releases and releases[-1] is not None:
            current = releases[-1]
            if line.startswith("### "):
                current["sections"].append((line[4:].strip(), []))
            elif line.startswith("- ") and current["sections"]:
                current["sections"][-1][1].append(line[2:].strip())
            elif line.strip() and not current["sections"] and not BULLET_LOOKALIKE.match(line):
                current["intro"].append(line.strip())
            elif line.strip():
                # Anything else would vanish from the site and the app while every check stayed green.
                raise ValueError(f'line {number} in {current["version"]}: {line.strip()[:50]!r} is not a "- **Area:** text" bullet, '
                                 'a "### Section" heading or (before the first subheading) an intro paragraph; '
                                 'write each bullet on one line, starting at the left margin with "- "')
    return [r for r in releases if r]


def released(releases):
    return [r for r in releases if r["version"] != UNRELEASED]


def entry(item):
    """(area, text) of a `**Area:** text` bullet, or None when the bullet has no area."""
    match = ENTRY.match(item)
    return (match[1], match[2]) if match else None


# --- parity of the two changelogs -----------------------------------------------------------------------------

def parity(english, turkish):
    """Every way the Turkish releases fail to mirror the English ones, as readable problems (empty: in step).

    Both lists come from parse(..., include_unreleased=True). Checked: the same versions and dates in the same
    order, the same known subheadings in each release, the same number of bullets in each section and of intro
    paragraphs, every bullet in `**Area:** text` form in both files with at most ENTRY_LIMIT characters of text,
    and one Turkish label per English area label across all releases (the English label is the area's key, so it
    must always mean the same thing)."""
    problems = []
    for name, releases in (("CHANGELOG.md", english), ("CHANGELOG.tr.md", turkish)):
        versions = [r["version"] for r in releases]
        problems += [f"{name}: version {v} appears more than once" for v in dict.fromkeys(versions) if versions.count(v) > 1]
        for release in releases:
            titles = [title for title, _ in release["sections"]]
            problems += [f"{name} {release['version']}: subheading {t!r} appears more than once" for t in dict.fromkeys(titles) if titles.count(t) > 1]
    if problems:
        return problems
    english_heads = [(r["version"], r["date"]) for r in english]
    turkish_heads = [(r["version"], r["date"]) for r in turkish]
    if english_heads != turkish_heads:
        missing = [v for v, _ in english_heads if v not in {t for t, _ in turkish_heads}]
        extra = [v for v, _ in turkish_heads if v not in {e for e, _ in english_heads}]
        detail = f"missing {', '.join(missing)}" if missing else f"extra {', '.join(extra)}" if extra else "a different order or date"
        return [f"CHANGELOG.tr.md releases differ from CHANGELOG.md ({detail})"]
    labels = collections.defaultdict(set)
    for en_release, tr_release in zip(english, turkish):
        version = en_release["version"]
        en_titles = [title for title, _ in en_release["sections"]]
        tr_titles = [title for title, _ in tr_release["sections"]]
        unknown = [title for title in en_titles + tr_titles if title not in SECTIONS]
        if unknown:
            problems.append(f"{version}: unknown subheading {unknown[0]!r}; use only {', '.join(SECTIONS)}")
            continue
        if en_titles != tr_titles:
            problems.append(f"{version}: subheadings differ ({', '.join(en_titles) or 'none'} in CHANGELOG.md, {', '.join(tr_titles) or 'none'} in CHANGELOG.tr.md)")
            continue
        if len(en_release["intro"]) != len(tr_release["intro"]):
            problems.append(f"{version}: {len(en_release['intro'])} intro paragraphs in CHANGELOG.md, {len(tr_release['intro'])} in CHANGELOG.tr.md")
        for (title, en_items), (_, tr_items) in zip(en_release["sections"], tr_release["sections"]):
            if len(en_items) != len(tr_items):
                problems.append(f"{version} {title}: {len(en_items)} entries in CHANGELOG.md, {len(tr_items)} in CHANGELOG.tr.md")
                continue
            for number, (en_item, tr_item) in enumerate(zip(en_items, tr_items), start=1):
                en_entry, tr_entry = entry(en_item), entry(tr_item)
                for name, parsed, raw in (("CHANGELOG.md", en_entry, en_item), ("CHANGELOG.tr.md", tr_entry, tr_item)):
                    if parsed is None:
                        problems.append(f"{version} {title} #{number}: {name} entry does not read '- **Area:** text': {raw[:60]!r}")
                    elif len(plain(parsed[1])) > ENTRY_LIMIT:
                        problems.append(f"{version} {title} #{number}: {name} entry is {len(plain(parsed[1]))} characters; "
                                        f"keep it to {ENTRY_LIMIT} or split it into entries with the same area: {raw[:60]!r}")
                if en_entry and tr_entry:
                    labels[en_entry[0]].add(tr_entry[0])
    for area, translations in sorted(labels.items()):
        if len(translations) > 1:
            problems.append(f"area {area!r} is translated as {' and '.join(sorted(translations))}; use one Turkish label")
    return problems


def load_both(english_path=SOURCES["en"], turkish_path=SOURCES["tr"], include_unreleased=True):
    """Both changelogs parsed, after the parity check (ValueError when it fails). With include_unreleased the
    pending fragments next to the English changelog are folded into the `## Unreleased` sections first, so they are
    checked like any entry. Without it the `## Unreleased` sections and the fragments are neither returned nor
    compared: a local build only needs the released versions."""
    english_text = pathlib.Path(english_path).read_text(encoding="utf-8")
    turkish_text = pathlib.Path(turkish_path).read_text(encoding="utf-8")
    if include_unreleased:
        fragments = load_fragments(fragment_directory(english_path))
        english_text, turkish_text = fold(english_text, fragments, "en"), fold(turkish_text, fragments, "tr")
    english = parse(english_text, include_unreleased)
    turkish = parse(turkish_text, include_unreleased)
    problems = parity(english, turkish)
    if problems:
        raise ValueError("the changelogs are not in step:\n  " + "\n  ".join(problems))
    return english, turkish


# --- changelog fragments --------------------------------------------------------------------------------------
# A pull request does not edit the changelogs: it adds one fragment, changelog.d/<name>.md, so two open pull
# requests never change the same lines (docs/decisions/0015-changelog-fragments.md). A fragment holds the entries
# in both languages, in the changelogs' own format:
#
#   ## en
#
#   ### Fixed
#   - **Disk Cleaner:** One sentence.
#
#   ## tr
#
#   ### Fixed
#   - **Disk Temizleyici:** Bir cümle.
#
# scripts/release/prepare.sh folds the fragments into the release's section and deletes them.

FRAGMENT_DIRECTORY = "changelog.d"
FRAGMENT_NAME = re.compile(r"^[a-z0-9][a-z0-9-]*\.md$")
FRAGMENT_README = "README.md"
FINDER_METADATA = ".DS_Store"
LANGUAGES = ("en", "tr")
UNRELEASED_SECTION = re.compile(r"^## Unreleased[ \t]*\n(.*?)(?=^## |\Z)", re.M | re.S)


def fragment_directory(english_path):
    """The fragments belong to the changelogs next to them, so a check of other changelogs never reads these."""
    return pathlib.Path(english_path).resolve().parent / FRAGMENT_DIRECTORY


def fragment_paths(directory):
    """The fragment files in `directory`, sorted by name: the order their entries are folded in. A missing
    directory has none. Any other file except README.md and Finder's .DS_Store is an error, so a misnamed fragment
    cannot be left out of a release without anyone noticing."""
    directory = pathlib.Path(directory)
    if not directory.is_dir():
        return []
    paths = []
    for path in sorted(directory.iterdir(), key=lambda p: p.name):
        if path.name in (FRAGMENT_README, FINDER_METADATA):
            continue
        if not path.is_file() or not FRAGMENT_NAME.match(path.name):
            raise ValueError(f"{FRAGMENT_DIRECTORY}/{path.name} is not a fragment; name it like fix-disk-cleaner-trash.md "
                             "(lower-case letters, digits and dashes)")
        paths.append(path)
    return paths


def parse_fragment(text, name):
    """{"en": release, "tr": release} of one fragment, each release as parse() returns it. ValueError when the
    fragment is not "## en" then "## tr", each with at least one section of `- **Area:** text` bullets."""
    lines = {}
    current = None
    for number, line in enumerate(text.splitlines(), start=1):
        if line.startswith("## "):
            language = line[3:].strip()
            expected = LANGUAGES[len(lines)] if len(lines) < len(LANGUAGES) else None
            if language != expected:
                raise ValueError(f'{name} line {number}: {line.strip()!r}; a fragment has "## en" and then "## tr", each once')
            current = lines[language] = []
        elif current is not None:
            current.append(line)
        elif line.strip():
            raise ValueError(f'{name} line {number}: {line.strip()[:50]!r} comes before "## en"')
    if tuple(lines) != LANGUAGES:
        raise ValueError(f'{name}: a fragment has "## en" and then "## tr", each once')
    fragment = {}
    for language, body in lines.items():
        try:
            [release] = parse(f"## {UNRELEASED}\n" + "\n".join(body), include_unreleased=True)
        except ValueError as error:
            raise ValueError(f"{name} ({language}): {error}") from None
        if release["intro"]:
            raise ValueError(f"{name} ({language}): {release['intro'][0][:50]!r} is not under a \"### Section\" heading")
        if not release["sections"] or any(not items for _, items in release["sections"]):
            raise ValueError(f"{name} ({language}): every \"### Section\" needs at least one '- **Area:** text' bullet")
        fragment[language] = release
    return fragment


def load_fragments(directory):
    """The fragments in `directory` as (path, fragment) pairs, in folding order, each checked on its own: its
    Turkish part must mirror its English part (ValueError listing every problem)."""
    fragments, problems = [], []
    for path in fragment_paths(directory):
        name = f"{FRAGMENT_DIRECTORY}/{path.name}"
        try:
            fragment = parse_fragment(path.read_text(encoding="utf-8"), name)
        except ValueError as error:
            problems.append(str(error))
            continue
        problems += [f"{name}: {problem}" for problem in parity([fragment["en"]], [fragment["tr"]])]
        fragments.append((path, fragment))
    if problems:
        raise ValueError("the changelog fragments are not valid:\n  " + "\n  ".join(problems))
    return fragments


def fold(markdown, fragments, language):
    """`markdown` with the `language` entries of `fragments` added to its `## Unreleased` section: in each section
    after the entries already there, in the fragments' order, and the sections in SECTIONS order. Unchanged when
    there are no fragments."""
    if not fragments:
        return markdown
    match = UNRELEASED_SECTION.search(markdown)
    if not match:
        raise ValueError(f'the changelog has no "## {UNRELEASED}" section to add the fragments to')
    [release] = parse(f"## {UNRELEASED}\n" + match.group(1), include_unreleased=True)
    titles = [title for title, _ in release["sections"]]
    unknown = [title for title in titles if title not in SECTIONS]
    if unknown or len(set(titles)) != len(titles):
        raise ValueError(f"the {UNRELEASED} section must use each of {', '.join(SECTIONS)} at most once")
    sections = {title: list(items) for title, items in release["sections"]}
    for _, fragment in fragments:
        for title, items in fragment[language]["sections"]:
            sections.setdefault(title, []).extend(items)
    blocks = list(release["intro"])
    blocks += ["\n".join([f"### {title}"] + [f"- {item}" for item in sections[title]]) for title in SECTIONS if title in sections]
    body = f"## {UNRELEASED}\n\n" + "\n\n".join(blocks) + "\n\n"
    return markdown[:match.start()] + body + markdown[match.end():]


def write_folded(english_path, turkish_path, directory):
    """Writes both changelogs, with the pending fragments folded in, into `directory` under their own names, after
    the parity check, and returns the fragment paths. The sources and the fragments are left as they are."""
    fragments = load_fragments(fragment_directory(english_path))
    folded = {}
    for path, language in ((english_path, "en"), (turkish_path, "tr")):
        folded[pathlib.Path(path).name] = fold(pathlib.Path(path).read_text(encoding="utf-8"), fragments, language)
    texts = list(folded.values())
    problems = parity(parse(texts[0], include_unreleased=True), parse(texts[1], include_unreleased=True))
    if problems:
        raise ValueError("the changelogs are not in step:\n  " + "\n  ".join(problems))
    for name, text in folded.items():
        (pathlib.Path(directory) / name).write_text(text, encoding="utf-8")
    return [path for path, _ in fragments]


# --- release notes for the app --------------------------------------------------------------------------------

def release_notes(english, turkish):
    """{"en": document, "tr": document}, the app's release notes, from two changelogs that passed parity().

    Document: {"schema": 1, "releases": [{"version", "date" (ISO), "sections": [{"kind", "items": [{"area",
    "areaKey", "text"}]}]}]}, newest first, released versions only. `area` is the label in the document's
    language and `areaKey` the English label, the same in both documents, so the app can link an entry to its
    page whatever the language. Text is plain: inline markup is removed. Intro paragraphs are not included."""
    documents = {"en": [], "tr": []}
    for en_release, tr_release in zip(released(english), released(turkish)):
        sections = {"en": [], "tr": []}
        for (title, en_items), (_, tr_items) in zip(en_release["sections"], tr_release["sections"]):
            items = {"en": [], "tr": []}
            for en_item, tr_item in zip(en_items, tr_items):
                key = plain(entry(en_item)[0])
                for lang, item in (("en", en_item), ("tr", tr_item)):
                    area, text = entry(item)
                    items[lang].append({"area": plain(area), "areaKey": key, "text": plain(text)})
            for lang in sections:
                sections[lang].append({"kind": title.lower(), "items": items[lang]})
        for lang in documents:
            documents[lang].append({"version": en_release["version"], "date": iso(en_release["date"]), "sections": sections[lang]})
    return {lang: {"schema": RELEASE_NOTES_SCHEMA, "releases": releases} for lang, releases in documents.items()}


def appcast_html(release, lang, repository):
    """One release's notes as the HTML of Sparkle's update window: an <h3> per section, then its entries.

    Links to docs/ point at the release's tag in `repository`; other links that are not https keep their label."""
    def link(match):
        label, target = match.groups()
        if target.startswith("docs/"):
            target = f"{repository}/blob/v{release['version']}/{target}"
        return f'<a href="{html.escape(target, quote=True)}">{label}</a>' if target.startswith("https://") else label

    def markup(text):
        text = html.escape(text, quote=False)
        text = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", link, text)
        text = re.sub(r"`([^`]+)`", r"<code>\1</code>", text)
        return re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", text)

    titles = PAGE_TEXT[lang]["sections"]
    parts = []
    for title, items in release["sections"]:
        parts.append(f"<h3>{html.escape(titles.get(title, title))}</h3>")
        parts.append("<ul>")
        parts += [f"<li>{markup(item)}</li>" for item in items]
        parts.append("</ul>")
    return "\n".join(parts)


def appcast_notes(english, turkish, version, repository):
    """{"en": html, "tr": html} for one released version (ValueError when the changelogs have no such release)."""
    notes = {}
    for lang, releases in (("en", released(english)), ("tr", released(turkish))):
        release = next((r for r in releases if r["version"] == version), None)
        if release is None or not any(items for _, items in release["sections"]):
            raise ValueError(f"no release notes for {version}; run scripts/release/prepare.sh")
        notes[lang] = appcast_html(release, lang, repository)
    return notes


def write_release_notes(english, turkish, directory):
    for lang, document in release_notes(english, turkish).items():
        path = pathlib.Path(directory) / f"{lang}.lproj" / "ReleaseNotes.json"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(document, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
        print(f"wrote {path}")


# --- dates, highlights and landing pages ----------------------------------------------------------------------

def parse_date(date_text):
    return datetime.datetime.strptime(date_text, "%B %d, %Y").date()


def iso(date_text):
    return parse_date(date_text).isoformat()


def localized_date(date_text, lang):
    """Month names are spelled out here, not taken from the locale, so the output never depends on the machine."""
    day = parse_date(date_text)
    if lang == "tr":
        return f"{day.day} {MONTHS['tr'][day.month - 1]} {day.year}"
    return f"{MONTHS['en'][day.month - 1]} {day.day}, {day.year}"


def minimum_macos(plist_path=INFO_PLIST):
    """The major version of LSMinimumSystemVersion ("27.0" -> "27")."""
    with open(plist_path, "rb") as handle:
        return str(plistlib.load(handle)["LSMinimumSystemVersion"]).split(".")[0]


def highlights(release, limit=HIGHLIGHT_LIMIT):
    """Up to `limit` (area, sentence) pairs from the release's Features, then Improved entries, one per area.

    The sentence is the entry up to its first colon, semicolon or full stop, so a long entry reads as one line."""
    found, seen = [], set()
    for wanted in HIGHLIGHT_SECTIONS:
        for title, items in release["sections"]:
            if title != wanted:
                continue
            for item in items:
                parsed = entry(item)
                if not parsed or parsed[0] in seen:
                    continue
                seen.add(parsed[0])
                sentence = re.split(r"(?<=[.;:])\s", parsed[1], maxsplit=1)[0].rstrip(".;: ")
                found.append((parsed[0], sentence + "."))
                if len(found) == limit:
                    return found
    return found


def highlights_html(release):
    rows = [f"          <li><strong>{inline(area)}</strong><span>{inline(sentence)}</span></li>" for area, sentence in highlights(release)]
    return "\n" + "\n".join(rows) + "\n" if rows else "\n"


STRUCTURED = {
    "en": {"url": "https://macpocket.app/", "os": "macOS {macos} or later, Apple Silicon",
           "description": "A native macOS app for Apple Silicon: live system readings, disk cleanup, network diagnosis and everyday "
                          "tools in one window. Open source and local-first."},
    "tr": {"url": "https://macpocket.app/tr/", "os": "macOS {macos} veya üstü, Apple Silicon",
           "description": "Apple Silicon için yerel bir macOS uygulaması: canlı sistem ölçümleri, disk temizliği, ağ tanılama ve günlük "
                          "araçlar tek pencerede. Açık kaynak, verilerin Mac'inde kalır."},
}


def structured_data(release, lang, macos):
    """The schema.org description of the app as a whole <script> element. It is generated, not marked up in place:
    an HTML comment inside the JSON would become part of its text."""
    text = STRUCTURED[lang]
    data = {
        "@context": "https://schema.org", "@type": "SoftwareApplication", "name": "MacPocket",
        "applicationCategory": "UtilitiesApplication", "operatingSystem": text["os"].format(macos=macos),
        "softwareVersion": release["version"], "description": text["description"], "url": text["url"],
        "downloadUrl": DOWNLOAD, "image": "https://macpocket.app/assets/overview-en-light.png",
        "license": "https://github.com/doancan/MacPocket/blob/main/LICENSE", "isAccessibleForFree": True,
        "inLanguage": ["en", "tr"], "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
        "sameAs": ["https://github.com/doancan/MacPocket"],
    }
    body = json.dumps(data, indent=2, ensure_ascii=False).replace("</", "<\\/")
    return '\n  <script type="application/ld+json">\n' + body + "\n  </script>\n  "


def landing_values(release, lang, plist_path=INFO_PLIST):
    macos = minimum_macos(plist_path)
    return {"version": release["version"], "date": localized_date(release["date"], lang), "lastmod": f"<lastmod>{iso(release['date'])}</lastmod>",
            "macos": macos, "highlights": highlights_html(release), "jsonld": structured_data(release, lang, macos)}


def fill(markup, values, name="page", required=("version", "date", "jsonld")):
    """Replaces what sits between each release marker pair. A marker nobody can fill is an error, never a blank."""
    found = set()

    def replace(match):
        key = match[1]
        if key not in values:
            raise ValueError(f"{name}: unknown marker release:{key}")
        found.add(key)
        return f"<!--release:{key}-->{values[key]}<!--/release:{key}-->"

    result = MARKER.sub(replace, markup)
    for key in required:
        if key not in found:
            raise ValueError(f"{name}: no <!--release:{key}--> marker")
    return result


# --- changelog pages ------------------------------------------------------------------------------------------

PAGE_TEXT = {
    "en": {
        "source": "CHANGELOG.md", "home": "/", "path": "/changelog/",
        "title": "MacPocket changelog – release notes for every version",
        "description": "Release notes for every MacPocket version: new features, improvements, changes, fixes and security updates.",
        "og_description": "New features, improvements, changes, fixes and security updates in every MacPocket release.",
        "image": "https://macpocket.app/assets/overview-en-light.png", "feed_title": "MacPocket releases",
        "skip": "Skip to content", "nav_label": "Main", "footer_label": "Footer",
        "nav": [("/#inside", "What's inside"), ("/#new", "What's new"), ("/#trust", "Trust"), ("/#faq", "FAQ")],
        "changelog": "Changelog", "other": ("/tr/changelog/", "tr", "Türkçe"),
        "intro": "What changed in each release. The latest version is {latest}; MacPocket also offers new versions itself: choose MacPocket › Check for Updates.",
        "download_latest": "Download {latest}", "versions": "Versions", "latest_badge": "Latest",
        "sections": {title: title for title in SECTIONS},
        "footer": {"version": "Version {version} · MIT License · © 2026 MacPocket contributors", "download": "Download",
                   "releases": "Releases", "source": "Source code", "issues": "Issues", "security": "Security policy",
                   "catalog": "Feature catalog", "notices": "Third-party notices"},
    },
    "tr": {
        "source": "CHANGELOG.tr.md", "home": "/tr/", "path": "/tr/changelog/",
        "title": "MacPocket değişiklik günlüğü – her sürümün notları",
        "description": "Her MacPocket sürümünün notları: yeni özellikler, iyileştirmeler, değişiklikler, düzeltmeler ve güvenlik güncellemeleri.",
        "og_description": "Her MacPocket sürümündeki yeni özellikler, iyileştirmeler, değişiklikler, düzeltmeler ve güvenlik güncellemeleri.",
        "image": "https://macpocket.app/assets/overview-tr-light.png", "feed_title": "MacPocket sürümleri",
        "skip": "İçeriğe geç", "nav_label": "Ana menü", "footer_label": "Alt menü",
        "nav": [("/tr/#icerik", "İçinde neler var"), ("/tr/#yenilikler", "Yenilikler"), ("/tr/#guven", "Güven"), ("/tr/#sss", "Sık sorulanlar")],
        "changelog": "Değişiklik günlüğü", "other": ("/changelog/", "en", "English"),
        "intro": "Her sürümde neyin değiştiği. En yeni sürüm {latest}; MacPocket yeni sürümleri kendisi de sunar: MacPocket › Güncellemeleri Denetle… menüsünü seç.",
        "download_latest": "{latest} sürümünü indir", "versions": "Sürümler", "latest_badge": "En yeni",
        "sections": {"Features": "Yeni özellikler", "Improved": "İyileştirmeler", "Changed": "Değişiklikler",
                     "Fixed": "Düzeltmeler", "Removed": "Kaldırılanlar", "Security": "Güvenlik"},
        "footer": {"version": "Sürüm {version} · MIT Lisansı · © 2026 MacPocket katkıda bulunanlar", "download": "İndir",
                   "releases": "Sürümler", "source": "Kaynak kodu", "issues": "Sorunlar", "security": "Güvenlik politikası",
                   "catalog": "Özellik kataloğu", "notices": "Üçüncü taraf bildirimleri"},
    },
}


def anchor(version):
    return "v" + version.replace(".", "-")


def footer(text, latest):
    words = text["footer"]
    other_href, other_lang, other_name = text["other"]
    return f"""  <footer>
    <div class="wrap">
      <div class="foot-brand">
        <a class="brand" href="{text['home']}"><img src="/assets/logo-96.png" alt="" width="28" height="28">MacPocket</a>
        <p>{words['version'].format(version=latest)}</p>
      </div>
      <nav class="foot-links" aria-label="{text['footer_label']}">
        <ul>
          <li><a href="{DOWNLOAD}">{words['download']}</a></li>
          <li><a href="{text['path']}">{text['changelog']}</a></li>
          <li><a href="https://github.com/doancan/MacPocket/releases">{words['releases']}</a></li>
        </ul>
        <ul>
          <li><a href="https://github.com/doancan/MacPocket">{words['source']}</a></li>
          <li><a href="https://github.com/doancan/MacPocket/issues">{words['issues']}</a></li>
          <li><a href="https://github.com/doancan/MacPocket/blob/main/SECURITY.md">{words['security']}</a></li>
        </ul>
        <ul>
          <li><a href="https://github.com/doancan/MacPocket/blob/main/docs/features/catalog.md">{words['catalog']}</a></li>
          <li><a href="https://github.com/doancan/MacPocket/blob/main/THIRD_PARTY_NOTICES.md">{words['notices']}</a></li>
          <li><a href="{other_href}" hreflang="{other_lang}" lang="{other_lang}">{other_name}</a></li>
        </ul>
      </nav>
    </div>
  </footer>"""


def render(releases, lang="en"):
    """The whole changelog page of one language from its released versions."""
    text = PAGE_TEXT[lang]
    latest = releases[0]["version"]
    url = "https://macpocket.app" + text["path"]
    other_href, other_lang, other_name = text["other"]
    alternates = "\n".join(f'  <link rel="alternate" hreflang="{code}" href="https://macpocket.app{PAGE_TEXT[target]["path"]}">'
                           for code, target in (("en", "en"), ("tr", "tr"), ("x-default", "en")))
    nav = "\n".join(f'        <a href="{href}">{html.escape(label, quote=False)}</a>' for href, label in text["nav"])
    versions = "\n".join(f'        <li><a href="#{anchor(r["version"])}">{r["version"]}</a></li>' for r in releases)
    blocks = []
    for number, release in enumerate(releases):
        version = release["version"]
        badge = f' <span class="badge-latest">{text["latest_badge"]}</span>' if number == 0 else ""
        parts = [f'      <section class="release" id="{anchor(version)}">',
                 f'        <h2>{version}{badge} <time datetime="{iso(release["date"])}">{localized_date(release["date"], lang)}</time></h2>']
        parts += [f"        <p>{inline(paragraph)}</p>" for paragraph in release["intro"]]
        for title, items in release["sections"]:
            parts.append(f'        <h3 class="kind-{html.escape(title.lower())}">{html.escape(text["sections"].get(title, title))}</h3>')
            parts.append("        <ul>")
            parts += [f"          <li>{inline(item)}</li>" for item in items]
            parts.append("        </ul>")
        parts.append("      </section>")
        blocks.append("\n".join(parts))
    body = "\n".join(blocks)
    return f"""<!doctype html>
<!-- Generated from {text['source']} by scripts/site/build-changelog.py. Do not edit by hand. -->
<html lang="{lang}">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{text['title']}</title>
  <meta name="description" content="{text['description']}">
  <meta name="theme-color" content="#0a5cff">
  <link rel="icon" href="/assets/logo-96.png" type="image/png" sizes="96x96">
  <link rel="apple-touch-icon" href="/assets/logo-180.png">
  <link rel="canonical" href="{url}">
{alternates}
  <link rel="alternate" type="application/atom+xml" title="{text['feed_title']}" href="https://github.com/doancan/MacPocket/releases.atom">
  <meta property="og:type" content="website">
  <meta property="og:site_name" content="MacPocket">
  <meta property="og:title" content="{text['title']}">
  <meta property="og:description" content="{text['og_description']}">
  <meta property="og:url" content="{url}">
  <meta property="og:image" content="{text['image']}">
  <meta name="twitter:card" content="summary_large_image">
  <link rel="stylesheet" href="/style.css">
</head>
<body>
  <a class="skip" href="#main">{text['skip']}</a>
  <header class="top">
    <div class="wrap">
      <a class="brand" href="{text['home']}"><img src="/assets/logo-96.png" alt="" width="32" height="32">MacPocket</a>
      <nav class="top-nav" aria-label="{text['nav_label']}">
{nav}
        <a href="{text['path']}" aria-current="page">{text['changelog']}</a>
        <a href="https://github.com/doancan/MacPocket">GitHub</a>
        <a href="{other_href}" hreflang="{other_lang}" lang="{other_lang}">{other_name}</a>
      </nav>
    </div>
  </header>

  <main id="main" class="wrap changelog">
    <div class="intro">
      <h1>{text['changelog']}</h1>
      <p>{text['intro'].format(latest=latest)}</p>
      <p><a class="button primary" href="{DOWNLOAD}">{text['download_latest'].format(latest=latest)}</a></p>
    </div>
    <nav class="versions" aria-label="{text['versions']}">
      <h2>{text['versions']}</h2>
      <ol>
{versions}
      </ol>
    </nav>
    <div class="releases">
{body}
    </div>
  </main>

{footer(text, latest)}
</body>
</html>
"""


# --- driver ---------------------------------------------------------------------------------------------------

def expected(english, turkish):
    """Every generated site file and what it must contain, from the released versions of both changelogs."""
    releases = {"en": released(english), "tr": released(turkish)}
    files = {PAGES[lang]: render(releases[lang], lang) for lang in PAGES}
    for lang, path in LANDING.items():
        files[path] = fill(path.read_text(encoding="utf-8"), landing_values(releases[lang][0], lang), str(path.relative_to(ROOT)))
    files[SITEMAP] = fill(SITEMAP.read_text(encoding="utf-8"), landing_values(releases["en"][0], "en"), "site/sitemap.xml", required=("lastmod",))
    return files


SAMPLE_EN = ("# Changelog\n\n## Unreleased\n\n### Fixed\n- **Tray:** Not released yet.\n\n"
             "## 2.0.0 — March 5, 2027\n\n### Features\n"
             "- **Benchmark:** A new page measures the CPU in standard units people can compare: CoreMark; STREAM.\n"
             "- **Benchmark:** A second entry for the same area.\n"
             "- **Disk Manager:** One page for every disk task. It replaces three pages.\n"
             "### Improved\n- **Menu bar:** Faster `refresh`, see [the guide](docs/a.md).\n### Fixed\n- **Notes:** Not a highlight.\n\n"
             "## 1.0.0 — January 9, 2026\n\nFirst release.\n\n### Features\n- **First:** The first release.\n")
SAMPLE_TR = ("# Değişiklik Günlüğü\n\n## Unreleased\n\n### Fixed\n- **Tepsi:** Henüz yayınlanmadı.\n\n"
             "## 2.0.0 — March 5, 2027\n\n### Features\n"
             "- **Performans:** Yeni bir sayfa CPU’yu karşılaştırılabilir birimlerle ölçer: CoreMark; STREAM.\n"
             "- **Performans:** Aynı alan için ikinci bir girdi.\n"
             "- **Disk Yöneticisi:** Her disk işi için tek sayfa. Üç sayfanın yerini alır.\n"
             "### Improved\n- **Menü çubuğu:** Daha hızlı `refresh`.\n### Fixed\n- **Notlar:** Öne çıkan değil.\n\n"
             "## 1.0.0 — January 9, 2026\n\nİlk sürüm.\n\n### Features\n- **İlk:** İlk sürüm.\n")


def self_test_parity():
    english, turkish = parse(SAMPLE_EN, include_unreleased=True), parse(SAMPLE_TR, include_unreleased=True)
    assert parity(english, turkish) == [], parity(english, turkish)
    assert [r["version"] for r in english] == ["Unreleased", "2.0.0", "1.0.0"]
    broken = {
        "a missing release": SAMPLE_TR.replace("## 1.0.0 — January 9, 2026\n\nİlk sürüm.\n\n### Features\n- **İlk:** İlk sürüm.\n", ""),
        "another date": SAMPLE_TR.replace("March 5, 2027", "March 6, 2027"),
        "a missing subheading": SAMPLE_TR.replace("### Improved\n", ""),
        "an extra entry": SAMPLE_TR.replace("- **Notlar:** Öne çıkan değil.\n", "- **Notlar:** Öne çıkan değil.\n- **Notlar:** Fazladan.\n"),
        "an untranslated Unreleased entry": SAMPLE_TR.replace("- **Tepsi:** Henüz yayınlanmadı.\n", ""),
        "an entry without an area": SAMPLE_TR.replace("- **Notlar:** Öne çıkan değil.", "- Öne çıkan değil."),
        "two labels for one area": SAMPLE_TR.replace("- **Performans:** Aynı alan", "- **Kıyaslama:** Aynı alan"),
        "a missing intro": SAMPLE_TR.replace("İlk sürüm.\n\n### Features", "### Features"),
        "an unknown subheading": SAMPLE_TR.replace("### Fixed\n- **Notlar:**", "### Bugs\n- **Notlar:**"),
        "a duplicated subheading": SAMPLE_TR.replace("### Improved\n", "### Features\n"),
        "an entry that is too long": SAMPLE_TR.replace("- **Notlar:** Öne çıkan değil.", "- **Notlar:** " + "uzun " * 40),
        "a duplicated version": SAMPLE_TR + "\n## 1.0.0 — January 9, 2026\n\n### Features\n- **İlk:** İlk sürüm.\n",
    }
    for name, markdown in broken.items():
        assert parity(english, parse(markdown, include_unreleased=True)), f"parity accepted {name}"


def self_test_parse_strict():
    for name, line in (("a star bullet", "* **Notlar:** Fazladan."), ("a bullet without a space", "-**Notlar:** Fazladan."),
                       ("an indented continuation", "  devamı"), ("a wrapped line", "devamı")):
        broken = SAMPLE_TR.replace("- **Notlar:** Öne çıkan değil.\n", f"- **Notlar:** Öne çıkan değil.\n{line}\n")
        try:
            parse(broken, include_unreleased=True)
        except ValueError:
            continue
        raise AssertionError(f"parse accepted {name}")
    for line in ("* **İlk:** Madde.", "-**İlk:** Madde."):
        try:
            parse(SAMPLE_TR.replace("İlk sürüm.\n\n### Features", f"İlk sürüm.\n{line}\n\n### Features"))
        except ValueError:
            continue
        raise AssertionError(f"parse accepted {line!r} in an intro")


FRAGMENT = ("## en\n\n### Features\n- **Tray:** A new entry.\n\n### Fixed\n- **Notes:** A fix.\n\n"
            "## tr\n\n### Features\n- **Tepsi:** Yeni bir girdi.\n\n### Fixed\n- **Notlar:** Bir düzeltme.\n")


def self_test_fragments():
    fragment = parse_fragment(FRAGMENT, "f.md")
    assert fragment["tr"]["sections"] == [("Features", ["**Tepsi:** Yeni bir girdi."]), ("Fixed", ["**Notlar:** Bir düzeltme."])], fragment
    broken = {
        "no Turkish part": FRAGMENT.split("## tr")[0],
        "Turkish first": "## tr\n### Fixed\n- **Notlar:** x.\n## en\n### Fixed\n- **Notes:** x.\n",
        "a language twice": FRAGMENT + "\n## en\n### Fixed\n- **Notes:** x.\n",
        "another language": FRAGMENT.replace("## tr", "## de"),
        "text before the English part": "note\n" + FRAGMENT,
        "text outside a section": FRAGMENT.replace("## tr\n\n", "## tr\n\nnot a bullet\n\n"),
        "a section without bullets": FRAGMENT.replace("### Fixed\n- **Notes:** A fix.\n", "### Fixed\n"),
        "no section": "## en\n\n## tr\n",
        "a wrapped bullet": FRAGMENT.replace("- **Notes:** A fix.\n", "- **Notes:** A fix\n  that wraps.\n"),
    }
    for name, text in broken.items():
        try:
            parse_fragment(text, "f.md")
        except ValueError:
            continue
        raise AssertionError(f"parse_fragment accepted {name}")

    folded = fold(SAMPLE_EN, [("f.md", fragment)], "en")
    unreleased = parse(folded, include_unreleased=True)[0]
    assert unreleased["sections"] == [("Features", ["**Tray:** A new entry."]), ("Fixed", ["**Tray:** Not released yet.", "**Notes:** A fix."])], unreleased
    assert folded.endswith(SAMPLE_EN[SAMPLE_EN.index("## 2.0.0"):]), "folding changed a released version"
    assert fold(SAMPLE_EN, [], "en") == SAMPLE_EN
    with_intro = SAMPLE_EN.replace("## Unreleased\n\n", "## Unreleased\n\nPara one.\n\nPara two.\n\n")
    assert "## Unreleased\n\nPara one.\n\nPara two.\n\n### Features" in fold(with_intro, [("f.md", fragment)], "en"), "fold merged the intro paragraphs"
    empty = SAMPLE_EN.replace("### Fixed\n- **Tray:** Not released yet.\n", "")
    assert parse(fold(empty, [("f.md", fragment)], "en"), include_unreleased=True)[0]["sections"] == fragment["en"]["sections"]
    for bad in (SAMPLE_EN.replace("## Unreleased", "## 3.0.0 — April 1, 2027"), SAMPLE_EN.replace("### Fixed\n- **Tray:**", "### Bugs\n- **Tray:**")):
        try:
            fold(bad, [("f.md", fragment)], "en")
        except ValueError:
            continue
        raise AssertionError("fold accepted a changelog it cannot fold into")

    with tempfile.TemporaryDirectory() as scratch:
        root = pathlib.Path(scratch)
        (root / "CHANGELOG.md").write_text(SAMPLE_EN, encoding="utf-8")
        (root / "CHANGELOG.tr.md").write_text(SAMPLE_TR, encoding="utf-8")
        english_path, turkish_path = root / "CHANGELOG.md", root / "CHANGELOG.tr.md"
        assert fragment_paths(root / FRAGMENT_DIRECTORY) == [], "a missing directory holds no fragments"
        directory = root / FRAGMENT_DIRECTORY
        directory.mkdir()
        (directory / FRAGMENT_README).write_text("how to write one", encoding="utf-8")
        (directory / ".DS_Store").write_text("", encoding="utf-8")
        (directory / "b-second.md").write_text(FRAGMENT.replace("A fix.", "Another fix.").replace("Bir düzeltme.", "Başka bir düzeltme."), encoding="utf-8")
        (directory / "a-first.md").write_text(FRAGMENT, encoding="utf-8")
        assert [path.name for path in fragment_paths(directory)] == ["a-first.md", "b-second.md"]
        english, turkish = load_both(english_path, turkish_path)
        assert english[0]["sections"][1] == ("Fixed", ["**Tray:** Not released yet.", "**Notes:** A fix.", "**Notes:** Another fix."]), english[0]
        assert turkish[0]["sections"][1][1][-1] == "**Notlar:** Başka bir düzeltme."
        assert len(load_both(english_path, turkish_path, include_unreleased=False)[0]) == 2, "a local build reads no fragments"

        out = root / "out"
        out.mkdir()
        assert [path.name for path in write_folded(english_path, turkish_path, out)] == ["a-first.md", "b-second.md"]
        assert english_path.read_text(encoding="utf-8") == SAMPLE_EN and (directory / "a-first.md").exists(), "--fold changed a source"
        assert parse((out / "CHANGELOG.tr.md").read_text(encoding="utf-8"), include_unreleased=True)[0] == turkish[0]

        not_in_step = {
            "an untranslated entry": FRAGMENT.replace("- **Notlar:** Bir düzeltme.\n", ""),
            "a missing Turkish section": FRAGMENT.replace("### Fixed\n- **Notlar:** Bir düzeltme.\n", ""),
            "an unknown section": FRAGMENT.replace("### Fixed", "### Bugs"),
            "an entry that is too long": FRAGMENT.replace("Bir düzeltme.", "uzun " * 40),
            "an area translated twice": FRAGMENT.replace("**Notlar:** Bir", "**Notlarım:** Bir"),
            "an entry without an area": FRAGMENT.replace("- **Notlar:** Bir düzeltme.", "- Bir düzeltme."),
        }
        for name, text in not_in_step.items():
            (directory / "c-broken.md").write_text(text, encoding="utf-8")
            try:
                load_both(english_path, turkish_path)
            except ValueError:
                continue
            raise AssertionError(f"load_both accepted a fragment with {name}")
        (directory / "c-broken.md").unlink()
        for name in ("Fix-Upper.md", "fix_underscore.md", "fix.txt", ".fix-hidden.md"):
            (directory / name).write_text(FRAGMENT, encoding="utf-8")
            try:
                load_both(english_path, turkish_path)
            except ValueError:
                (directory / name).unlink()
                continue
            raise AssertionError(f"accepted the misnamed fragment {name}")


def self_test_release_notes():
    english, turkish = parse(SAMPLE_EN, include_unreleased=True), parse(SAMPLE_TR, include_unreleased=True)
    notes = release_notes(english, turkish)
    for lang in ("en", "tr"):
        document = json.loads(json.dumps(notes[lang], ensure_ascii=False))
        assert document["schema"] == 1 and [r["version"] for r in document["releases"]] == ["2.0.0", "1.0.0"], "Unreleased must not reach the app"
        assert document["releases"][0]["date"] == "2027-03-05"
        assert [s["kind"] for s in document["releases"][0]["sections"]] == ["features", "improved", "fixed"]
    en_item, tr_item = notes["en"]["releases"][0]["sections"][1]["items"][0], notes["tr"]["releases"][0]["sections"][1]["items"][0]
    assert en_item == {"area": "Menu bar", "areaKey": "Menu bar", "text": "Faster refresh, see the guide."}, en_item
    assert tr_item == {"area": "Menü çubuğu", "areaKey": "Menu bar", "text": "Daha hızlı refresh."}, tr_item
    assert plain("**A** `b` [c](https://x)") == "A b c"
    feed = appcast_notes(english, turkish, "2.0.0", "https://github.com/o/r")
    assert feed["en"].startswith("<h3>Features</h3>\n<ul>\n<li><strong>Benchmark:</strong>"), feed["en"]
    assert '<code>refresh</code>, see <a href="https://github.com/o/r/blob/v2.0.0/docs/a.md">the guide</a>' in feed["en"], feed["en"]
    assert feed["tr"].startswith("<h3>Yeni özellikler</h3>") and "<h3>Düzeltmeler</h3>" in feed["tr"], feed["tr"]
    assert appcast_html({"version": "1.0.0", "sections": [("Fixed", ["**A:** see [x](http://x) <b>"])]}, "en", "r") == \
        "<h3>Fixed</h3>\n<ul>\n<li><strong>A:</strong> see x &lt;b&gt;</li>\n</ul>"
    for missing in ("9.9.9", "Unreleased"):
        try:
            appcast_notes(english, turkish, missing, "https://github.com/o/r")
        except ValueError:
            continue
        raise AssertionError(f"appcast notes for {missing}")
    # The real changelogs: in step, and every released entry reaches both documents as plain text.
    english, turkish = load_both()
    notes = release_notes(english, turkish)
    for lang, releases in (("en", released(english)), ("tr", released(turkish))):
        document = json.loads(json.dumps(notes[lang], ensure_ascii=False))
        assert len(document["releases"]) == len(releases), lang
        for release, generated in zip(releases, document["releases"]):
            counts = [len(items) for _, items in release["sections"]]
            assert [len(s["items"]) for s in generated["sections"]] == counts, (lang, release["version"])
            for section in generated["sections"]:
                assert section["kind"] in {s.lower() for s in SECTIONS}
                for item in section["items"]:
                    assert item["area"] and item["areaKey"] and item["text"], (lang, release["version"], item)
                    assert "**" not in item["text"] and "`" not in item["text"], (lang, release["version"], item["text"])
    assert [i["areaKey"] for r in notes["en"]["releases"] for s in r["sections"] for i in s["items"]] == \
        [i["areaKey"] for r in notes["tr"]["releases"] for s in r["sections"] for i in s["items"]]


def self_test():
    releases = parse(SAMPLE_EN)
    assert [r["version"] for r in releases] == ["2.0.0", "1.0.0"], "Unreleased must not reach the site"
    assert localized_date("March 5, 2027", "en") == "March 5, 2027"
    assert localized_date("November 30, 2026", "tr") == "30 Kasım 2026"
    areas = highlights(releases[0])
    assert [a for a, _ in areas] == ["Benchmark", "Disk Manager", "Menu bar"], areas
    assert areas[0][1] == "A new page measures the CPU in standard units people can compare.", areas[0]
    assert areas[1][1] == "One page for every disk task.", areas[1]
    assert len(highlights(releases[0], limit=2)) == 2
    values = {"version": "2.0.0", "date": "March 5, 2027", "lastmod": "<lastmod>2027-03-05</lastmod>", "macos": "27", "highlights": "<li>x</li>", "jsonld": "<s/>"}
    data = structured_data(releases[0], "tr", "27")
    parsed = json.loads(re.search(r"<script[^>]*>(.*)</script>", data, re.S)[1])
    assert parsed["softwareVersion"] == "2.0.0" and parsed["operatingSystem"] == "macOS 27 veya üstü, Apple Silicon", parsed
    assert "<!--" not in data, "an HTML comment inside JSON-LD would become part of its text"
    assert landing_values(releases[0], "en", plist_path=INFO_PLIST)["lastmod"] == "<lastmod>2027-03-05</lastmod>"
    assert fill("<url><!--release:lastmod--><lastmod>x</lastmod><!--/release:lastmod--></url>", values, required=("lastmod",)) == \
        "<url><!--release:lastmod--><lastmod>2027-03-05</lastmod><!--/release:lastmod--></url>"
    page = "<p>v<!--release:version-->0<!--/release:version--> on <!--release:date-->?<!--/release:date--><!--release:jsonld--><!--/release:jsonld--></p>"
    assert fill(page, values) == "<p>v<!--release:version-->2.0.0<!--/release:version--> on <!--release:date-->March 5, 2027<!--/release:date--><!--release:jsonld--><s/><!--/release:jsonld--></p>"
    for broken in ("<!--release:nope-->x<!--/release:nope--><!--release:version-->0<!--/release:version--><!--release:date-->0<!--/release:date--><!--release:jsonld--><!--/release:jsonld-->",
                   "<p>no markers</p>", "<!--release:version-->0<!--/release:version-->"):
        try:
            fill(broken, values)
        except ValueError:
            continue
        raise AssertionError(f"accepted {broken!r}")
    page = render(releases)
    assert 'class="badge-latest">Latest' in page and page.count("badge-latest") == 1
    assert 'id="v2-0-0"' in page and 'id="v1-0-0"' in page and "Not released yet" not in page
    assert 'class="kind-features">Features' in page and '<html lang="en">' in page
    turkish_page = render(parse(SAMPLE_TR), "tr")
    assert '<html lang="tr">' in turkish_page and 'class="kind-features">Yeni özellikler' in turkish_page
    assert '<time datetime="2027-03-05">5 Mart 2027</time>' in turkish_page and "En yeni" in turkish_page
    assert '<link rel="canonical" href="https://macpocket.app/tr/changelog/">' in turkish_page
    assert [a for a, _ in highlights(parse(SAMPLE_TR)[0])] == ["Performans", "Disk Yöneticisi", "Menü çubuğu"]
    for bad in ("## 1.0 — January 9, 2026", "## 1.0.0 - January 9, 2026", "## Soon"):
        try:
            parse(SAMPLE_EN + "\n" + bad + "\n")
        except ValueError:
            continue
        raise AssertionError(f"accepted a malformed heading: {bad!r}")
    self_test_parity()
    self_test_parse_strict()
    self_test_fragments()
    self_test_release_notes()
    print("build-changelog: self-test passed")


def arguments_after(option, count):
    """Up to `count` command-line arguments that follow `option`."""
    index = sys.argv.index(option)
    return sys.argv[index + 1:index + 1 + count]


def main():
    if "--self-test" in sys.argv:
        self_test()
        return
    try:
        if "--parity" in sys.argv:
            paths = arguments_after("--parity", 2)
            if len(paths) not in (0, 2):
                sys.exit("usage: build-changelog.py --parity [<en.md> <tr.md>]")
            english, _ = load_both(*paths)
            print(f"build-changelog: CHANGELOG.tr.md mirrors CHANGELOG.md ({len(released(english))} releases)")
            return
        if "--fold" in sys.argv:
            paths = arguments_after("--fold", 3)
            if len(paths) != 3:
                sys.exit("usage: build-changelog.py --fold <en.md> <tr.md> <dir>")
            for path in write_folded(*paths):
                print(path)
            return
        english, turkish = load_both(include_unreleased="--release-notes" not in sys.argv)
        if not released(english):
            sys.exit("build-changelog: no released version found in CHANGELOG.md")
        if "--appcast-notes" in sys.argv:
            values = arguments_after("--appcast-notes", 2)
            if len(values) != 2:
                sys.exit("usage: build-changelog.py --appcast-notes <version> <repository URL>")
            print(json.dumps(appcast_notes(english, turkish, *values), ensure_ascii=False))
            return
        if "--release-notes" in sys.argv:
            target = arguments_after("--release-notes", 1)
            if not target:
                sys.exit("usage: build-changelog.py --release-notes <dir>")
            write_release_notes(english, turkish, target[0])
            return
        files = expected(english, turkish)
    except (ValueError, KeyError, OSError) as error:
        sys.exit(f"build-changelog: {error}")
    if "--check" in sys.argv:
        stale = [str(path.relative_to(ROOT)) for path, text in files.items() if not path.exists() or path.read_text(encoding="utf-8") != text]
        if stale:
            sys.exit(f"{', '.join(stale)} out of date; run `make site-changelog` and commit the result")
        print(f"site: {len(released(english))} releases in both languages, version and changelogs up to date")
        return
    for path, text in files.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        print(f"wrote {path.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
