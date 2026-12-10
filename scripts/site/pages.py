"""Assembles the public site's pages from site-src/, the one place their shared parts are written.

site-src/site.json is the page registry: every page of the site, its URL in each language, its title and
description, its sticky sub-navigation (the "ribbon") and the release markers it carries. A page in a language is
  - generated when its entry names a `source` (site-src/pages/<lang>/<page>.html, the contents of <main>);
  - planned otherwise: it has a URL but is not published, so nothing links to it yet.
Every generated page gets the same head, global navigation, ribbon and footer, so a change to them is one change.
sitemap.xml is generated from the same registry, and scripts/check/site-seo.py reads it to know which pages exist.

Sources may use these directives, resolved per language:
  {{url:PAGE}}                                the page's URL; an error when it is not published in that language
  {{download}}, {{repository}}                the download link (the Download page once published) and the source
  {{dmg}}                                     the disk image of the latest release itself, for the Download page
  <!--if:PAGE-->…<!--else:PAGE-->…<!--/if:PAGE-->   the first part when PAGE is published, else the second (optional)
Release markers (<!--release:NAME-->…<!--/release:NAME-->) pass through; scripts/site/build-changelog.py fills them,
which is also the script that writes everything this module renders.

The module is loaded by path (python3 -I keeps the script directory off sys.path), so it imports only the standard
library.
"""
import html
import json
import pathlib
import re

CONDITIONAL = re.compile(r"<!--if:([\w-]+)-->(.*?)(?:<!--else:\1-->(.*?))?<!--/if:\1-->", re.S)
URL_DIRECTIVE = re.compile(r"\{\{url:([\w-]+)\}\}")
LEFTOVER = re.compile(r"\{\{[^}]*\}\}|<!--(?:if|else|/if):")


FRONT_MATTER = re.compile(r"\A<!--page\s*(\{.*?\})\s*-->\n?", re.S)
# What a page's own source may say about itself; where it lives (path, source) stays in site.json.
PAGE_KEYS = {"title", "description", "social_description", "ribbon", "markers", "noindex", "lastmod"}


def split_source(text, name):
    """(front matter, body) of a page source: an optional leading <!--page {json} --> block, then the body."""
    match = FRONT_MATTER.match(text)
    if not match:
        return {}, text
    meta = json.loads(match[1])
    unknown = set(meta) - PAGE_KEYS
    if unknown:
        raise ValueError(f"site-src/pages/{name}: unknown front matter {sorted(unknown)}")
    return meta, text[match.end():]


def registry(root):
    """site-src/site.json, with each page's front matter merged into its entry. A key may be set in one place only."""
    site = json.loads((root / "site-src" / "site.json").read_text(encoding="utf-8"))
    for info in site["pages"].values():
        for lang in site["text"]:
            entry = info.get(lang)
            if not entry or "source" not in entry:
                continue
            meta, _ = split_source((root / "site-src" / "pages" / entry["source"]).read_text(encoding="utf-8"), entry["source"])
            twice = set(meta) & set(entry)
            if twice:
                raise ValueError(f"site-src/pages/{entry['source']}: {sorted(twice)} also set in site.json")
            entry.update(meta)
    return site


def published(entry):
    return bool(entry and "source" in entry)


def output_file(path):
    """The file under site/ a URL path is served from."""
    if path.endswith("/"):
        return path.lstrip("/") + "index.html"
    return path.lstrip("/")


def pages_in(site, lang):
    """(page id, entry) of every page published in `lang`, in registry order."""
    return [(page, info[lang]) for page, info in site["pages"].items() if published(info.get(lang))]


def is_published(site, page, lang):
    return published(site["pages"].get(page, {}).get(lang))


def url(site, page, lang, absolute=False):
    entry = site["pages"][page].get(lang)
    if not published(entry):
        raise ValueError(f"{page} is not published in {lang}")
    return (site["origin"] if absolute else "") + entry["path"]


def languages_of(site, page):
    """The languages a page is published in, English first."""
    return [lang for lang in site["text"] if is_published(site, page, lang)]


def alternates(site, page):
    """{hreflang: absolute URL} for a page: each language it exists in, plus x-default (English) when it has
    more than one. A page in one language has no alternates."""
    langs = languages_of(site, page)
    if len(langs) < 2:
        return {}
    found = {lang: url(site, page, lang, absolute=True) for lang in langs}
    found["x-default"] = found["en"]
    return found


def download_link(site, lang):
    return url(site, "download", lang) if is_published(site, "download", lang) else site["download"]


def resolve(site, markup, lang, name):
    """Applies the source directives for one language."""
    markup = CONDITIONAL.sub(lambda m: m[2] if is_published(site, m[1], lang) else (m[3] or ""), markup)
    markup = URL_DIRECTIVE.sub(lambda m: url(site, m[1], lang), markup)
    markup = markup.replace("{{download}}", download_link(site, lang)).replace("{{repository}}", site["repository"]).replace("{{dmg}}", site["download"])
    leftover = LEFTOVER.search(markup)
    if leftover:
        raise ValueError(f"{name}: unknown or unbalanced directive near {markup[leftover.start():leftover.start() + 40]!r}")
    return markup


def esc(text):
    return html.escape(text, quote=True)


def nav_item(site, page, lang, current, css):
    """A page in the global navigation or the footer; None for a page not yet published, which is left out until it is."""
    label = esc(site["pages"][page]["label"][lang])
    if not is_published(site, page, lang):
        return None
    here = ' aria-current="page"' if page == current else ""
    return f'<li><a href="{url(site, page, lang)}"{here}>{label}</a></li>'


def other_language(site, page, lang):
    """(href, code, name) of the language switch: the same page in the other language, else its home page."""
    other = next(code for code in site["text"] if code != lang)
    target = page if is_published(site, page, other) else "home"
    return url(site, target, other), other, site["text"][lang]["other_language"]


def global_nav(site, page, lang):
    text = site["text"][lang]
    links = [nav_item(site, p, lang, page, "gnav") for p in site["nav"]]
    items = "\n".join(f"        {item}" for item in links if item)
    href, code, name = other_language(site, page, lang)
    return f"""  <header class="gnav">
    <nav class="gnav__bar" aria-label="{esc(text['nav_label'])}">
      <a class="gnav__brand" href="{url(site, 'home', lang)}" aria-label="{esc(text['home_label'])}"><img src="/assets/logo-96.png" alt="" width="22" height="22"><span>MacPocket</span></a>
      <ul class="gnav__list">
{items}
      </ul>
      <details class="gnav__menu">
        <summary>{esc(text['menu'])}</summary>
        <ul>
{items}
        </ul>
      </details>
      <a class="gnav__lang" href="{href}" hreflang="{code}" lang="{code}">{esc(name)}</a>
    </nav>
  </header>"""


def ribbon(site, page, lang, entry):
    spec = entry.get("ribbon")
    if not spec:
        return ""
    text = site["text"][lang]
    links = "\n".join(f'        <li><a href="{esc(href)}">{esc(label)}</a></li>' for href, label in spec["links"])
    link_list = f'\n      <ul class="ribbon__links">\n{links}\n      </ul>' if links else ""
    return f"""
  <nav class="ribbon" aria-label="{esc(spec['title'])}">
    <div class="ribbon__bar">
      <a class="ribbon__title" href="#main">{esc(spec['title'])}</a>{link_list}
      <a class="button button--small ribbon__download" href="{download_link(site, lang)}">{esc(text['download'])}</a>
    </div>
  </nav>"""


def footer_link(site, lang, target, label):
    kind, _, rest = target.partition(":")
    if kind == "github":
        return f'<li><a href="{site["repository"]}{rest}">{esc(label)}</a></li>'
    if rest == "download":
        return f'<li><a href="{download_link(site, lang)}">{esc(label)}</a></li>'
    if not is_published(site, rest, lang):
        return None
    return f'<li><a href="{url(site, rest, lang)}">{esc(label)}</a></li>'


def footer(site, page, lang):
    text = site["text"][lang]
    columns = []
    for title, links in text["footer_columns"]:
        if links == "pages":
            items = [nav_item(site, p, lang, page, "footer") for p in site["nav"]]
        else:
            items = [footer_link(site, lang, target, label) for target, label in links]
        items = [item for item in items if item]
        body = "\n".join(f"          {item}" for item in items)
        columns.append(f'      <div class="footer__column">\n        <h2>{esc(title)}</h2>\n        <ul>\n{body}\n        </ul>\n      </div>')
    href, code, name = other_language(site, page, lang)
    version = esc(text["footer_version"]).replace("{version}", "<!--release:version-->0<!--/release:version-->")
    return f"""  <footer class="footer">
    <nav class="footer__grid" aria-label="{esc(text['footer_label'])}">
{chr(10).join(columns)}
    </nav>
    <div class="footer__base">
      <p><a href="{url(site, 'changelog', lang)}">{version}</a></p>
      <p>{esc(text['footer_legal'])}</p>
      <p><a href="{href}" hreflang="{code}" lang="{code}">{esc(name)}</a></p>
    </div>
  </footer>"""


def head(site, page, lang, entry, source_name, has_stylesheet):
    text = site["text"][lang]
    title, description = esc(entry["title"]), esc(entry.get("description", ""))
    lines = [
        "<!doctype html>",
        f"<!-- Generated from site-src/pages/{source_name} by scripts/site/build-changelog.py. Do not edit by hand. -->",
        f'<html lang="{lang}">',
        "<head>",
        '  <meta charset="utf-8">',
        '  <meta name="viewport" content="width=device-width, initial-scale=1">',
        f"  <title>{title}</title>",
    ]
    if entry.get("noindex"):
        lines.append('  <meta name="robots" content="noindex">')
    else:
        lines.append(f'  <meta name="description" content="{description}">')
        lines.append('  <meta name="robots" content="max-image-preview:large">')
    lines += [
        '  <meta name="theme-color" content="#ffffff" media="(prefers-color-scheme: light)">',
        '  <meta name="theme-color" content="#000000" media="(prefers-color-scheme: dark)">',
        '  <meta name="color-scheme" content="light dark">',
        '  <link rel="icon" href="/assets/logo-96.png" type="image/png" sizes="96x96">',
        '  <link rel="apple-touch-icon" href="/assets/logo-180.png">',
    ]
    if not entry.get("noindex"):
        canonical = url(site, page, lang, absolute=True)
        lines.append(f'  <link rel="canonical" href="{canonical}">')
        lines += [f'  <link rel="alternate" hreflang="{code}" href="{href}">' for code, href in alternates(site, page).items()]
        if entry.get("feed"):
            lines.append(f'  <link rel="alternate" type="application/atom+xml" title="{esc(text["feed_title"])}" href="{site["repository"]}/releases.atom">')
        social = esc(entry.get("social_description", entry["description"]))
        image = site["origin"] + text["social_image"]
        lines += [
            '  <meta property="og:type" content="website">',
            '  <meta property="og:site_name" content="MacPocket">',
            f'  <meta property="og:title" content="{title}">',
            f'  <meta property="og:description" content="{social}">',
            f'  <meta property="og:url" content="{canonical}">',
            f'  <meta property="og:image" content="{image}">',
            '  <meta property="og:image:width" content="2000">',
            '  <meta property="og:image:height" content="1066">',
            f'  <meta property="og:image:alt" content="{esc(text["social_image_alt"])}">',
            f'  <meta property="og:locale" content="{text["locale"]}">',
            '  <meta name="twitter:card" content="summary_large_image">',
            f'  <meta name="twitter:title" content="{title}">',
            f'  <meta name="twitter:description" content="{social}">',
            f'  <meta name="twitter:image" content="{image}">',
        ]
    # main.js is loaded without defer on purpose: its first statement marks <html> as scripted before the first
    # paint, so animated scenes never flash their end state and snap back. It waits for the DOM before doing more.
    lines.append('  <link rel="stylesheet" href="/style.css">')
    if has_stylesheet:
        lines.append(f'  <link rel="stylesheet" href="{stylesheet_url(page)}">')
    lines.append('  <script src="/main.js"></script>')
    if "jsonld" in entry.get("markers", ()):
        lines.append("  <!--release:jsonld--><!--/release:jsonld-->")
    lines.append("</head>")
    return "\n".join(lines)


def render_page(root, site, page, lang):
    entry = site["pages"][page][lang]
    source_name = entry["source"]
    _, source = split_source((root / "site-src" / "pages" / source_name).read_text(encoding="utf-8"), source_name)
    body = resolve(site, source, lang, f"site-src/pages/{source_name}").strip("\n")
    text = site["text"][lang]
    return f"""{head(site, page, lang, entry, source_name, page in page_stylesheets(root, site))}
<body class="page-{page}">
  <a class="skip" href="#main">{esc(text['skip'])}</a>
{global_nav(site, page, lang)}{ribbon(site, page, lang, entry)}
  <main id="main">
{body}
  </main>
{footer(site, page, lang)}
</body>
</html>
"""


def render_sitemap(site):
    rows = ['<?xml version="1.0" encoding="UTF-8"?>',
            "<!-- Generated from site-src/site.json by scripts/site/build-changelog.py. Do not edit by hand. -->",
            '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">']
    for page, info in site["pages"].items():
        for lang in languages_of(site, page):
            entry = info[lang]
            if entry.get("noindex"):
                continue
            rows += ["  <url>", f"    <loc>{url(site, page, lang, absolute=True)}</loc>"]
            rows += [f'    <xhtml:link rel="alternate" hreflang="{code}" href="{href}"/>'
                     for code, href in alternates(site, page).items() if code != "x-default"]
            # The changelog changes with each release, so its date is the latest release's (filled as a marker);
            # other pages change with site work too, and Google ignores a lastmod it cannot trust.
            if entry.get("lastmod"):
                rows.append("    <!--release:lastmod--><lastmod>0</lastmod><!--/release:lastmod-->")
            rows.append("  </url>")
    rows.append("</urlset>")
    return "\n".join(rows) + "\n"


FOUNDATION = "00-foundation.css"
STYLESHEET_HEADER = "/* Generated from site-src/styles/{} by scripts/site/build-changelog.py; edit that file, not this one. */\n"


def page_stylesheets(root, site):
    """{page id: its own stylesheet source}: site-src/styles/NN-<page id>.css. Every file there but the foundation
    must belong to a page, so a stray or misnamed file fails the build instead of silently styling nothing."""
    sheets = {}
    for path in sorted((root / "site-src" / "styles").glob("*.css")):
        if path.name == FOUNDATION:
            continue
        number, _, page = path.stem.partition("-")
        if not number.isdigit() or page not in site["pages"]:
            raise ValueError(f"site-src/styles/{path.name}: not NN-<page id>.css for a page in site.json")
        if page in sheets:
            raise ValueError(f"site-src/styles/: two stylesheets for {page}")
        sheets[page] = path
    return sheets


def stylesheet_url(page):
    return f"/styles/{page}.css"


def render_stylesheets(root, site):
    """{site file: css}: site/style.css (the foundation every page loads, cached across pages) and one
    site/styles/<page>.css per page that has its own rules, loaded by that page only."""
    foundation = root / "site-src" / "styles" / FOUNDATION
    files = {root / "site" / "style.css": STYLESHEET_HEADER.format(FOUNDATION) + foundation.read_text(encoding="utf-8")}
    for page, path in page_stylesheets(root, site).items():
        files[root / "site" / stylesheet_url(page).lstrip("/")] = STYLESHEET_HEADER.format(path.name) + path.read_text(encoding="utf-8")
    return files


def render_script(root):
    """site/main.js: every file in site-src/scripts/, in file-name order. 00-core.js opens one function and
    99-start.js closes it, so a page file in between shares its helpers and adds modules to `modules`."""
    parts = sorted((root / "site-src" / "scripts").glob("*.js"))
    if not parts or parts[0].name != "00-core.js" or parts[-1].name != "99-start.js":
        raise ValueError("site-src/scripts/ must start with 00-core.js and end with 99-start.js")
    header = "/* Generated from site-src/scripts/ by scripts/site/build-changelog.py; edit those files, not this one. */\n"
    return header + "\n".join(part.read_text(encoding="utf-8") for part in parts)


def outputs(root):
    """{site file: (language, its markup before the release markers are filled, the markers it must carry)}, every
    one rendered from site-src/."""
    site = registry(root)
    files = {}
    for page, info in site["pages"].items():
        for lang in site["text"]:
            entry = info.get(lang)
            if not published(entry):
                continue
            required = tuple(entry.get("markers", ()))
            files[root / "site" / output_file(entry["path"])] = (lang, render_page(root, site, page, lang), required)
    for path, css in render_stylesheets(root, site).items():
        files[path] = ("en", css, ())
    files[root / "site" / "main.js"] = ("en", render_script(root), ())
    needs_date = any(entry.get("lastmod") for info in site["pages"].values() for entry in info.values() if isinstance(entry, dict))
    files[root / "site" / "sitemap.xml"] = ("en", render_sitemap(site), ("lastmod",) if needs_date else ())
    return files


def self_test():
    site = {
        "origin": "https://example.test", "download": "https://example.test/app.dmg", "repository": "https://example.test/repo",
        "nav": ["feature", "later"],
        "text": {lang: {"skip": "s", "nav_label": "n", "menu": "m", "home_label": "h", "download": "Download", "other_language": "o",
                        "footer_label": "f", "footer_columns": [["Explore", "pages"], ["Get", [["page:download", "D"], ["github:/issues", "I"]]]],
                        "footer_version": "Version {version}", "footer_legal": "l", "social_image": "/i.png", "social_image_alt": "a",
                        "locale": "x", "feed_title": "t"} for lang in ("en", "tr")},
        "pages": {
            "home": {"label": {"en": "Home", "tr": "Ana"}, "en": {"path": "/", "source": "x"}, "tr": {"path": "/tr/", "source": "x"}},
            "feature": {"label": {"en": "Feature", "tr": "Özellik"}, "en": {"path": "/feature/", "source": "y", "title": "T", "description": "D"}, "tr": {"path": "/tr/ozellik/"}},
            "later": {"label": {"en": "Later", "tr": "Sonra"}, "en": {"path": "/later/"}},
            "download": {"label": {"en": "Download"}, "en": {"path": "/download/"}},
            "changelog": {"label": {"en": "Changelog", "tr": "Günlük"}, "en": {"path": "/changelog/", "source": "c", "lastmod": True}, "tr": {"path": "/tr/changelog/", "source": "c"}},
        },
    }
    meta, body = split_source('<!--page {"title": "T"} -->\n<p>x</p>', "t.html")
    assert meta == {"title": "T"} and body == "<p>x</p>", (meta, body)
    assert split_source("<p>x</p>", "t.html") == ({}, "<p>x</p>")
    try:
        split_source('<!--page {"path": "/x/"} -->', "t.html")
    except ValueError:
        pass
    else:
        raise AssertionError("front matter may not move a page")
    assert output_file("/") == "index.html" and output_file("/a/") == "a/index.html" and output_file("/404.html") == "404.html"
    assert alternates(site, "home") == {"en": "https://example.test/", "tr": "https://example.test/tr/", "x-default": "https://example.test/"}
    assert alternates(site, "feature") == {}, "a page in one language has no alternates"
    resolved = resolve(site, '<a href="{{url:feature}}">x</a><!--if:later--><a href="{{url:later}}">l</a><!--else:later--><span>l</span><!--/if:later-->'
                             '<!--if:feature-->yes<!--/if:feature--><a href="{{download}}">d</a><a href="{{dmg}}">f</a>', "en", "t")
    assert resolved == ('<a href="/feature/">x</a><span>l</span>yes<a href="https://example.test/app.dmg">d</a>'
                        '<a href="https://example.test/app.dmg">f</a>'), resolved
    for broken in ("{{url:later}}", "{{nope}}", "<!--if:feature-->x"):
        try:
            resolve(site, broken, "en", "t")
        except ValueError:
            continue
        raise AssertionError(f"accepted {broken!r}")
    nav = global_nav(site, "feature", "en")
    assert '<a href="/feature/" aria-current="page">Feature</a>' in nav and '>Later<' not in nav and 'href="/later/"' not in nav
    assert ">Later<" not in footer(site, "home", "en"), "a page not yet published is left out of the footer too"
    assert 'href="/tr/" hreflang="tr"' in nav, "the switch falls back to the other language's home page"
    assert footer_link(site, "en", "page:download", "D") == '<li><a href="https://example.test/app.dmg">D</a></li>', "download falls back to the file"
    assert "<!--release:version-->" in footer(site, "home", "en")
    sitemap = render_sitemap(site)
    assert sitemap.count("<url>") == 5 and "/later/" not in sitemap and sitemap.count("<!--release:lastmod-->") == 1, sitemap
    assert '<xhtml:link rel="alternate" hreflang="tr" href="https://example.test/tr/"/>' in sitemap
