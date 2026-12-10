"""Assembles the public site's pages from site-src/, the one place their shared parts are written.

site-src/site.json is the page registry: every page of the site, its URL in each language, its name, colour (`tint`,
from the app's page colours) and one line about it (`blurb`), and the app's sidebar groups the feature pages sit in.
A page in a language is
  - generated when its entry names a `source` (site-src/pages/<lang>/<page>.html, the contents of <main>);
  - planned otherwise: it has a URL but is not published, so nothing links to it yet.
A source starts with front matter (<!--page {json} -->): title, description, the page header (headline, intro), the
section links of its strip (sections), release markers. Every generated page gets the same head, bar, Features menu,
section strip, page header, "Next in" card and footer, all drawn from the registry, so a change to them is one change.
sitemap.xml is generated from the same registry, and scripts/check/site-seo.py reads it to know which pages exist.
Styles and scripts are written to site/build/ under content-hashed names (see Assets).

Sources may use these directives, resolved per language:
  {{url:PAGE}}                                the page's URL; an error when it is not published in that language
  {{download}}, {{repository}}                the download link (the Download page once published) and the source
  {{dmg}}                                     the disk image of the latest release itself, for the Download page
  {{features}}                                every feature page in the Features menu's groups, as content (home page)
  {{crop:NAME|ALT}}                           a crop of an app render (site-src/crops/*.tsv) as a light/dark <picture>;
                                              {{crop:NAME|ALT|eager}} for one in the first screen (not lazy-loaded)
  <!--if:PAGE-->…<!--else:PAGE-->…<!--/if:PAGE-->   the first part when PAGE is published, else the second (optional)
Release markers (<!--release:NAME-->…<!--/release:NAME-->) pass through; scripts/site/build-changelog.py fills them,
which is also the script that writes everything this module renders.

The module is loaded by path (python3 -I keeps the script directory off sys.path), so it imports only the standard
library.
"""
import colorsys
import hashlib
import html
import json
import pathlib
import re
import struct
import tempfile

CONDITIONAL = re.compile(r"<!--if:([\w-]+)-->(.*?)(?:<!--else:\1-->(.*?))?<!--/if:\1-->", re.S)
URL_DIRECTIVE = re.compile(r"\{\{url:([\w-]+)\}\}")
LEFTOVER = re.compile(r"\{\{[^}]*\}\}|<!--(?:if|else|/if):")


FRONT_MATTER = re.compile(r"\A<!--page\s*(\{.*?\})\s*-->\n?", re.S)
# What a page's own source may say about itself; where it lives (path, source) stays in site.json.
PAGE_KEYS = {"title", "description", "social_description", "headline", "intro", "sections", "markers", "noindex", "lastmod"}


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
    check_registry(site)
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


def resolve(site, markup, lang, name, crops=None):
    """Applies the source directives for one language."""
    markup = CONDITIONAL.sub(lambda m: m[2] if is_published(site, m[1], lang) else (m[3] or ""), markup)
    markup = URL_DIRECTIVE.sub(lambda m: url(site, m[1], lang), markup)
    markup = markup.replace("{{download}}", download_link(site, lang)).replace("{{repository}}", site["repository"]).replace("{{dmg}}", site["download"])
    if "{{features}}" in markup:
        markup = markup.replace("{{features}}", feature_bands(site, lang))
    if crops is not None:
        markup = CROP_DIRECTIVE.sub(lambda m: crops.picture(m[1], m[2], lang, eager=bool(m[3])), markup)
    leftover = LEFTOVER.search(markup)
    if leftover:
        raise ValueError(f"{name}: unknown or unbalanced directive near {markup[leftover.start():leftover.start() + 40]!r}")
    return markup


def esc(text):
    return html.escape(text, quote=True)


# --- crops ------------------------------------------------------------------------------------------------------

CROP_DIRECTIVE = re.compile(r"\{\{crop:([\w-]+)\|([^{}|]+)(\|eager)?\}\}")
THEMES = ("light", "dark")


def png_size(path):
    """(width, height) from a PNG's IHDR chunk."""
    with open(path, "rb") as file:
        header = file.read(24)
    if header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
        raise ValueError(f"{path}: not a PNG")
    return struct.unpack(">II", header[16:24])


class Crops:
    """The crops of the app renders (site-src/crops/*.tsv, cut by scripts/site/crop-images.sh into docs/assets/), and
    the <picture> markup for {{crop:NAME|ALT}}: a dark <source> and a light one, AVIF at the display width and twice it,
    PNG fallback. Width and height come from the cut file itself, so the markup cannot drift from the image."""

    def __init__(self, root):
        self.assets = root / "docs" / "assets"
        self.widths = {}
        for tsv in sorted((root / "site-src" / "crops").glob("*.tsv")):
            for line in tsv.read_text(encoding="utf-8").splitlines():
                if not line.strip() or line.startswith("#"):
                    continue
                fields = line.split("\t")
                name = fields[0].replace("-{lang}", "").replace("-{theme}", "")
                if name in self.widths:
                    raise ValueError(f"{tsv.name}: crop {name} is defined twice")
                self.widths[name] = int(fields[6])

    def picture(self, name, alt, lang, eager=False):
        if name not in self.widths:
            raise ValueError(f"crop {name}: not in site-src/crops/*.tsv")
        width = self.widths[name]
        files = {}
        for theme in THEMES:
            stem = f"{name}-{lang}-{theme}"
            for file in (f"{stem}.png", f"{stem}-{width}.avif", f"{stem}-{width * 2}.avif"):
                if not (self.assets / file).exists():
                    raise ValueError(f"crop {name}: docs/assets/{file} is missing; run scripts/site/crop-images.sh")
            files[theme] = stem
        png_width, png_height = png_size(self.assets / f"{files['light']}.png")
        height = round(png_height * width / png_width)
        # Phones show the crop at its natural size and let it scroll sideways (style.css), so it never shrinks to
        # unreadable; wider screens fit it to the column.
        sizes = f"(max-width: 734px) {width}px, (max-width: 1120px) 87.5vw, {width}px"
        loading = "" if eager else ' loading="lazy"'
        # The alt text is written in HTML in the source (its entities stay as they are); only a quote would end it.
        alt_text = alt.strip().replace('"', "&quot;")

        def srcset(stem):
            return f"/assets/{stem}-{width}.avif {width}w, /assets/{stem}-{width * 2}.avif {width * 2}w"
        return (f'<picture data-crop>'
                f'<source media="(prefers-color-scheme: dark)" type="image/avif" srcset="{srcset(files["dark"])}" sizes="{sizes}">'
                f'<source type="image/avif" srcset="{srcset(files["light"])}" sizes="{sizes}">'
                f'<source media="(prefers-color-scheme: dark)" srcset="/assets/{files["dark"]}.png">'
                f'<img src="/assets/{files["light"]}.png" width="{width}" height="{height}" alt="{alt_text}"{loading} decoding="async">'
                f'</picture>')


# --- icons and page colours -------------------------------------------------------------------------------------

SYMBOL = re.compile(r'<symbol id="i-([\w-]+)".*?</symbol>', re.S)


def icon_library(root):
    """{name: <symbol> markup} from site-src/icons.svg."""
    text = (root / "site-src" / "icons.svg").read_text(encoding="utf-8")
    return {m[1]: m[0] for m in SYMBOL.finditer(text)}


def icon(name, css=""):
    extra = f" {css}" if css else ""
    return f'<svg class="icon{extra}" aria-hidden="true" focusable="false"><use href="#i-{name}"/></svg>'


def tile(site, page, size):
    """The app's icon tile: the page's colour with a white glyph."""
    return f'<span class="ptile ptile--{size} t-{page}" aria-hidden="true">{icon(icon_name(site, page))}</span>'


def icon_name(site, page):
    return site["pages"][page].get("icon", page)


def sprite(library, markup):
    """A hidden <svg> holding every symbol `markup` refers to, so <use> stays on the page (no request, no CSP rule)."""
    used = sorted(set(re.findall(r'<use href="#i-([\w-]+)"', markup)))
    missing = [name for name in used if name not in library]
    if missing:
        raise ValueError(f"site-src/icons.svg has no symbol for {missing}")
    if not used:
        return ""
    return '  <svg class="sprite" aria-hidden="true" focusable="false">' + "".join(library[name] for name in used) + "</svg>\n"


def luminance(hex_colour):
    channels = [int(hex_colour[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    linear = [c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4 for c in channels]
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]


def contrast(a, b):
    high, low = sorted((luminance(a), luminance(b)), reverse=True)
    return (high + 0.05) / (low + 0.05)


# The darkest surface text sits on in light mode, and the lightest in dark mode (PocketPlatform.swift: the sidebar
# well and the raised card). A page's text colour clears AA on both, so it is safe on every surface in between.
LIGHT_SURFACE, DARK_SURFACE = "#EFF1F5", "#25272E"
TEXT_CONTRAST = 4.6


def readable(hex_colour, surface, darken):
    """The page colour moved in lightness only as far as it takes to read as text on `surface`."""
    r, g, b = (int(hex_colour[i:i + 2], 16) / 255 for i in (1, 3, 5))
    hue, lightness, saturation = colorsys.rgb_to_hls(r, g, b)
    for _ in range(200):
        candidate = "#" + "".join(f"{round(v * 255):02X}" for v in colorsys.hls_to_rgb(hue, lightness, saturation))
        if contrast(candidate, surface) >= TEXT_CONTRAST:
            return candidate
        lightness = max(0.0, lightness - 0.005) if darken else min(1.0, lightness + 0.005)
    raise ValueError(f"no readable shade of {hex_colour} on {surface}")


def tint_css(site):
    """One class per page colour: --tint is the app's colour (fills, icon tiles), --tint-ink the same hue made
    readable as text in each scheme. Written into style.css, so site.json stays the one place a colour is set."""
    light, dark = [], []
    for page, info in site["pages"].items():
        colour = info["tint"]
        light.append(f".t-{page} {{ --tint: {colour}; --tint-ink: {readable(colour, LIGHT_SURFACE, True)}; }}")
        dark.append(f"  .t-{page} {{ --tint-ink: {readable(colour, DARK_SURFACE, False)}; }}")
    return ("\n/* Page colours, generated from site-src/site.json (tint) by scripts/site/pages.py. */\n" + "\n".join(light)
            + "\n@media (prefers-color-scheme: dark) {\n" + "\n".join(dark) + "\n}\n")


# --- navigation -------------------------------------------------------------------------------------------------

def feature_order(site):
    """Every feature page in the app's order, with its group: [(page, group)]."""
    return [(page, group) for group in site["groups"] for page in group["pages"]]


def other_language(site, page, lang):
    """(href, code, name) of the language switch: the same page in the other language, else its home page."""
    other = next(code for code in site["text"] if code != lang)
    target = page if is_published(site, page, other) else "home"
    return url(site, target, other), other, site["text"][lang]["other_language"]


def current(page, target):
    return ' aria-current="page"' if page == target else ""


def menu_row(site, target, lang, page):
    info = site["pages"][target]
    name = esc(info["label"][lang])
    if info.get("parent"):
        return (f'<li class="menu__sub"><a href="{url(site, target, lang)}"{current(page, target)}>'
                f'{tile(site, target, "xs")}<span class="menu__name">{name}</span></a></li>')
    return (f'<li><a href="{url(site, target, lang)}"{current(page, target)}>{tile(site, target, "sm")}'
            f'<span class="menu__text"><span class="menu__name">{name}</span>'
            f'<span class="menu__blurb">{esc(info["blurb"][lang])}</span></span></a></li>')


def features_menu(site, page, lang):
    """The Features panel: the app's sidebar groups, each page with its tile and one line. On phones it is a full-height
    sheet that also carries the bar's links. Without JavaScript it never opens: the trigger is then a link to the
    same list on the home page."""
    text = site["text"][lang]
    groups = []
    for group in site["groups"]:
        rows = [menu_row(site, target, lang, page) for target in group["pages"] if is_published(site, target, lang)]
        if not rows:
            continue
        heading = f"menu-{group['id']}"
        body = "\n".join(f"          {row}" for row in rows)
        groups.append(f'      <div class="menu__group">\n        <p class="menu__title" id="{heading}">{esc(group["label"][lang])}</p>\n'
                      f'        <ul aria-labelledby="{heading}">\n{body}\n        </ul>\n      </div>')
    href, code, name = other_language(site, page, lang)
    extra = [f'<li><a href="{url(site, target, lang)}"{current(page, target)}>{esc(site["pages"][target]["label"][lang])}</a></li>'
             for target in ("privacy", "changelog") if is_published(site, target, lang)]
    extra.append(f'<li><a href="{href}" hreflang="{code}" lang="{code}">{esc(name)}</a></li>')
    return f"""  <div class="menu" id="menu" hidden>
    <nav class="menu__panel" aria-label="{esc(text['features_label'])}">
      <div class="menu__head"><p class="menu__heading">{esc(text['features'])}</p><button class="menu__close" type="button" aria-label="{esc(text['close'])}">{icon('close')}</button></div>
      <div class="menu__groups">
{chr(10).join(groups)}
      </div>
      <ul class="menu__extra">
        {chr(10).join('        ' + item for item in extra).lstrip()}
      </ul>
      <div class="menu__foot"><a class="button" href="{download_link(site, lang)}">{esc(text['download'])}</a></div>
    </nav>
  </div>"""


def feature_bands(site, lang):
    """{{features}}: every feature page as content, in the Features menu's groups and order (the home page's list, and
    where the Features button leads without JavaScript)."""
    text = site["text"][lang]
    bands = []
    for group in site["groups"]:
        top = [p for p in group["pages"] if is_published(site, p, lang) and not site["pages"][p].get("parent")]
        if not top:
            continue
        items = []
        for target in top:
            info = site["pages"][target]
            subs = [p for p in group["pages"] if site["pages"][p].get("parent") == target and is_published(site, p, lang)]
            sub_list = ""
            if subs:
                rows = "".join(f'<li><a class="fx__sub t-{s}" href="{url(site, s, lang)}">{tile(site, s, "xs")}<span>{esc(site["pages"][s]["label"][lang])}</span></a></li>'
                               for s in subs)
                sub_list = f'<ul class="fx__subs" aria-label="{esc(text["tool_groups"])}">{rows}</ul>'
            items.append(f'<li class="fx__item"><a class="fx__row t-{target}" href="{url(site, target, lang)}">{tile(site, target, "md")}'
                         f'<span class="fx__text"><span class="fx__name">{esc(info["label"][lang])}</span>'
                         f'<span class="fx__blurb">{esc(info["blurb"][lang])}</span></span></a>{sub_list}</li>')
        heading = f"fx-{group['id']}"
        bands.append(f'<div class="fx__band card"><h3 class="fx__group" id="{heading}">{esc(group["label"][lang])}</h3>'
                     f'<ul class="fx__list" aria-labelledby="{heading}">{"".join(items)}</ul></div>')
    return "\n".join(bands)


def global_nav(site, page, lang):
    text = site["text"][lang]
    home = url(site, "home", lang)
    features = f"{home}#features"
    links = [f'<li><a class="bar__link" href="{url(site, target, lang)}"{current(page, target)}>{esc(site["pages"][target]["label"][lang])}</a></li>'
             for target in ("privacy", "changelog") if is_published(site, target, lang)]
    href, code, name = other_language(site, page, lang)
    in_features = page in dict(feature_order(site))
    here = ' data-current="true"' if in_features else ""
    return f"""  <header class="bar">
    <div class="bar__in">
      <a class="bar__brand" href="{home}" aria-label="{esc(text['home_label'])}"><img src="/assets/logo-44.png" srcset="/assets/logo-44.png 2x, /assets/logo-66.png 3x" alt="" width="22" height="22"><span>MacPocket</span></a>
      <nav class="bar__nav" aria-label="{esc(text['nav_label'])}">
        <ul>
          <li><a class="bar__link bar__features" href="{features}" data-menu aria-controls="menu"{here}>{esc(text['features'])}{icon('chevron', 'bar__chevron')}</a></li>
          {chr(10).join('          ' + link for link in links).lstrip()}
        </ul>
      </nav>
      <div class="bar__end">
        <a class="bar__lang" href="{href}" hreflang="{code}" lang="{code}">{esc(name)}</a>
        <a class="button button--small bar__download" href="{download_link(site, lang)}">{esc(text['download'])}</a>
        <a class="bar__menu" href="{features}" data-menu aria-controls="menu" aria-label="{esc(text['menu'])}">{icon('menu')}</a>
      </div>
    </div>
{features_menu(site, page, lang)}
  </header>"""


def family_of(site, page):
    return next((members for members in site.get("families", {}).values() if page in members), None)


def strip(site, page, lang, entry):
    """The page's section links, in a slim strip under the bar (an "On this page" navigation), led by the sibling
    tabs when the page is one tab of an app screen (Disk Manager, Tools)."""
    sections = entry.get("sections") or []
    family = family_of(site, page)
    if not sections and not family:
        return ""
    text = site["text"][lang]
    parts = []
    if family:
        tabs = "".join(f'<li><a href="{url(site, member, lang)}"{current(page, member)}>{esc(site["pages"][member]["label"][lang])}</a></li>'
                       for member in family if is_published(site, member, lang))
        parts.append(f'<ul class="strip__tabs">{tabs}</ul>')
    if sections:
        links = "".join(f'<li><a href="{esc(href)}">{esc(label)}</a></li>' for href, label in sections)
        parts.append(f'<ul class="strip__links">{links}</ul>')
    return f"""
  <nav class="strip t-{page}" aria-label="{esc(text['on_this_page'])}">
    <div class="strip__in">{''.join(parts)}</div>
  </nav>"""


def page_head(site, page, lang, entry):
    """The page header, as the app draws one: the page's icon tile and name, then the headline and one sentence."""
    if "headline" not in entry:
        return ""
    name = esc(site["pages"][page]["label"][lang])
    return f"""    <header class="phead t-{page}" id="top">
      {tile(site, page, "lg")}
      <p class="phead__name">{name}</p>
      <h1 class="phead__title">{esc(entry['headline'])}</h1>
      <p class="phead__intro">{esc(entry['intro'])}</p>
    </header>
"""


def next_card(site, page, lang):
    """"Next in {group}": the following feature page in the app's order, wrapping from the last to the first."""
    order = [(target, group) for target, group in feature_order(site) if is_published(site, target, lang)]
    pages = [target for target, _ in order]
    if page not in pages:
        return ""
    target, group = order[(pages.index(page) + 1) % len(order)]
    if target == page:
        return ""
    info = site["pages"][target]
    kicker = esc(site["text"][lang]["next_in"].replace("{group}", group["label"][lang]))
    return f"""
    <nav class="next" aria-label="{kicker}">
      <a class="next__card t-{target}" href="{url(site, target, lang)}">
        {tile(site, target, "md")}
        <span class="next__text"><span class="next__kicker">{kicker}</span><span class="next__name">{esc(info['label'][lang])}</span><span class="next__blurb">{esc(info['blurb'][lang])}</span></span>
        {icon('arrow', 'next__arrow')}
      </a>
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


def footer_column(title, items):
    body = "\n".join(f"          {item}" for item in items if item)
    return f'      <div class="foot__column">\n        <h2>{esc(title)}</h2>\n        <ul>\n{body}\n        </ul>\n      </div>'


def footer(site, page, lang):
    """The footer card: the app's icon and version, the feature groups (Tools' group pages are reached through
    Tools), then the fixed columns from site.json."""
    text = site["text"][lang]
    columns = []
    for group in site["groups"]:
        items = [f'<li><a href="{url(site, target, lang)}"{current(page, target)}>{esc(site["pages"][target]["label"][lang])}</a></li>'
                 for target in group["pages"] if is_published(site, target, lang) and not site["pages"][target].get("parent")]
        if items:
            columns.append(footer_column(group["label"][lang], items))
    for title, links in text["footer_columns"]:
        columns.append(footer_column(title, [footer_link(site, lang, target, label) for target, label in links]))
    href, code, name = other_language(site, page, lang)
    version = esc(text["footer_version"]).replace("{version}", "<!--release:version-->0<!--/release:version-->")
    return f"""  <footer class="foot">
    <div class="foot__card">
      <div class="foot__brand">
        <img src="/assets/logo-96.png" alt="" width="40" height="40" loading="lazy" decoding="async">
        <p class="foot__name">MacPocket</p>
        <p><a class="foot__version" href="{url(site, 'changelog', lang)}">{version}</a></p>
      </div>
      <nav class="foot__grid" aria-label="{esc(text['footer_label'])}">
{chr(10).join(columns)}
      </nav>
      <div class="foot__base">
        <p>{esc(text['footer_legal'])}</p>
        <p><a href="{href}" hreflang="{code}" lang="{code}">{esc(name)}</a></p>
      </div>
    </div>
  </footer>"""


# --- head and page ----------------------------------------------------------------------------------------------

def head(site, page, lang, entry, source_name, assets, has_strip=False):
    text = site["text"][lang]
    title, description = esc(entry["title"]), esc(entry.get("description", ""))
    lines = [
        "<!doctype html>",
        f"<!-- Generated from site-src/pages/{source_name} by scripts/site/build-changelog.py. Do not edit by hand. -->",
        f'<html lang="{lang}"' + (' class="has-strip"' if has_strip else "") + ">",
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
        f'  <meta name="theme-color" content="{LIGHT_CANVAS}" media="(prefers-color-scheme: light)">',
        f'  <meta name="theme-color" content="{DARK_CANVAS}" media="(prefers-color-scheme: dark)">',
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
    # The marker script is the only one loaded without defer: it marks <html> as scripted before the first paint, so
    # animated scenes never flash their end state and snap back. Everything else waits for the parsed page.
    lines.append(f'  <script src="{assets.urls["marker"]}"></script>')
    lines.append(f'  <link rel="stylesheet" href="{assets.urls["style"]}">')
    if page in assets.page_styles:
        lines.append(f'  <link rel="stylesheet" href="{assets.page_styles[page]}">')
    lines.append(f'  <script src="{assets.urls["core"]}" defer></script>')
    if page in assets.page_scripts:
        lines.append(f'  <script src="{assets.page_scripts[page]}" defer></script>')
    if "jsonld" in entry.get("markers", ()):
        lines.append("  <!--release:jsonld--><!--/release:jsonld-->")
    lines.append("</head>")
    return "\n".join(lines)


LIGHT_CANVAS, DARK_CANVAS = "#F4F5F8", "#121317"


def render_page(root, site, page, lang, assets, crops, library):
    entry = site["pages"][page][lang]
    source_name = entry["source"]
    _, source = split_source((root / "site-src" / "pages" / source_name).read_text(encoding="utf-8"), source_name)
    body = resolve(site, source, lang, f"site-src/pages/{source_name}", crops).strip("\n")
    text = site["text"][lang]
    section_strip = strip(site, page, lang, entry)
    chrome = f"{global_nav(site, page, lang)}{section_strip}"
    main = f"{page_head(site, page, lang, entry)}{body}{next_card(site, page, lang)}"
    end = footer(site, page, lang)
    return f"""{head(site, page, lang, entry, source_name, assets, bool(section_strip))}
<body class="page-{page} t-{page}">
{sprite(library, chrome + main + end)}  <a class="skip" href="#main">{esc(text['skip'])}</a>
{chrome}
  <main id="main">
{main}
  </main>
{end}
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




# --- styles and scripts -----------------------------------------------------------------------------------------

FOUNDATION = "00-foundation.css"
CORE = "00-core.js"
BUILD = "build"
GENERATED = "/* Generated from site-src/{} by scripts/site/build-changelog.py; edit that, not this. */\n"
MARKER = 'document.documentElement.classList.add("js");\n'


def per_page(root, site, folder, suffix, shared):
    """{page id: source}: site-src/<folder>/NN-<page id><suffix>, every file but the shared one. A stray or misnamed
    file fails the build instead of silently doing nothing."""
    found = {}
    for path in sorted((root / "site-src" / folder).glob(f"*{suffix}")):
        if path.name == shared:
            continue
        number, _, page = path.name[: -len(suffix)].partition("-")
        if not number.isdigit() or page not in site["pages"]:
            raise ValueError(f"site-src/{folder}/{path.name}: not NN-<page id>{suffix} for a page in site.json")
        if page in found:
            raise ValueError(f"site-src/{folder}/: two files for {page}")
        found[page] = path
    return found


def hashed(name, suffix, content):
    """/build/<name>.<content hash><suffix>: a file whose name changes with its content may be cached for good."""
    digest = hashlib.sha256(content.encode("utf-8")).hexdigest()[:10]
    return f"/{BUILD}/{name}.{digest}{suffix}"


class Assets:
    """The site's styles and scripts under site/build/, named by content so they are cached immutably:
      style      site-src/styles/00-foundation.css plus the page colours, loaded by every page
      <page>     site-src/styles/NN-<page>.css and site-src/scripts/NN-<page>.js, loaded by that page only
      marker     one line that marks <html> as scripted, the only script loaded before the first paint
      core       site-src/scripts/00-core.js, deferred; page scripts register with it (window.MacPocket)."""

    def __init__(self, root, site):
        self.files, self.urls, self.page_styles, self.page_scripts = {}, {}, {}, {}
        styles = root / "site-src" / "styles"
        scripts = root / "site-src" / "scripts"
        self.add("style", "style", ".css", GENERATED.format(f"styles/{FOUNDATION}") + (styles / FOUNDATION).read_text(encoding="utf-8") + tint_css(site))
        self.add("marker", "js", ".js", MARKER)
        self.add("core", "core", ".js", GENERATED.format(f"scripts/{CORE}") + (scripts / CORE).read_text(encoding="utf-8"))
        for page, path in per_page(root, site, "styles", ".css", FOUNDATION).items():
            self.page_styles[page] = self.add(None, page, ".css", GENERATED.format(f"styles/{path.name}") + path.read_text(encoding="utf-8"))
        for page, path in per_page(root, site, "scripts", ".js", CORE).items():
            self.page_scripts[page] = self.add(None, page, ".js", GENERATED.format(f"scripts/{path.name}") + path.read_text(encoding="utf-8"))

    def add(self, key, name, suffix, content):
        address = hashed(name, suffix, content)
        self.files[address.lstrip("/")] = content
        if key:
            self.urls[key] = address
        return address


def outputs(root):
    """{site file: (language, its markup before the release markers are filled, the markers it must carry)}, every
    one rendered from site-src/. site/build/ holds nothing else (see stray_files)."""
    site = registry(root)
    assets = Assets(root, site)
    crops = Crops(root)
    library = icon_library(root)
    files = {}
    for page, info in site["pages"].items():
        for lang in site["text"]:
            entry = info.get(lang)
            if not published(entry):
                continue
            required = tuple(entry.get("markers", ()))
            files[root / "site" / output_file(entry["path"])] = (lang, render_page(root, site, page, lang, assets, crops, library), required)
    for relative, content in assets.files.items():
        files[root / "site" / relative] = ("en", content, ())
    needs_date = any(entry.get("lastmod") for info in site["pages"].values() for entry in info.values() if isinstance(entry, dict))
    files[root / "site" / "sitemap.xml"] = ("en", render_sitemap(site), ("lastmod",) if needs_date else ())
    return files


GENERATED_PAGE = "<!-- Generated from site-src/pages/"


def stray_files(root, expected):
    """Generated files the build no longer writes, to delete (or fail on in --check): old hashed names in site/build/
    and generated pages that left the registry. An HTML file without the generator's comment (a verification file,
    say) is not the build's and is left alone; so is site/assets/, copied in at deploy time."""
    site = root / "site"
    found = [path for path in (site / BUILD).rglob("*") if path.is_file()] if (site / BUILD).exists() else []
    found += [path for path in site.rglob("*.html")
              if site / "assets" not in path.parents and GENERATED_PAGE in path.read_text(encoding="utf-8", errors="replace")[:300]]
    return sorted(path for path in found if path not in expected)


def check_registry(site):
    """The page registry agrees with itself: every feature page is in exactly one group, has a colour and a line."""
    listed = [page for group in site["groups"] for page in group["pages"]]
    for page in listed:
        if listed.count(page) > 1 or page not in site["pages"]:
            raise ValueError(f"site.json groups: {page} is unknown or listed twice")
        info = site["pages"][page]
        if "blurb" not in info:
            raise ValueError(f"site.json: feature page {page} has no blurb")
        if info.get("parent") and info["parent"] not in listed:
            raise ValueError(f"site.json: {page} has an unknown parent")
    for page, info in site["pages"].items():
        if not re.fullmatch(r"#[0-9A-Fa-f]{6}", info.get("tint", "")):
            raise ValueError(f"site.json: {page} needs a tint (#RRGGBB)")
    for members in site.get("families", {}).values():
        if any(member not in site["pages"] for member in members):
            raise ValueError(f"site.json families: unknown page in {members}")


def self_test():
    site = {
        "origin": "https://example.test", "download": "https://example.test/app.dmg", "repository": "https://example.test/repo",
        "groups": [{"id": "a", "label": {"en": "Group A", "tr": "A"}, "pages": ["feature", "later"]},
                   {"id": "b", "label": {"en": "Group B", "tr": "B"}, "pages": ["tool", "tool-part"]}],
        "families": {"tools": ["tool", "tool-part"]},
        "text": {lang: {"skip": "s", "nav_label": "n", "menu": "m", "home_label": "h", "download": "Download", "other_language": "o",
                        "footer_label": "f", "footer_columns": [["Get", [["page:download", "D"], ["github:/issues", "I"]]]],
                        "footer_version": "Version {version}", "footer_legal": "l", "social_image": "/i.png", "social_image_alt": "a",
                        "locale": "x", "feed_title": "t", "features": "Features", "features_label": "Features", "close": "c",
                        "next_in": "Next in {group}", "on_this_page": "On this page", "tool_groups": "g"} for lang in ("en", "tr")},
        "pages": {
            "home": {"label": {"en": "Home", "tr": "Ana"}, "tint": "#0A5CFF", "en": {"path": "/", "source": "x"}, "tr": {"path": "/tr/", "source": "x"}},
            "feature": {"label": {"en": "Feature", "tr": "Özellik"}, "tint": "#00A6C8", "blurb": {"en": "Does a thing", "tr": "b"},
                        "en": {"path": "/feature/", "source": "y", "title": "T", "description": "D", "headline": "H & co", "intro": "I",
                               "sections": [["#one", "One"]]}, "tr": {"path": "/tr/ozellik/"}},
            "later": {"label": {"en": "Later", "tr": "Sonra"}, "tint": "#22A55B", "blurb": {"en": "b", "tr": "b"}, "en": {"path": "/later/"}},
            "tool": {"label": {"en": "Tool", "tr": "Araç"}, "tint": "#5F6B7E", "blurb": {"en": "b", "tr": "b"}, "en": {"path": "/tool/", "source": "t"}},
            "tool-part": {"label": {"en": "Part", "tr": "Parça"}, "tint": "#2563EB", "blurb": {"en": "b", "tr": "b"}, "parent": "tool",
                          "en": {"path": "/tool/part/", "source": "p"}},
            "privacy": {"label": {"en": "Privacy"}, "tint": "#0A5CFF", "en": {"path": "/privacy/", "source": "v"}},
            "download": {"label": {"en": "Download"}, "tint": "#0A5CFF", "en": {"path": "/download/"}},
            "changelog": {"label": {"en": "Changelog", "tr": "Günlük"}, "tint": "#0A5CFF", "en": {"path": "/changelog/", "source": "c", "lastmod": True},
                          "tr": {"path": "/tr/changelog/", "source": "c"}},
        },
    }
    check_registry(site)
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
    for broken in ("{{url:later}}", "{{nope}}", "<!--if:feature-->x", "{{crop:x|y}}"):
        try:
            resolve(site, broken, "en", "t")
        except ValueError:
            continue
        raise AssertionError(f"accepted {broken!r}")

    nav = global_nav(site, "feature", "en")
    assert 'href="/feature/" aria-current="page"' in nav and 'href="/later/"' not in nav, "unpublished pages stay out of the menu"
    assert 'class="menu__sub"><a href="/tool/part/"' in nav, "a tool group is indented under its parent"
    assert nav.count('data-menu aria-controls="menu"') == 2 and 'href="/#features"' in nav, "without JS the triggers lead to the home list"
    assert 'href="/tr/" hreflang="tr"' in nav, "the switch falls back to the other language's home page"
    assert 'href="https://example.test/app.dmg">Download<' in nav, "download falls back to the file"

    assert 'aria-label="On this page"' in strip(site, "feature", "en", site["pages"]["feature"]["en"])
    tabs = strip(site, "tool-part", "en", site["pages"]["tool-part"]["en"])
    assert '<ul class="strip__tabs"><li><a href="/tool/">Tool</a></li><li><a href="/tool/part/" aria-current="page">Part</a>' in tabs, tabs
    assert strip(site, "privacy", "en", site["pages"]["privacy"]["en"]) == ""

    head_markup = page_head(site, "feature", "en", site["pages"]["feature"]["en"])
    assert "<h1 class=\"phead__title\">H &amp; co</h1>" in head_markup and "#i-feature" in head_markup
    card = next_card(site, "feature", "en")
    assert 'href="/tool/"' in card and "Next in Group B" in card, "the next page skips unpublished ones and crosses groups"
    assert 'href="/feature/"' in next_card(site, "tool-part", "en"), "the last page wraps to the first"
    assert next_card(site, "privacy", "en") == ""

    bands = feature_bands(site, "en")
    assert bands.count('class="fx__row') == 2 and 'class="fx__sub t-tool-part" href="/tool/part/"' in bands and "/later/" not in bands
    assert resolve(site, "{{features}}", "en", "t") == bands

    end = footer(site, "home", "en")
    assert "<h2>Group A</h2>" in end and ">Later<" not in end and ">Part<" not in end, "footer: published top-level pages only"
    assert "<!--release:version-->" in end

    library = {"feature": '<symbol id="i-feature"></symbol>', "arrow": '<symbol id="i-arrow"></symbol>'}
    assert sprite(library, icon("feature") + icon("arrow") + icon("feature")).count("<symbol") == 2
    try:
        sprite(library, icon("nope"))
    except ValueError:
        pass
    else:
        raise AssertionError("a missing icon must fail")

    for colour in ("#00A6C8", "#FF8A00", "#22A55B", "#0A5CFF", "#5E5CE6"):
        assert contrast(readable(colour, LIGHT_SURFACE, True), LIGHT_SURFACE) >= 4.5
        assert contrast(readable(colour, DARK_SURFACE, False), DARK_SURFACE) >= 4.5
        assert contrast(readable(colour, DARK_SURFACE, False), DARK_CANVAS) >= 4.5
    assert readable("#5F6B7E", LIGHT_SURFACE, True) == "#5F6B7E", "a colour that already reads is kept"
    assert ".t-feature { --tint: #00A6C8; --tint-ink: #" in tint_css(site)

    assert hashed("core", ".js", "a") != hashed("core", ".js", "b") and hashed("core", ".js", "a").startswith("/build/core.")

    sitemap = render_sitemap(site)
    assert sitemap.count("<url>") == 8 and "/later/" not in sitemap and sitemap.count("<!--release:lastmod-->") == 1, sitemap
    assert '<xhtml:link rel="alternate" hreflang="tr" href="https://example.test/tr/"/>' in sitemap

    with tempfile.TemporaryDirectory() as folder:
        root = pathlib.Path(folder)
        (root / "site-src" / "crops").mkdir(parents=True)
        (root / "docs" / "assets").mkdir(parents=True)
        (root / "site-src" / "crops" / "p.tsv").write_text("# c\nshot-{lang}-{theme}\tr.png\t0\t0\t10\t10\t300\n", encoding="utf-8")
        png = b"\x89PNG\r\n\x1a\n" + b"\x00\x00\x00\rIHDR" + struct.pack(">II", 600, 200)
        for theme in THEMES:
            (root / "docs" / "assets" / f"shot-en-{theme}.png").write_bytes(png)
            for width in (300, 600):
                (root / "docs" / "assets" / f"shot-en-{theme}-{width}.avif").write_bytes(b"")
        crops = Crops(root)
        markup = resolve(site, "{{crop:shot|A “quoted” card}}", "en", "t", crops)
        assert 'width="300" height="100"' in markup and 'alt="A “quoted” card"' in markup and "&amp;amp;" not in resolve(site, "{{crop:shot|A &amp; B}}", "en", "t", crops) and "shot-en-dark-600.avif 600w" in markup, markup
        assert 'loading="lazy"' in markup and 'loading=' not in resolve(site, "{{crop:shot|A|eager}}", "en", "t", crops)
        (root / "site" / "build").mkdir(parents=True)
        for name, text in (("build/old.1.css", ""), ("old/index.html", GENERATED_PAGE + "x -->"), ("google1.html", "verify")):
            (root / "site" / name).parent.mkdir(parents=True, exist_ok=True)
            (root / "site" / name).write_text(text, encoding="utf-8")
        assert [p.name for p in stray_files(root, {})] == ["old.1.css", "index.html"], "only generated files are stray"
        try:
            resolve(site, "{{crop:shot|x}}", "tr", "t", crops)
        except ValueError:
            pass
        else:
            raise AssertionError("a crop missing in a language must fail")
