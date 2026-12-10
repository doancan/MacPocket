# Website

The public site is static HTML and CSS in `site/`, with no build step on the server, plus first-party scripts that
drive the Features menu, the scroll scenes and the demos. Every page is complete without them, and with reduced motion
every scene shows its finished state. English lives at `/`, Turkish at `/tr/`.

The site looks like a precise Mac utility: the app's greys (`PocketPlatform.swift`) in a measured surface ramp in light
and dark, a flat toolbar, menus of one translucent material, the brand blue as the only colour of the shared
chrome, and each feature page in the app's colour for that page, with the app's icon tile in its header. The pages follow the app's sidebar: **Your Mac** (System Monitor, Benchmark, Power, Stats
Bar), **Maintenance** (Disk Manager, Disk Cleaner, Space Map, Applications, Tools and its four group pages,
Developer) and **Connection** (Network, SSH Manager), plus Home, Privacy & Trust, Download and the changelog.

The pages are **generated and committed**: their sources are in `site-src/`, which is not served.

| Path | Purpose |
| --- | --- |
| `site-src/site.json` | The registry: every page's id, URL per language and source; its name (`label`), colour (`tint`, the app's page colour) and one line (`blurb`); `parent` for a Tools group page; `bar_label` for a shorter name in the bar; the sidebar `groups` the feature pages sit in, in the app's order; and the shared chrome text per language. A page without a `source` in a language is planned: menus and footers leave it out and nothing links to it |
| `site-src/pages/<language>/<id>.html` | The body of each page (what goes inside `<main>`, after the page header). It starts with a `<!--page {json} -->` block: `title`, `description`, `headline` and `intro` (the page header) and release `markers`. Directives: `{{url:PAGE}}`, `{{download}}` (the Download page once published), `{{dmg}}` (the disk image itself), `{{repository}}`, `{{crop:NAME\|ALT}}` (see [Images](#images)) and `<!--if:PAGE-->…<!--else:PAGE-->…<!--/if:PAGE-->` (the first part only when that page is published) |
| `site-src/styles/NN-<name>.css` | The stylesheet sources: `00-foundation.css` (colour tokens for light and dark, type, layout, the chrome and the shared components), then `NN-<page id>.css` per page, loaded by that page only. The page colours (`.t-<page>`: `--tint` for fills, `--tint-ink` for text) are generated from `site.json` into the shared stylesheet; `--tint-ink` is the page colour moved in lightness until it reads as text (AA) on every surface of its scheme |
| `site-src/scripts/NN-<name>.js` | The script sources: `00-core.js` (helpers and the shared modules: Features menu, the Language and Appearance menus, the scheme choice, scenes, flip, reveal, counts, play-once drawings, filters, disclosures), `00-boot.js` (the one script in `<head>`, described under the chrome below), then `NN-<page id>.js` for a page that needs its own module. A page script runs after the core (both are deferred) and registers with `window.MacPocket.register(name, setup)` |
| `site-src/icons.svg` | The glyphs of the page icon tiles and the chrome, drawn for the site after the app's SF Symbols. A page id is its icon's name; each page carries only the symbols it uses |
| `site-src/crops/*.tsv` | The crops of app renders the pages show, one file per page (see [Images](#images)) |
| `scripts/site/pages.py` | Renders a page (head, the bar with its Features menu, the page header, the body, the "Next in {group}" card, the footer), the styles, the scripts and `sitemap.xml` |
| `site/build/` | Generated: the shared stylesheet, each page's stylesheet and script, the core script and the boot script, each named by a hash of its content (`style.<hash>.css`) so it can be cached for good. The build deletes names it no longer writes there (and generated pages that left the registry; HTML it did not generate is left alone), and `--check` fails on any such leftover |
| `site/_headers` | Security and cache headers served by Cloudflare Pages: `/build/*` is cached for a year as `immutable`. The Content-Security-Policy allows the site's own scripts and stylesheets and nothing inline |
| `site/_redirects` | Redirects for retired URLs. `/assets/overview.png` (an early screenshot that showed a real computer name and address) leads to the current image |
| `site/robots.txt` | Names the sitemap |
| `site/assets/` | **Not committed.** Copied from `docs/assets` at build time so each image has one source |

## What is generated

`scripts/site/build-changelog.py` (`make site-changelog`) writes every page listed in `site-src/site.json`, the
changelog pages (from `CHANGELOG.md` and `CHANGELOG.tr.md`) and `sitemap.xml`, and fills what depends on the current
release between `<!--release:NAME-->` and `<!--/release:NAME-->` markers:

- the version, the release date (written out in the page's language) and the minimum macOS version from
  `Resources/Info.plist`;
- on the home pages, the "What's new" highlights (the first entry of up to four areas from the release's Features and
  Improved sections) and the schema.org `SoftwareApplication` data (with the `WebSite` site name on the English page,
  which is the root). The structured data is generated as a whole `<script>` element: an HTML comment inside JSON
  would become part of its text;
- the `lastmod` of the changelogs in `sitemap.xml`. A marker wraps a whole element (`<!--release:lastmod--><lastmod>…</lastmod><!--/release:lastmod-->`);
  it never sits inside one, because the comment would become part of the element's text.

Never edit a generated page in `site/`: change its source and run the script. `--check` (part of `scripts/check/site.sh`)
fails when a committed page differs from what the sources produce. Only released versions appear. `## Unreleased`
never reaches the site, so the site can be updated and deployed without cutting a release. `scripts/release/prepare.sh`
runs the same script, so a release commit updates the site too.

To add a page: give it an entry in `site.json` (paths, `label`, `tint`, `blurb`, a place in `groups`) and a `source`,
an icon in `icons.svg` named after its id, `site-src/pages/<language>/<id>.html` (with its front-matter block), its
styles in `site-src/styles/NN-<id>.css` (classes prefixed with the page's own short prefix; anything two pages share
belongs in the foundation) and, only if the shared modules cannot do it, `site-src/scripts/NN-<id>.js`; then run the
script. The Features menu, the Next cards, the footer and the sitemap pick it up; `scripts/check/site-seo.py` takes
the list of indexable pages from the same registry.

How the chrome behaves:

- **Bar.** The only navigation bar; no page has a second one (in-page anchors still work as links). Drawn as a Mac
  window's toolbar: a translucent strip (the material is the bar's `::before`, so the menus inside it can blur what is
  under them and the phone sheet is not cut to the bar's height). It opens with the MacPocket mark on the page's
  left edge: the app icon at 22 px and the name, a signature rather than a button, linking to Home in the page's
  language (`aria-label` "MacPocket home" / "MacPocket ana sayfa"). Then flat toolbar buttons, all 32 px tall (44 on
  touch screens) with one 16 px glyph size: nothing at rest, a grey fill under the pointer and when pressed or open,
  and where you are (and Features on a feature page) a flat brand-blue tint with blue text and a heavier weight, so the
  state is not colour alone. In order: Home (`i-home`, a house), *Features* ▾ (`i-grid`), Privacy and Changelog;
  then the GitHub mark, the Language menu (a globe) and the Appearance menu (a sun or a moon, after the scheme in
  use, chosen by the stylesheet so it is right before any script). No Download in the bar: it is the hero's button,
  the footer's, the sheet's and /download/. Sticky, 52 px. Under 820 px the Home button gives way (the mark leads
  home); phones keep the mark and the menu button, and the sheet (titled Menu) carries the links, GitHub, the
  language, the appearance and Download.
- **Language and Appearance menus.** Each opens under its button as a Mac menu: a title, then rows with a check on the
  current choice; the row under the pointer or the keyboard takes the brand blue. Language lists English and Türkçe
  (links to this page in each language, `aria-current` on the one shown); Appearance offers Light, Dark and System
  (`menuitemradio`; System, the default, stores nothing). Enter, Space or ArrowDown on a button opens its menu on the
  checked row, ArrowUp on the last; arrow keys, Home and End move; Escape closes and returns focus to the button; Tab
  moves on and closes it, as does a click outside or a choice. Only one menu or panel is open at a time. Without
  JavaScript the globe is a link to this page in the other language and the Appearance button is not shown.
- **Boot script** (`00-boot.js`, the only script without `defer`, placed after the `theme-color` and `hreflang` links
  it reads). Before the first paint it marks `<html>` as scripted, applies a stored colour scheme
  (`<html data-theme>`, both `theme-color` metas; choosing System puts each meta's own colour back), preloads a first-screen app render in the scheme in use, and, on a first visit, sends the visitor to the same page in their
  language: Turkish when any of `navigator.languages` starts with `tr`, else English, by `location.replace` to the
  `hreflang` alternate's path. It does not redirect when a language was chosen with a switch (any `a[data-lang]`
  link stores it in `localStorage` as `macpocket.lang`; the redirect then never happens again), when the visit comes
  from this site, for a crawler's or a headless browser's user agent (Google's test tools included), when the page
  has no alternate, without JavaScript, or where storage is blocked (a choice could not be kept there).
- **Colour scheme.** The site follows the system until the visitor picks Light or Dark (stored as `macpocket.theme`;
  System removes it; the Appearance menu is hidden without JavaScript). Sources write colour-scheme rules only as whole
  `@media (prefers-color-scheme: dark|light) { selector { … } }` blocks of flat rules; the build writes each block
  twice, for the system scheme unless a choice overrides it and for the matching choice (`themed()` in `pages.py`),
  and fails on any other use of the query, in styles or page sources.
- **Features menu.** A card under the bar with the three sidebar groups, each page as the app's sidebar row (tile,
  name, one line), Tools' group pages indented under Tools; on phones a sheet over the screen that also holds the
  bar's links, with Download pinned. Without JavaScript the button is a link to the same list on the home page
  (`#features`). With it, the panel opens in place as a modal dialog (the rest of the page is inert), keeps keyboard
  focus inside (Tab wraps, arrow keys move between rows), and Escape, the close button or a click outside close it
  and return focus to the button. The panel and the bar's menus share one material (translucent with a blur, solid
  with reduced transparency) and grow from their button (transform and opacity as a class, so a reversal half-way
  turns back from where it is; they leave faster than they arrive; a short fade with reduced motion). On phones each
  sidebar group is an inset list on a card. Pinned scenes start below the bar (`--chrome-h`); a scene right under
  the page header starts at the top of its stage rather than in its middle, and the header then drops its bottom
  space, so the first content sits about 80 px under the intro, as it does under a header followed by a section.
- **Page header and Next card.** From `headline` and `intro`: the page's icon tile, its name in the page colour, the
  headline and one sentence, centred on the same axis as Home's hero and starting 40 px under the bar (28 on phones).
  Home and the Tools hub, whose first section is a pinned scene, write their own on the same grid.
- **Home hero.** One centred column: the app icon (112 px, 72 on phones), the headline, one sentence, Download with
  "Version x.y.z" under it, then a strip of six Stats Bar readings drawn as the app's menu bar items draw them
  (`MenuBarConfiguration.swift`, `AIUsageMenuBarImage`): CPU, RAM, DISK free, the weather glyph with the temperature,
  Keep Awake's cup with the time left, and AI quotas as each provider's mark followed by the quota left (`62%`, the
  app's default "remaining" mode), accounts parted by a dot; sample values only, no account names. On scroll the
  copy rides up and fades as the drawn Mac rises, and each reading flies to its own slot in the drawn menu bar (phones
  keep four: the disk and AI items are left out). Each feature page ends with the next page in the app's order.

## Images

The pictures of the app come from `SiteScreenshotTests`, which draws the window (the sidebar from the app's own section
list, with the page selected, beside the Overview or Tools page) off screen from **made-up readings** (a neutral
computer name, a documentation-style address, round numbers). A screenshot of a real Mac shows its owner's name and
network, so do not take one for the site. The English page uses the English images and the Turkish page the Turkish
ones: `overview-<language>-<light|dark>.png` and `tools-<language>-<light|dark>.png` in `docs/assets/`. Each also has
AVIF copies at 800, 1200, 1600 and 2000 px (`<name>-<width>.avif`) that the pages offer through `srcset`; the PNG is the
fallback and the social preview. Regenerate all of them with

```sh
scripts/site/render-images.sh
```

The pages also show **crops** of the feature renders (`SiteFeatureScreenshotTests`, drawn at 3x into
`.tmp/site-redesign/shots/`), never the whole window. Each page has a file `site-src/crops/<page>.tsv`; a row is a
name, a render, a rectangle in render pixels and the width the page shows it at. `{lang}` (en, tr) and `{theme}`
(light, dark) in the name and render expand to every combination, so one row yields all four variants.
`scripts/site/crop-images.sh [<renders dir>]` writes `docs/assets/<name>-<width>.avif` at that width and twice it
(even heights) plus `<name>.png` at 1x. If the render scale changes, adjust the rectangles; each tsv states its scale.
A page shows a crop with `{{crop:<name>|<alt text>}}` (the name without `-{lang}-{theme}`): the generator writes the
markup and the image's width and height read from the cut file, and fails when a variant is missing. The markup is
one lazy `<picture data-scheme="light|dark">` per scheme; the stylesheet hides the other scheme's, and a hidden lazy
image is never fetched, so a page downloads one scheme's files whichever way the scheme was set.
`{{crop:<name>|<alt text>|eager}}` is for a crop in the first screen: the head carries its two srcsets
(`<meta name="macpocket-preload">`) and the boot script preloads the one for the scheme in use, which brings its
fetch back to the first screen (about 40 ms behind a plain eager image on a slow line, without a second download). On phones a crop keeps the app's text size and scrolls sideways inside itself.

The script runs the test once per language, with the process language and locale set so that the text, numbers and
units follow it, and scales the images to 2000 px wide. The test runner has no app bundle, so the test swaps
`Bundle.main` for a throwaway bundle holding `Resources/<language>.lproj`. `site/_redirects` keeps the earlier image
names working.

## Preview locally

```sh
make site   # regenerates the pages, copies the images, http://localhost:8000
```

`python3 -m http.server` does not send `_headers`; check a change to scripts or styles once with the real
Content-Security-Policy as well.

## Deployment

The site is deployed by Cloudflare Pages through its GitHub integration, so there is no
workflow or secret in this repository. Every push to `main` publishes; pull requests
get a preview URL. A change to the site therefore reaches visitors when its pull request is merged, with no release.

Pages project settings:

| Setting | Value |
| --- | --- |
| Production branch | `main` |
| Build command | `cp -R docs/assets site/assets` |
| Build output directory | `site` |
| Root directory | `/` |

The site is served at <https://macpocket.app>. The custom domain is attached under the project's
*Custom domains*; Cloudflare creates the DNS record because the domain's DNS is already on Cloudflare.
The canonical URLs, `hreflang` links and `sitemap.xml` use that domain, so change them together if it ever moves.

## Search

What the site does for Google Search, following [Google Search Central](https://developers.google.com/search/docs):

- **One indexed address.** Every page names its own `https://macpocket.app/…` URL as canonical. Cloudflare also serves
  the site on `macpocket.pages.dev` and every preview's `pages.dev` address; `_headers` sends `X-Robots-Tag: noindex`
  there and nowhere else. Cloudflare redirects `http://` and `/index.html` to the canonical URL by itself.
- **Languages.** A page published in both languages lists itself, its translation and `x-default` (the English page) as
  `hreflang` links (a page not yet translated lists none), and
  `sitemap.xml` repeats the same pairs; the check keeps the two in step.
- **Sitemap.** Only the changelogs carry `lastmod`, the date of the latest release, because that is when they change.
  The landing pages have none: their content changes with site work too, and Google ignores a `lastmod` it cannot
  trust. `priority` and `changefreq` are left out because Google ignores them.
- **Structured data.** Both home pages describe the app as a `SoftwareApplication` (name, category, system, free
  offer, version, screenshot of their language). Google shows a software rich result only with a rating or a review;
  the app has neither, and none is ever made up, so the data serves understanding, not a rich result. The English page
  is the domain root, so it alone carries the `WebSite` name Google uses for the site name; Google ignores one on
  `/tr/`. There is no FAQ markup: Google no longer shows FAQ rich results.
- **Favicon.** Google takes it from the home page's `rel="icon"` link; it must be square, and Google recommends more
  than 48 px a side (`logo-96.png` is 96 px).
- **Not found.** Cloudflare Pages answers an unknown URL with `404.html` and status 404, which keeps it out of the index;
  the page also says `noindex`.

## Editing

- Keep both languages in step: a change to a section in one language's source belongs in the other. The Turkish pages
  keep the English pages' structure, classes and anchors, take every app label from `Resources/tr.lproj`, and write
  numbers the Turkish way (21,4 GB, %52); the scripts format numbers by the page's `lang`. Turkish copy addresses the reader as *sen*, as the app does, and calls System Data *Sistem Verisi*.
- Surfaces: page, second sections (`.alt`), cards and raised parts form a ramp in which a card stands off what it sits
  on by at least 1.12:1 in luminance in light and 1.15:1 in dark, with a 9 % hairline and, in light, a soft shadow.
  Light is neutral white and grey with no blue cast: a white page with `#F0F0F2` cards, second sections `#F1F1F3`
  with white cards, raised parts `#F8F8FA`. Dark is a soft mid-dark grey, not charcoal: page `#202126`, second sections
  `#26272D`, cards `#303138`, raised parts `#393A42`. The drawn app keeps the app's own colours. `LIGHT_SURFACE` and
  `DARK_SURFACE` in `pages.py` (what page colours are made readable against) and the `theme-color` canvases follow
  these tokens; change them together.
- Colour: both schemes are first class, set by the system or the bar's Appearance menu. Use only the tokens in
  `00-foundation.css` (`--bg`, `--surface`, `--fg`, `--line`, `--art-*`, `--win-*`, …), `.alt` for a section on the
  second background, `{{crop:…}}` for app renders, and whole colour-scheme blocks for anything else (see the chrome).
  Check contrast in both.
- Motion: scenes animate only `transform` and `opacity`, driven by one `--p` (0..1) that the core script writes; the CSS maps it. Styles never go inline (the CSP forbids it), and every scene must read correctly at `--p: 1`, which is what visitors without JavaScript or with reduced motion get. A scene pins only in a window at least 735 px wide and 720 px tall. Nothing loops and nothing needs a pause button (WCAG 2.2.2): a small drawing (`[data-play-once]` around `[data-play]` items) plays once, in under five seconds, when it comes into view and rests on its last frame, which is also its unanimated state, so without JavaScript or with reduced motion it simply shows its answer; hovering or focusing it plays it again. Home's hero is one centred column: the app's icon (112 px, 72 on phones), the headline, the sentence, Download with the version under it (from the changelog, no date), then six Stats Bar modules as the app draws them (CPU, RAM, Disk free, Weather, Keep Awake, AI Quotas; `MenuBarConfiguration.swift`, `AIUsageService.menuBarReading`) on a strip under the copy, each of which flies into its own slot in the drawn menu bar (phones show CPU, RAM, Weather and Keep Awake there); the weather symbol draws itself once on arrival. Behind the drawn screen is a still blue desktop; its scroll assembly starts right under the copy and ends well before the pin does, so no scroll position shows an empty screen.
- `scripts/check/site.sh` (part of `make verify`) fails when a generated part is stale or left over, a page uses a class
  that only another page's stylesheet styles (`scripts/check/site-classes.py`), a page breaks the Content-Security-Policy (inline styles, scripts or event handlers, `data:` URLs), a page's download link stops matching the release
  workflow's asset name, or a search-engine essential breaks: `scripts/check/site-seo.py` checks title and description
  length, one `<h1>`, canonical and `hreflang` links, that no indexable page carries `noindex`, social tags (the
  `og:image` size against the file), that every image and local link resolves, the structured data (see
  [Search](#search)), the home page favicon, that the sitemap lists every page with the same `hreflang` links as the
  pages, and that `_headers` keeps the `pages.dev` copies, and only them, out of search.
- The download buttons lead to the Download page (`{{download}}`), which links
  `releases/latest/download/MacPocket-macOS-arm64.dmg` (`{{dmg}}`, the `download` value in `site.json`): a version-less
  copy of the disk image that the release workflow attaches to every release, so the link always downloads the newest
  build. `scripts/check/site.sh` fails when that value or any disk image a page links is not exactly that file.
- The Sparkle update feed stays on GitHub Releases (`SUFeedURL` in `Resources/Info.plist`);
  moving it to the domain would orphan installed copies.
