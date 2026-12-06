#!/usr/bin/python3 -I
"""Checks what search engines and link previews rely on in the public site (site/).

A page that loses its title, description, canonical link, structured data or an image file does not fail to
load, it just stops being found or previewed, so nothing else notices. This fails instead.

usage: site-seo.py [--self-test]
"""
import json
import pathlib
import re
import sys
from urllib.parse import urlparse

ROOT = pathlib.Path(__file__).resolve().parents[2]
SITE = ROOT / "site"
ASSETS = ROOT / "docs" / "assets"
ORIGIN = "https://macpocket.app"
# page file -> (language, canonical URL, has translations)
INDEXABLE = {
    "index.html": ("en", f"{ORIGIN}/", True),
    "tr/index.html": ("tr", f"{ORIGIN}/tr/", True),
    "changelog/index.html": ("en", f"{ORIGIN}/changelog/", False),
    "tr/changelog/index.html": ("tr", f"{ORIGIN}/tr/changelog/", False),
}
TITLE_RANGE = (10, 65)
DESCRIPTION_RANGE = (70, 165)


def attr(tag, name):
    match = re.search(rf'\b{name}="([^"]*)"', tag)
    return match[1] if match else None


def metas(markup):
    """{name or property: content} of every <meta>."""
    found = {}
    for tag in re.findall(r"<meta\b[^>]*>", markup):
        key = attr(tag, "name") or attr(tag, "property")
        if key:
            found[key] = attr(tag, "content")
    return found


def resolve(url):
    """The file a site-local URL is served from, or None when it is not local."""
    parsed = urlparse(url)
    if parsed.scheme in ("http", "https", "mailto") and parsed.netloc != urlparse(ORIGIN).netloc:
        return None
    path = parsed.path
    if not path.startswith("/"):
        return None
    if path.startswith("/assets/"):
        return ASSETS / path[len("/assets/"):]
    candidate = SITE / path.lstrip("/")
    return candidate / "index.html" if path.endswith("/") or candidate.is_dir() else candidate


def check_page(relative, markup, language, canonical, translated):
    problems = []

    def fail(message):
        problems.append(f"{relative}: {message}")

    title = re.search(r"<title>(.*?)</title>", markup, re.S)
    if not title or not TITLE_RANGE[0] <= len(title[1].strip()) <= TITLE_RANGE[1]:
        fail(f"title must be {TITLE_RANGE[0]}-{TITLE_RANGE[1]} characters, got {len(title[1].strip()) if title else 'none'}")
    meta = metas(markup)
    description = meta.get("description") or ""
    if not DESCRIPTION_RANGE[0] <= len(description) <= DESCRIPTION_RANGE[1]:
        fail(f"description must be {DESCRIPTION_RANGE[0]}-{DESCRIPTION_RANGE[1]} characters, got {len(description)}")
    if len(re.findall(r"<h1\b", markup)) != 1:
        fail("there must be exactly one <h1>")
    if f'<html lang="{language}">' not in markup:
        fail(f'<html lang="{language}"> expected')
    if f'<link rel="canonical" href="{canonical}">' not in markup:
        fail(f"canonical link to {canonical} missing")
    if translated:
        for hreflang, url in (("en", f"{ORIGIN}/"), ("tr", f"{ORIGIN}/tr/"), ("x-default", f"{ORIGIN}/")):
            if f'hreflang="{hreflang}" href="{url}"' not in markup:
                fail(f"hreflang {hreflang} -> {url} missing")
    for key in ("og:title", "og:description", "og:url", "og:image", "twitter:card"):
        if not meta.get(key):
            fail(f"{key} missing")
    if meta.get("og:url") and meta["og:url"] != canonical:
        fail(f"og:url {meta['og:url']} differs from the canonical {canonical}")
    image = resolve(meta.get("og:image", ""))
    if image is None or not image.exists():
        fail(f"og:image {meta.get('og:image')} does not resolve to a file")
    for block in re.findall(r'<script type="application/ld\+json">(.*?)</script>', markup, re.S):
        try:
            json.loads(block)
        except ValueError as error:
            fail(f"JSON-LD does not parse: {error}")
    for tag in re.findall(r"<img\b[^>]*>", markup):
        if attr(tag, "alt") is None:
            fail(f"<img> without alt: {tag[:70]}")
        if not (attr(tag, "width") and attr(tag, "height")):
            fail(f"<img> without width and height (layout shift): {tag[:70]}")
    for url in re.findall(r'(?:href|src|srcset)="(/[^"]*)"', markup):
        target = resolve(url.split("#")[0])
        if target is not None and not target.exists():
            fail(f"{url} does not resolve to a file")
    return problems


def check_sitemap(markup):
    problems = []
    locations = re.findall(r"<loc>(.*?)</loc>", markup)
    expected = {canonical for _, _, canonical, _ in [(k, *v) for k, v in INDEXABLE.items()]}
    for canonical in sorted(expected - set(locations)):
        problems.append(f"sitemap.xml: {canonical} missing")
    for location in locations:
        target = resolve(location)
        if target is None or not target.exists():
            problems.append(f"sitemap.xml: {location} does not resolve to a page")
    # A marker may wrap a whole element, never sit inside one: its text would carry the comment.
    if re.search(r"<(\w+)>[^<]*<!--release:", markup):
        problems.append("sitemap.xml: a release marker sits inside an element; wrap the whole element instead")
    return problems


def check_not_found(markup):
    return [] if 'name="robots" content="noindex"' in markup else ["404.html: must carry noindex"]


def check_all():
    problems = []
    for relative, (language, canonical, translated) in INDEXABLE.items():
        path = SITE / relative
        if not path.exists():
            problems.append(f"{relative}: missing")
            continue
        problems += check_page(relative, path.read_text(encoding="utf-8"), language, canonical, translated)
    titles = [re.search(r"<title>(.*?)</title>", (SITE / r).read_text(encoding="utf-8"), re.S)[1] for r in INDEXABLE if (SITE / r).exists()]
    if len(set(titles)) != len(titles):
        problems.append("two pages share a <title>")
    problems += check_sitemap((SITE / "sitemap.xml").read_text(encoding="utf-8"))
    problems += check_not_found((SITE / "404.html").read_text(encoding="utf-8"))
    robots = (SITE / "robots.txt").read_text(encoding="utf-8")
    if f"Sitemap: {ORIGIN}/sitemap.xml" not in robots or re.search(r"^Disallow:\s*/\s*$", robots, re.M):
        problems.append("robots.txt: must name the sitemap and must not disallow everything")
    return problems


def self_test():
    good = f"""<!doctype html><html lang="en"><head><title>MacPocket – a good title here</title>
<meta name="description" content="{'d' * 100}">
<link rel="canonical" href="{ORIGIN}/"><link rel="alternate" hreflang="en" href="{ORIGIN}/"><link rel="alternate" hreflang="tr" href="{ORIGIN}/tr/"><link rel="alternate" hreflang="x-default" href="{ORIGIN}/">
<meta property="og:title" content="t"><meta property="og:description" content="d"><meta property="og:url" content="{ORIGIN}/"><meta property="og:image" content="{ORIGIN}/assets/logo.png"><meta name="twitter:card" content="summary">
<script type="application/ld+json">{{"@type": "Thing"}}</script></head><body><h1>x</h1><img src="/assets/logo.png" alt="" width="1" height="1"></body></html>"""
    assert check_page("index.html", good, "en", f"{ORIGIN}/", True) == [], check_page("index.html", good, "en", f"{ORIGIN}/", True)
    broken = {
        "title": good.replace("<title>MacPocket – a good title here</title>", "<title>x</title>"),
        "description": good.replace("d" * 100, "short"),
        "h1": good.replace("<h1>x</h1>", "<h1>x</h1><h1>y</h1>"),
        "canonical": good.replace(f'<link rel="canonical" href="{ORIGIN}/">', ""),
        "hreflang": good.replace('hreflang="tr"', 'hreflang="de"'),
        "og:image": good.replace(f"{ORIGIN}/assets/logo.png", f"{ORIGIN}/assets/missing.png"),
        "json": good.replace('{"@type": "Thing"}', "{broken"),
        "alt": good.replace(' alt=""', ""),
        "size": good.replace(' width="1" height="1"', ""),
        "link": good.replace("</body>", '<a href="/nope/">x</a></body>'),
        "lang": good.replace('<html lang="en">', '<html lang="tr">'),
    }
    for name, markup in broken.items():
        assert check_page("index.html", markup, "en", f"{ORIGIN}/", True), f"did not catch a broken {name}"
    assert check_not_found("<meta name=\"robots\" content=\"noindex\">") == [] and check_not_found("<p>x</p>")
    assert check_sitemap("<loc>https://macpocket.app/</loc>")  # the other pages are missing
    locs = "".join(f"<url><loc>{canonical}</loc></url>" for _, canonical, _ in INDEXABLE.values())
    assert check_sitemap(locs) == [], check_sitemap(locs)
    assert check_sitemap(locs + "<lastmod><!--release:lastmod-->2027-01-01<!--/release:lastmod--></lastmod>"), "a marker inside an element must be reported"
    assert check_sitemap(locs + "<!--release:lastmod--><lastmod>2027-01-01</lastmod><!--/release:lastmod-->") == [], "a marker around an element is fine"
    print("site-seo: self-test passed")


if __name__ == "__main__":
    if "--self-test" in sys.argv:
        self_test()
        sys.exit(0)
    found = check_all()
    for problem in found:
        print(f"site-seo: {problem}", file=sys.stderr)
    if found:
        sys.exit(1)
    print("site-seo: titles, descriptions, canonicals, structured data, images and sitemap are in order")
