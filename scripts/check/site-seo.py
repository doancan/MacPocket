#!/usr/bin/python3 -I
"""Checks what search engines and link previews rely on in the public site (site/).

A page that loses its title, description, canonical link, structured data or an image file does not fail to
load, it just stops being found or previewed, so nothing else notices. This fails instead.

usage: site-seo.py [--self-test]
"""
import importlib.util
import json
import pathlib
import re
import struct
import sys
from typing import NamedTuple
from urllib.parse import urlparse

ROOT = pathlib.Path(__file__).resolve().parents[2]
SITE = ROOT / "site"
ASSETS = ROOT / "docs" / "assets"
ORIGIN = "https://macpocket.app"
HOME = f"{ORIGIN}/"


class Page(NamedTuple):
    language: str
    canonical: str
    alternates: dict  # hreflang -> URL, the same on every page of one language group
    describes_app: bool  # carries the SoftwareApplication data


def load_pages():
    """scripts/site/pages.py, the one registry of the site's pages (python3 -I keeps it off sys.path)."""
    spec = importlib.util.spec_from_file_location("pages", ROOT / "scripts" / "site" / "pages.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def indexable():
    """{file under site/: Page} for every published page search engines may index, from site-src/site.json.
    Only the home pages carry the app's structured data (their sources hold the jsonld release marker)."""
    pages = load_pages()
    site = pages.registry(ROOT)
    found = {}
    for lang in site["text"]:
        for page, entry in pages.pages_in(site, lang):
            if entry.get("noindex"):
                continue
            found[pages.output_file(entry["path"])] = Page(
                lang, pages.url(site, page, lang, absolute=True), pages.alternates(site, page),
                "jsonld" in entry.get("markers", []))
    return found


INDEXABLE = indexable()
TITLE_RANGE = (10, 65)
DESCRIPTION_RANGE = (70, 165)
# Google shows a favicon only from a square image (8 px at least) and recommends more than 48 px a side; the site holds
# itself to the recommendation.
FAVICON_MIN_SIDE = 48
# What Google reads from the app's data: its name and price (required by its software guidelines) and its category and
# system (recommended). A rating or review, its other requirement, is deliberately absent: the app has none to quote.
APP_PROPERTIES = ("name", "applicationCategory", "operatingSystem", "offers")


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


def png_size(path):
    """(width, height) from a PNG header, or None when the file is not a PNG."""
    with open(path, "rb") as handle:
        header = handle.read(24)
    if len(header) < 24 or header[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    return struct.unpack(">II", header[16:24])


def nodes(data):
    """The schema.org objects of one JSON-LD block, whether it is one object, a list or an @graph."""
    if isinstance(data, list):
        return [node for item in data for node in nodes(item)]
    if isinstance(data, dict) and "@graph" in data:
        return nodes(data["@graph"])
    return [data] if isinstance(data, dict) else []


def check_structured_data(markup, canonical, describes_app, fail):
    found = []
    for block in re.findall(r'<script type="application/ld\+json">(.*?)</script>', markup, re.S):
        try:
            data = json.loads(block)
        except ValueError as error:
            fail(f"JSON-LD does not parse: {error}")
            continue
        if not isinstance(data, dict) or data.get("@context") != "https://schema.org":
            fail('JSON-LD must be one object with "@context": "https://schema.org"')
        found += nodes(data)
    types = [node.get("@type") for node in found]
    apps = [node for node in found if node.get("@type") == "SoftwareApplication"]
    if describes_app and len(apps) != 1:
        fail(f"exactly one SoftwareApplication expected, got {len(apps)}")
    for app in apps:
        missing = [key for key in APP_PROPERTIES if not app.get(key)]
        if app.get("offers") and not (isinstance(app["offers"], dict) and app["offers"].get("price") not in (None, "")):
            missing.append("offers.price")
        if missing:
            fail(f"SoftwareApplication lacks {', '.join(missing)}")
        if app.get("url") != canonical:
            fail(f"SoftwareApplication url {app.get('url')} differs from the canonical {canonical}")
    sites = [node for node in found if node.get("@type") == "WebSite"]
    # Google reads the site name from the root home page only; anywhere else it is noise that can disagree.
    if canonical == HOME and not any(site.get("name") and site.get("url") == HOME for site in sites):
        fail(f"WebSite data with a name and url {HOME} expected on the home page")
    if canonical != HOME and sites:
        fail("WebSite data belongs on the home page only")
    for node in found:
        image = node.get("image")
        if isinstance(image, str) and (resolve(image) is None or not resolve(image).exists()):
            fail(f"{node.get('@type')} image {image} does not resolve to a file")
    if None in types:
        fail("a JSON-LD object has no @type")


def check_page(relative, markup, page):
    language, canonical, alternates, describes_app = page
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
    if not re.search(rf'<html lang="{language}"[ >]', markup):
        fail(f'<html lang="{language}"> expected')
    if f'<link rel="canonical" href="{canonical}">' not in markup:
        fail(f"canonical link to {canonical} missing")
    for hreflang, url in alternates.items():
        if f'<link rel="alternate" hreflang="{hreflang}" href="{url}">' not in markup:
            fail(f"hreflang {hreflang} -> {url} missing")
    if "noindex" in (meta.get("robots") or "") + (meta.get("googlebot") or ""):
        fail("an indexable page carries noindex")
    for key in ("og:title", "og:description", "og:url", "og:image", "twitter:card"):
        if not meta.get(key):
            fail(f"{key} missing")
    if meta.get("og:url") and meta["og:url"] != canonical:
        fail(f"og:url {meta['og:url']} differs from the canonical {canonical}")
    image = resolve(meta.get("og:image", ""))
    if image is None or not image.exists():
        fail(f"og:image {meta.get('og:image')} does not resolve to a file")
    elif meta.get("og:image:width") or meta.get("og:image:height"):
        declared = (meta.get("og:image:width"), meta.get("og:image:height"))
        actual = png_size(image)
        if actual and declared != tuple(str(side) for side in actual):
            fail(f"og:image is {actual[0]}x{actual[1]}, the page declares {declared[0]}x{declared[1]}")
    check_structured_data(markup, canonical, describes_app, fail)
    if canonical == HOME:
        check_favicon(markup, fail)
    for tag in re.findall(r"<img\b[^>]*>", markup):
        if attr(tag, "alt") is None:
            fail(f"<img> without alt: {tag[:70]}")
        if not (attr(tag, "width") and attr(tag, "height")):
            fail(f"<img> without width and height (layout shift): {tag[:70]}")
    # A srcset lists several "URL descriptor" candidates; each URL must resolve.
    candidates = [candidate.split()[0] for value in re.findall(r'srcset="([^"]*)"', markup) for candidate in value.split(",") if candidate.strip()]
    for url in re.findall(r'(?:href|src)="(/[^"]*)"', markup) + [url for url in candidates if url.startswith("/")]:
        target = resolve(url.split("#")[0])
        if target is not None and not target.exists():
            fail(f"{url} does not resolve to a file")
    return problems


def check_favicon(markup, fail):
    """Google takes the search result favicon from the home page's rel="icon" link."""
    icons = [tag for tag in re.findall(r"<link\b[^>]*>", markup) if attr(tag, "rel") in ("icon", "shortcut icon")]
    if not icons:
        fail('the home page needs a <link rel="icon"> for the search result favicon')
    for tag in icons:
        target = resolve(attr(tag, "href") or "")
        if target is None or not target.exists():
            continue  # the local-link check reports it
        size = png_size(target)
        if size and (size[0] != size[1] or size[0] < FAVICON_MIN_SIDE):
            fail(f"favicon {attr(tag, 'href')} is {size[0]}x{size[1]}; Google wants a square, larger than {FAVICON_MIN_SIDE} px is recommended")


def check_sitemap(markup):
    problems = []
    entries = re.findall(r"<url>(.*?)</url>", markup, re.S)
    locations = [re.search(r"<loc>(.*?)</loc>", entry)[1] for entry in entries if "<loc>" in entry]
    pages = {page.canonical: page for page in INDEXABLE.values()}
    for canonical in sorted(set(pages) - set(locations)):
        problems.append(f"sitemap.xml: {canonical} missing")
    for location in locations:
        target = resolve(location)
        if target is None or not target.exists():
            problems.append(f"sitemap.xml: {location} does not resolve to a page")
    # The sitemap repeats the pages' hreflang links; two sources that disagree make Google distrust both.
    for entry in entries:
        location = re.search(r"<loc>(.*?)</loc>", entry)
        if not location or location[1] not in pages:
            continue
        listed = dict(re.findall(r'<xhtml:link rel="alternate" hreflang="([^"]+)" href="([^"]+)"/>', entry))
        expected = {code: url for code, url in pages[location[1]].alternates.items() if code != "x-default"}
        if listed != expected:
            problems.append(f"sitemap.xml: alternates of {location[1]} are {listed}, the pages say {expected}")
    if re.search(r"<(priority|changefreq)>", markup):
        problems.append("sitemap.xml: Google ignores <priority> and <changefreq>; leave them out")
    # A marker may wrap a whole element, never sit inside one: its text would carry the comment.
    if re.search(r"<(\w+)>[^<]*<!--release:", markup):
        problems.append("sitemap.xml: a release marker sits inside an element; wrap the whole element instead")
    return problems


def check_not_found(markup):
    return [] if 'name="robots" content="noindex"' in markup else ["404.html: must carry noindex"]


def header_rules(text):
    """{URL pattern: [header lines]} of a Cloudflare Pages _headers file."""
    rules, current = {}, None
    for line in text.splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if line[0].isspace():
            if current is not None:
                rules[current].append(line.strip())
        else:
            current = line.strip()
            rules.setdefault(current, [])
    return rules


def check_headers(text):
    """The pages.dev copies of the site stay out of search; the real domain is never marked noindex."""
    problems = []
    rules = header_rules(text)
    for pattern in ("https://:project.pages.dev/*", "https://:version.:project.pages.dev/*"):
        if "X-Robots-Tag: noindex" not in rules.get(pattern, []):
            problems.append(f"_headers: {pattern} must send X-Robots-Tag: noindex")
    for pattern, lines in rules.items():
        if not pattern.startswith("https://") and any(line.lower().startswith("x-robots-tag:") and "noindex" in line for line in lines):
            problems.append(f"_headers: {pattern} applies to macpocket.app too and must not send noindex")
    return problems


# The Content-Security-Policy in _headers allows the site's own files and nothing inline. A page that breaks it still
# loads, it just silently loses the style or script, so the markup is checked here.
CSP_BREAKERS = (
    (re.compile(r"<[a-zA-Z][^>]*\sstyle\s*=", re.S), "an inline style attribute"),
    (re.compile(r"<style[\s>]", re.I), "a <style> element"),
    (re.compile(r"<[a-zA-Z][^>]*\son[a-z]+\s*=", re.S), "an inline event handler"),
    (re.compile(r"""(?:src|href|srcset)\s*=\s*["']\s*data:""", re.I), "a data: URL"),
    (re.compile(r"""(?:href|src)\s*=\s*["']\s*javascript:""", re.I), "a javascript: URL"),
)


def check_csp(relative, markup):
    problems = [f"{relative}: {what} breaks the Content-Security-Policy" for pattern, what in CSP_BREAKERS if pattern.search(markup)]
    for attributes in re.findall(r"<script\b([^>]*)>", markup, re.I):
        if "src=" not in attributes and 'type="application/ld+json"' not in attributes:
            problems.append(f"{relative}: an inline script other than JSON-LD data breaks the Content-Security-Policy")
    return problems


def check_all():
    problems = []
    for relative, page in INDEXABLE.items():
        path = SITE / relative
        if not path.exists():
            problems.append(f"{relative}: missing")
            continue
        problems += check_page(relative, path.read_text(encoding="utf-8"), page)
    titles = [re.search(r"<title>(.*?)</title>", (SITE / r).read_text(encoding="utf-8"), re.S)[1] for r in INDEXABLE if (SITE / r).exists()]
    if len(set(titles)) != len(titles):
        problems.append("two pages share a <title>")
    for path in sorted(SITE.rglob("*.html")):
        if SITE / "assets" not in path.parents:
            problems += check_csp(str(path.relative_to(SITE)), path.read_text(encoding="utf-8"))
    problems += check_sitemap((SITE / "sitemap.xml").read_text(encoding="utf-8"))
    problems += check_not_found((SITE / "404.html").read_text(encoding="utf-8"))
    problems += check_headers((SITE / "_headers").read_text(encoding="utf-8"))
    robots = (SITE / "robots.txt").read_text(encoding="utf-8")
    if f"Sitemap: {ORIGIN}/sitemap.xml" not in robots or re.search(r"^Disallow:\s*/\s*$", robots, re.M):
        problems.append("robots.txt: must name the sitemap and must not disallow everything")
    return problems


def self_test():
    home = INDEXABLE["index.html"]
    app = {"@type": "SoftwareApplication", "name": "MacPocket", "applicationCategory": "UtilitiesApplication",
           "operatingSystem": "macOS", "offers": {"price": "0"}, "url": HOME, "image": f"{ORIGIN}/assets/logo.png"}
    site = {"@type": "WebSite", "name": "MacPocket", "url": HOME}
    graph = json.dumps({"@context": "https://schema.org", "@graph": [site, app]})
    good = f"""<!doctype html><html lang="en"><head><title>MacPocket – a good title here</title>
<meta name="description" content="{'d' * 100}"><link rel="icon" href="/assets/logo-96.png" type="image/png">
<link rel="canonical" href="{HOME}"><link rel="alternate" hreflang="en" href="{HOME}"><link rel="alternate" hreflang="tr" href="{ORIGIN}/tr/"><link rel="alternate" hreflang="x-default" href="{HOME}">
<meta property="og:title" content="t"><meta property="og:description" content="d"><meta property="og:url" content="{HOME}"><meta property="og:image" content="{ORIGIN}/assets/logo.png"><meta property="og:image:width" content="1024"><meta property="og:image:height" content="1024"><meta name="twitter:card" content="summary">
<script type="application/ld+json">{graph}</script></head><body><h1>x</h1><img src="/assets/logo.png" alt="" width="1" height="1"></body></html>"""
    assert check_page("index.html", good, home) == [], check_page("index.html", good, home)
    without_site = json.dumps({"@context": "https://schema.org", "@graph": [app]})
    broken = {
        "title": good.replace("<title>MacPocket – a good title here</title>", "<title>x</title>"),
        "description": good.replace("d" * 100, "short"),
        "h1": good.replace("<h1>x</h1>", "<h1>x</h1><h1>y</h1>"),
        "canonical": good.replace(f'<link rel="canonical" href="{HOME}">', ""),
        "hreflang": good.replace('hreflang="tr"', 'hreflang="de"'),
        "noindex": good.replace("<title>", '<meta name="robots" content="noindex"><title>'),
        "og:image": good.replace(f"{ORIGIN}/assets/logo.png", f"{ORIGIN}/assets/missing.png"),
        "og:image size": good.replace('og:image:width" content="1024"', 'og:image:width" content="1200"'),
        "json": good.replace(graph, "{broken"),
        "context": good.replace("https://schema.org", "http://schema.org"),
        "site name": good.replace(graph, without_site),
        "app": good.replace(graph, json.dumps({"@context": "https://schema.org", "@graph": [site]})),
        "app property": good.replace('"applicationCategory": "UtilitiesApplication", ', ""),
        "price": good.replace('"offers": {"price": "0"}', '"offers": {"priceCurrency": "USD"}'),
        "app image": good.replace(f'"image": "{ORIGIN}/assets/logo.png"', f'"image": "{ORIGIN}/assets/missing.png"'),
        "favicon": good.replace('<link rel="icon" href="/assets/logo-96.png" type="image/png">', ""),
        "favicon shape": good.replace('href="/assets/logo-96.png"', 'href="/assets/overview-en-light.png"'),
        "alt": good.replace(' alt=""', ""),
        "size": good.replace(' width="1" height="1"', ""),
        "link": good.replace("</body>", '<a href="/nope/">x</a></body>'),
        "srcset": good.replace("</body>", '<picture><source srcset="/assets/logo.png 800w, /assets/missing.avif 1600w"></picture></body>'),
        "lang": good.replace('<html lang="en">', '<html lang="tr">'),
    }
    for name, markup in broken.items():
        assert check_page("index.html", markup, home), f"did not catch a broken {name}"
    turkish = INDEXABLE["tr/index.html"]
    turkish_page = good.replace('<html lang="en">', '<html lang="tr">').replace(f'<link rel="canonical" href="{HOME}">', f'<link rel="canonical" href="{ORIGIN}/tr/">')
    turkish_graph = json.dumps({"@context": "https://schema.org", "@graph": [site, {**app, "url": f"{ORIGIN}/tr/"}]})
    turkish_page = turkish_page.replace(f'og:url" content="{HOME}"', f'og:url" content="{ORIGIN}/tr/"').replace(graph, turkish_graph)
    assert check_page("tr/index.html", turkish_page, turkish) == ["tr/index.html: WebSite data belongs on the home page only"], \
        check_page("tr/index.html", turkish_page, turkish)
    assert check_not_found("<meta name=\"robots\" content=\"noindex\">") == [] and check_not_found("<p>x</p>")
    assert check_csp("x", good) == [], check_csp("x", good)
    for breaker in ('<p style="color:red">', "<style>p{}</style>", '<a onclick="x()">', '<img src="data:image/png;base64,AA">',
                    "<script>alert(1)</script>", '<a href="javascript:x()">'):
        assert check_csp("x", good.replace("</body>", breaker + "</body>")), f"did not catch {breaker}"
    assert check_csp("x", "<p>Paste data: here</p>") == [], "the word data: in text is not a URL"
    assert check_sitemap("<url><loc>https://macpocket.app/</loc></url>")  # the other pages are missing
    links = '<xhtml:link rel="alternate" hreflang="{}" href="{}"/>'
    locs = "".join(f"<url><loc>{page.canonical}</loc>" + "".join(links.format(code, url) for code, url in page.alternates.items() if code != "x-default") + "</url>"
                   for page in INDEXABLE.values())
    assert check_sitemap(locs) == [], check_sitemap(locs)
    assert check_sitemap(locs.replace(f'href="{ORIGIN}/tr/"', f'href="{ORIGIN}/tr/old/"', 1)), "alternates that disagree with the pages must be reported"
    assert check_sitemap(locs + "<priority>1.0</priority>"), "priority must be reported"
    assert check_sitemap(locs + "<lastmod><!--release:lastmod-->2027-01-01<!--/release:lastmod--></lastmod>"), "a marker inside an element must be reported"
    assert check_sitemap(locs + "<!--release:lastmod--><lastmod>2027-01-01</lastmod><!--/release:lastmod-->") == [], "a marker around an element is fine"
    headers = "/*\n  X-Frame-Options: DENY\n\n# comment\nhttps://:project.pages.dev/*\n  X-Robots-Tag: noindex\n\nhttps://:version.:project.pages.dev/*\n  X-Robots-Tag: noindex\n"
    assert check_headers(headers) == [], check_headers(headers)
    assert check_headers(headers.replace("https://:version.:project.pages.dev/*\n  X-Robots-Tag: noindex\n", "")), "a missing preview rule must be reported"
    assert check_headers(headers.replace("  X-Frame-Options: DENY", "  X-Robots-Tag: noindex")), "noindex on every host must be reported"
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
