#!/usr/bin/python3 -I
"""Generates the parts of the public site that depend on the current release, from CHANGELOG.md.

The changelog is the single source for release notes; what is generated from it is committed, and
scripts/check/site.sh fails when the two disagree. Only released versions appear: `## Unreleased` never reaches
the site, so the site can be updated without cutting a release. The format contract is the one documented in
docs/development/releasing.md: `## <version> — <Month D, YYYY>`, `### <Section>`, `- ` bullets.

Generated:
  - site/changelog/index.html, the whole page;
  - the version, the release date, the minimum macOS version and the release highlights on the landing pages,
    between `<!--release:NAME-->` and `<!--/release:NAME-->` markers (NAME: version, date, macos, highlights,
    jsonld), and the `lastmod` element of the changelog in site/sitemap.xml (marker: lastmod).

usage: build-changelog.py [--check | --self-test]   (without an option everything is written)
"""
import datetime
import html
import json
import pathlib
import plistlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
SOURCE = ROOT / "CHANGELOG.md"
TARGET = ROOT / "site" / "changelog" / "index.html"
INFO_PLIST = ROOT / "Resources" / "Info.plist"
LANDING = {"en": ROOT / "site" / "index.html", "tr": ROOT / "site" / "tr" / "index.html"}
SITEMAP = ROOT / "site" / "sitemap.xml"
HEADING = re.compile(r"^## (\d+\.\d+\.\d+) — (\w+ \d{1,2}, \d{4})$")
MARKER = re.compile(r"<!--release:(\w+)-->(.*?)<!--/release:\1-->", re.S)
MONTHS = {
    "en": ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"],
    "tr": ["Ocak", "Şubat", "Mart", "Nisan", "Mayıs", "Haziran", "Temmuz", "Ağustos", "Eylül", "Ekim", "Kasım", "Aralık"],
}
DOWNLOAD = "https://github.com/doancan/MacPocket/releases/latest/download/MacPocket-macOS-arm64.dmg"
HIGHLIGHT_SECTIONS = ("Features", "Improved")
HIGHLIGHT_LIMIT = 4


def inline(text):
    """Escapes, then renders the only inline markup the changelog uses: **bold** and `code`."""
    text = html.escape(text, quote=False)
    text = re.sub(r"`([^`]+)`", r"<code>\1</code>", text)
    return re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", text)


def parse(markdown):
    releases = []
    for line in markdown.splitlines():
        if line.startswith("## "):
            match = HEADING.match(line)
            # Only the section being collected for the next release may be left out of the page. Any other
            # heading that does not read "## X.Y.Z — Month D, YYYY" would drop a release from the site while
            # every check stayed green.
            if not match and line.strip() != "## Unreleased":
                raise ValueError(f'unrecognised heading {line!r}; use "## X.Y.Z — Month D, YYYY" (em dash) or "## Unreleased"')
            releases.append({"version": match[1], "date": match[2], "intro": [], "sections": []} if match else None)
        elif releases and releases[-1] is not None:
            current = releases[-1]
            if line.startswith("### "):
                current["sections"].append((line[4:].strip(), []))
            elif line.startswith("- ") and current["sections"]:
                current["sections"][-1][1].append(line[2:].strip())
            elif line.strip() and not current["sections"]:
                current["intro"].append(line.strip())
    return [r for r in releases if r]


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
                match = re.match(r"^\*\*(.+?):\*\*\s*(.+)$", item)
                if not match or match[1] in seen:
                    continue
                seen.add(match[1])
                sentence = re.split(r"(?<=[.;:])\s", match[2], maxsplit=1)[0].rstrip(".;: ")
                found.append((match[1], sentence + "."))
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


# --- changelog page -------------------------------------------------------------------------------------------

FOOTER = """  <footer>
    <div class="wrap">
      <div class="foot-brand">
        <a class="brand" href="/"><img src="/assets/logo-96.png" alt="" width="28" height="28">MacPocket</a>
        <p>Version {version} · MIT License · © 2026 MacPocket contributors</p>
      </div>
      <nav class="foot-links" aria-label="Footer">
        <ul>
          <li><a href="{download}">Download</a></li>
          <li><a href="/changelog/">Changelog</a></li>
          <li><a href="https://github.com/doancan/MacPocket/releases">Releases</a></li>
        </ul>
        <ul>
          <li><a href="https://github.com/doancan/MacPocket">Source code</a></li>
          <li><a href="https://github.com/doancan/MacPocket/issues">Issues</a></li>
          <li><a href="https://github.com/doancan/MacPocket/blob/main/SECURITY.md">Security policy</a></li>
        </ul>
        <ul>
          <li><a href="https://github.com/doancan/MacPocket/blob/main/docs/features/catalog.md">Feature catalog</a></li>
          <li><a href="https://github.com/doancan/MacPocket/blob/main/THIRD_PARTY_NOTICES.md">Third-party notices</a></li>
          <li><a href="/tr/" hreflang="tr" lang="tr">Türkçe</a></li>
        </ul>
      </nav>
    </div>
  </footer>"""


def anchor(version):
    return "v" + version.replace(".", "-")


def render(releases):
    latest = releases[0]["version"]
    versions = "\n".join(f'        <li><a href="#{anchor(r["version"])}">{r["version"]}</a></li>' for r in releases)
    blocks = []
    for number, release in enumerate(releases):
        version = release["version"]
        badge = ' <span class="badge-latest">Latest</span>' if number == 0 else ""
        parts = [f'      <section class="release" id="{anchor(version)}">',
                 f'        <h2>{version}{badge} <time datetime="{iso(release["date"])}">{release["date"]}</time></h2>']
        parts += [f"        <p>{inline(text)}</p>" for text in release["intro"]]
        for title, items in release["sections"]:
            parts.append(f'        <h3 class="kind-{html.escape(title.lower())}">{html.escape(title)}</h3>')
            parts.append("        <ul>")
            parts += [f"          <li>{inline(item)}</li>" for item in items]
            parts.append("        </ul>")
        parts.append("      </section>")
        blocks.append("\n".join(parts))
    body = "\n".join(blocks)
    footer = FOOTER.format(version=latest, download=DOWNLOAD)
    return f"""<!doctype html>
<!-- Generated from CHANGELOG.md by scripts/site/build-changelog.py. Do not edit by hand. -->
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>MacPocket changelog – release notes for every version</title>
  <meta name="description" content="Release notes for every MacPocket version: new features, improvements, changes, fixes and security updates.">
  <meta name="theme-color" content="#0a5cff">
  <link rel="icon" href="/assets/logo-96.png" type="image/png" sizes="96x96">
  <link rel="apple-touch-icon" href="/assets/logo-180.png">
  <link rel="canonical" href="https://macpocket.app/changelog/">
  <link rel="alternate" type="application/atom+xml" title="MacPocket releases" href="https://github.com/doancan/MacPocket/releases.atom">
  <meta property="og:type" content="website">
  <meta property="og:site_name" content="MacPocket">
  <meta property="og:title" content="MacPocket changelog – release notes for every version">
  <meta property="og:description" content="New features, improvements, changes, fixes and security updates in every MacPocket release.">
  <meta property="og:url" content="https://macpocket.app/changelog/">
  <meta property="og:image" content="https://macpocket.app/assets/overview-en-light.png">
  <meta name="twitter:card" content="summary_large_image">
  <link rel="stylesheet" href="/style.css">
</head>
<body>
  <a class="skip" href="#main">Skip to content</a>
  <header class="top">
    <div class="wrap">
      <a class="brand" href="/"><img src="/assets/logo-96.png" alt="" width="32" height="32">MacPocket</a>
      <nav class="top-nav" aria-label="Main">
        <a href="/#inside">What's inside</a>
        <a href="/#new">What's new</a>
        <a href="/#trust">Trust</a>
        <a href="/#faq">FAQ</a>
        <a href="/changelog/" aria-current="page">Changelog</a>
        <a href="https://github.com/doancan/MacPocket">GitHub</a>
        <a href="/tr/" hreflang="tr" lang="tr">Türkçe</a>
      </nav>
    </div>
  </header>

  <main id="main" class="wrap changelog">
    <div class="intro">
      <h1>Changelog</h1>
      <p>What changed in each release. The latest version is {latest}; MacPocket also offers new versions itself: choose MacPocket › Check for Updates.</p>
      <p><a class="button primary" href="{DOWNLOAD}">Download {latest}</a></p>
    </div>
    <nav class="versions" aria-label="Versions">
      <h2>Versions</h2>
      <ol>
{versions}
      </ol>
    </nav>
    <div class="releases">
{body}
    </div>
  </main>

{footer}
</body>
</html>
"""


# --- driver ---------------------------------------------------------------------------------------------------

def expected(releases):
    """Every generated file and what it must contain."""
    files = {TARGET: render(releases)}
    for lang, path in LANDING.items():
        files[path] = fill(path.read_text(encoding="utf-8"), landing_values(releases[0], lang), str(path.relative_to(ROOT)))
    files[SITEMAP] = fill(SITEMAP.read_text(encoding="utf-8"), landing_values(releases[0], "en"), "site/sitemap.xml", required=("lastmod",))
    return files


def self_test():
    sample = ("# Changelog\n\n## Unreleased\n\n### Fixed\n- **Tray:** Not released yet.\n\n"
              "## 2.0.0 — March 5, 2027\n\n### Features\n"
              "- **Benchmark:** A new page measures the CPU in standard units people can compare: CoreMark; STREAM.\n"
              "- **Benchmark:** A second entry for the same area.\n"
              "- **Disk Manager:** One page for every disk task. It replaces three pages.\n"
              "### Improved\n- **Menu bar:** Faster `refresh`.\n### Fixed\n- **Notes:** Not a highlight.\n\n"
              "## 1.0.0 — January 9, 2026\n\n### Features\n- **First:** The first release.\n")
    releases = parse(sample)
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
    assert 'class="kind-features"' in page
    for bad in ("## 1.0 — January 9, 2026", "## 1.0.0 - January 9, 2026", "## Soon"):
        try:
            parse(sample + "\n" + bad + "\n")
        except ValueError:
            continue
        raise AssertionError(f"accepted a malformed heading: {bad!r}")
    print("build-changelog: self-test passed")


def main():
    if "--self-test" in sys.argv:
        self_test()
        return
    try:
        releases = parse(SOURCE.read_text(encoding="utf-8"))
        if not releases:
            sys.exit("build-changelog: no released version found in CHANGELOG.md")
        files = expected(releases)
    except (ValueError, KeyError) as error:
        sys.exit(f"build-changelog: {error}")
    if "--check" in sys.argv:
        stale = [str(path.relative_to(ROOT)) for path, text in files.items() if not path.exists() or path.read_text(encoding="utf-8") != text]
        if stale:
            sys.exit(f"{', '.join(stale)} out of date; run `make site-changelog` and commit the result")
        print(f"site: {len(releases)} releases, version and changelog up to date")
        return
    for path, text in files.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        print(f"wrote {path.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
