# Website

The public site is static HTML and CSS in `site/`, with no build step on the server, plus one first-party script,
`site/main.js`, that drives the scroll scenes and demos. Every page is complete without it, and with reduced motion
every scene shows its finished state. English lives at `/`, Turkish at `/tr/`.

The pages are **generated and committed**: their sources are in `site-src/`, which is not served.

| Path | Purpose |
| --- | --- |
| `site-src/site.json` | The registry: every page's id and URL per language, which source renders it, the navigation order, and the shared chrome text (navigation, footer) per language. A page without a `source` in a language is planned: the navigation and footer leave it out and nothing links to it |
| `site-src/pages/<language>/<id>.html` | The body of each page (what goes inside `<main>`). It starts with a `<!--page {json} -->` block holding the page's own `title`, `description`, `ribbon` links and release `markers`. Directives: `{{url:PAGE}}`, `{{download}}` (the Download page once published), `{{dmg}}` (the disk image itself), `{{repository}}` and `<!--if:PAGE-->…<!--else:PAGE-->…<!--/if:PAGE-->` (the first part only when that page is published) |
| `site-src/styles/NN-<name>.css` | The stylesheet sources: `00-foundation.css` (colour tokens for light and dark, type, layout, chrome and the shared components), then `NN-<page id>.css` per page. The foundation becomes `site/style.css`, loaded by every page and cached across them; a page's own file becomes `site/styles/<page id>.css`, loaded by that page only |
| `site-src/scripts/NN-<name>.js` | The script sources: `00-core.js` (helpers and the shared modules: scenes, flip, reveal, counts, live readings, galleries, ribbon, filters, disclosures), one file per page that needs its own module, and `99-start.js`; concatenated into one function in `site/main.js` |
| `site-src/crops/*.tsv` | The crops of app renders the pages show, one file per page (see [Images](#images)) |
| `scripts/site/pages.py` | Renders a page (head, global navigation, the page's ribbon, its body, the footer), the stylesheet, the script and `sitemap.xml` |
| `site/style.css`, `site/styles/`, `site/main.js` | Generated: the shared stylesheet, each page's own stylesheet, and the one script of every page |
| `site/_headers` | Security and cache headers served by Cloudflare Pages. The Content-Security-Policy allows the site's own script and stylesheet and nothing inline |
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

To add a page: give it a `source` in `site.json`, write `site-src/pages/<language>/<id>.html` (with its front-matter
block), its styles in `site-src/styles/NN-<id>.css` (classes prefixed with the page's own short prefix; anything two pages share belongs in the foundation) and, only if
the shared modules cannot do it, a module in `site-src/scripts/NN-<id>.js` that registers itself with
`modules.push([name, setup])`; then run the script. The navigation, footers, chapter links and sitemap pick it up;
`scripts/check/site-seo.py` takes the list of indexable pages from the same registry.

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
  numbers the Turkish way (21,4 GB, %52); `main.js` formats numbers by the page's `lang`.
- Colour: both schemes are first class. The site follows `prefers-color-scheme`; use only the tokens in
  `00-foundation.css` (`--bg`, `--surface`, `--fg`, `--line`, `--art-*`, `--win-*`, …), `.alt` for a section on the
  second background, and `<picture>` with a `(prefers-color-scheme: dark)` source for app crops. Check contrast in both.
- Motion: scenes animate only `transform` and `opacity`, driven by one `--p` (0..1) that `main.js` writes; the CSS maps it. Styles never go inline (the CSP forbids it), and every scene must read correctly at `--p: 1`, which is what visitors without JavaScript or with reduced motion get.
- `scripts/check/site.sh` (part of `make verify`) fails when a generated part is stale, a page breaks the Content-Security-Policy (inline styles, scripts or event handlers, `data:` URLs), a page's download link stops matching the release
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
