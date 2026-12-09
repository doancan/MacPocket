# Website

The public site is plain static HTML and CSS in `site/`, with no build step on the server and no
JavaScript. English lives at `/`, Turkish at `/tr/`.

| Path | Purpose |
| --- | --- |
| `site/index.html`, `site/tr/index.html` | The two language versions of the landing page |
| `site/style.css` | Shared styles, light and dark |
| `site/_headers` | Security and cache headers served by Cloudflare Pages. The Content-Security-Policy allows no inline styles or scripts |
| `site/_redirects` | Redirects for retired URLs. `/assets/overview.png` (an early screenshot that showed a real computer name and address) leads to the current image |
| `site/changelog/index.html`, `site/tr/changelog/index.html` | **Generated** from `CHANGELOG.md` and `CHANGELOG.tr.md` (see below) |
| `site/sitemap.xml`, `site/robots.txt` | Search engine entry points. The changelog's `lastmod` is generated |
| `site/404.html` | Not-found page (`noindex`) |
| `site/assets/` | **Not committed.** Copied from `docs/assets` at build time so each image has one source |

## What is generated

`scripts/site/build-changelog.py` (`make site-changelog`) turns `CHANGELOG.md` and `CHANGELOG.tr.md` into everything on
the site that depends on the current release, and the generated files are committed:

- both changelog pages;
- on both landing pages, between `<!--release:NAME-->` and `<!--/release:NAME-->` markers: the version, the release date
  (written out in the page's language), the minimum macOS version from `Resources/Info.plist`, the "What's new"
  highlights (the first entry of up to four areas from the release's Features and Improved sections) and the
  schema.org `SoftwareApplication` data. The structured data is generated as a whole `<script>` element: an HTML comment inside JSON
  would become part of its text;
- the `lastmod` of the changelog in `sitemap.xml`. A marker wraps a whole element (`<!--release:lastmod--><lastmod>…</lastmod><!--/release:lastmod-->`);
  it never sits inside one, because the comment would become part of the element's text.

Only released versions appear. `## Unreleased` never reaches the site, so the site can be updated and deployed without
cutting a release; the next release only changes what the markers show. Never type a version number into the
landing pages by hand: write a marker and let the script fill it. `scripts/release/prepare.sh` runs the same script, so
a release commit updates the site too.

## Images

The pictures of the app come from `SiteScreenshotTests`, which draws the window (the sidebar from the app's own section
list, with the page selected, beside the Overview or Tools page) off screen from **made-up readings** (a neutral
computer name, a documentation-style address, round numbers). A screenshot of a real Mac shows its owner's name and
network, so do not take one for the site. The English page uses the English images and the Turkish page the Turkish
ones: `overview-<language>-<light|dark>.png` and `tools-<language>-<light|dark>.png` in `docs/assets/`. Regenerate
all eight with

```sh
scripts/site/render-images.sh
```

The script runs the test once per language, with the process language and locale set so that the text, numbers and
units follow it, and scales the images to 2000 px wide. The test runner has no app bundle, so the test swaps
`Bundle.main` for a throwaway bundle holding `Resources/<language>.lproj`. `site/_redirects` keeps the earlier image
names working.

## Preview locally

```sh
make site   # http://localhost:8000
```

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

## Editing

- Keep both languages in step: a change to a section in one file belongs in the other.
- `scripts/check/site.sh` (part of `make verify`) fails when a generated part is stale, the download link stops matching the release
  workflow's asset name, or a search-engine essential breaks: `scripts/check/site-seo.py` checks title and description
  length, one `<h1>`, canonical and `hreflang` links, social tags, that every image and local link resolves, that the
  structured data parses, and that the sitemap lists every page.
- The download button points at `releases/latest/download/MacPocket-macOS-arm64.dmg`, a version-less copy of the disk
  image that the release workflow attaches to every release, so the link always downloads the newest build.
- The Sparkle update feed stays on GitHub Releases (`SUFeedURL` in `Resources/Info.plist`);
  moving it to the domain would orphan installed copies.
