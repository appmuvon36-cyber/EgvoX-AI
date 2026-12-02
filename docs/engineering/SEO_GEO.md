# SEO and GEO (English + Bahasa Indonesia)

Status: implemented 2026-12-02. Scope: public marketing, marketplace catalog and published detail pages only.

## URL and language model
- English lives at the root, Indonesian under `/id` (ADR-0003). Middleware rewrites `/id/*` and sets the internal
  `x-egvox-locale` request header so the root layout renders `<html lang="en|id">` on the server.
- Every indexable page calls `pageMetadata()` (`lib/seo.ts`): self-referencing canonical, `hreflang` alternates
  `en`, `id` and `x-default` (→ English), localized Open Graph (`en_US` / `id_ID` + alternate locale), Twitter card,
  robots with `max-image-preview:large`, and the default social image `/opengraph-image` (static brand card).
- The root layout no longer declares a canonical. Its default robots is `noindex, follow`, so any page that does not
  opt in (auth, workspace, consoles, checkout, alias routes) can never inherit the home canonical or be indexed.
- Filtered catalog URLs (`?q=`, `?country=`, `?activity=`) canonicalize to the unfiltered catalog.

## Indexable pages
| Page | Source of title/description | JSON-LD |
|---|---|---|
| `/` | published CMS `landing_section/public-introduction` or static copy | Organization + WebSite (SearchAction) — site-wide |
| `/marketplace`, `/marketplace/services`, `/marketplace/projects`, `/enterprise/partnership`, `/resources`, `/status` | static EN/ID copy | site-wide |
| `/categories/{taxonomy-slug}` | approved activity taxonomy (`GET /global/activity-taxonomy`) | CollectionPage + BreadcrumbList |
| `/services/{slug}` (canonical; `/marketplace/services/{slug}` points to it) | `GET /public/services/{slug}` | Service (no price/offer) + BreadcrumbList |
| `/marketplace/projects/{slug}` (canonical; `/projects/{slug}` points to it) | `GET /public/projects/{slug}` | CreativeWork + BreadcrumbList |
| `/freelancers/{handle}` | `GET /public/freelancers/{handle}` | ProfilePage/Person + BreadcrumbList |
| `/resources/{slug}` | published CMS resource | Article + BreadcrumbList |

Missing or unpublished records return `noindex` metadata. JSON-LD never contains price, rate, rating, review or
availability claims (AGENTS.md §2, §4). Legacy category slugs (`automotive`, `retail`, …) redirect 308 to the taxonomy
slug; inactive sensitive domains (e.g. `healthcare`) render an honest empty catalog with `noindex`.

## Sitemap, robots, llms.txt
- `sitemap.xml`: static public pages, active taxonomy categories, published services, freelancer profiles that have a
  published service, published vendor projects and resources — each in EN and ID with `en`/`id`/`x-default` alternates.
- `robots.txt`: private/auth/transactional routes are disallowed in both locales (`/x` and `/id/x`). Search and AI
  answer-engine crawlers (GPTBot, OAI-SearchBot, ChatGPT-User, ClaudeBot, Claude-User, Claude-SearchBot, PerplexityBot,
  Perplexity-User, Google-Extended, Applebot-Extended, Bingbot, CCBot) are explicitly allowed on public pages.
- `/llms.txt`: plain-language EN/ID description of the platform, its invariants and links to public catalog,
  enterprise and live category pages (GEO).

## Performance
- Static public assets (`/assets`, `/images`, icons) get `Cache-Control: public, max-age=604800, stale-while-revalidate=86400`.
- `next/image` serves AVIF/WebP; responses are compressed; server-side API reads used for metadata are cached
  (`revalidate` 300 s, taxonomy 3600 s, sitemap lists 900 s).

## Verification (2026-12-02, local production build)
`next build` OK; curl checks on 10 routes confirmed `lang`, canonical, hreflang (en/id/x-default), robots and JSON-LD;
`/login` is `noindex`; legacy category redirect 308; `/opengraph-image` 200 image/png; `robots.txt`, `sitemap.xml`
(80 URLs on the local e2e dataset) and `llms.txt` render; Playwright on 8 pages reported 0 page errors.

## Owner follow-ups (not code)
- Submit `https://egvox.com/sitemap.xml` in Google Search Console and Bing Webmaster Tools (domain verification by
  DNS TXT in Cloudflare) and request indexing of `/` and `/id`.
- Search ranking depends on real published listings, content and backlinks; no ranking outcome is claimed here.
