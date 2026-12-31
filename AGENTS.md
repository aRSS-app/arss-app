# aRSS: notes for coding agents

aRSS is a self-hosted RSS reader with a social-media-style timeline. It is one small Node server, a SQLite file and one HTML page. There are no accounts, no build step and no native dependencies. Keep it that way: don't add a framework, bundler or database server without asking.

User-facing docs live in [README.md](README.md) (features, setup) and [APP.md](APP.md) (running it as a service, MCP setup). This file explains how the code fits together.

## Commands

| Command | What it does |
| --- | --- |
| `npm start` | Web UI, JSON API and scheduler at http://127.0.0.1:3333 |
| `npm test` | `node --test` (tests in `test/`, using in-memory SQLite and a local HTTP server; no network) |
| `npm run seed` | Adds the example feeds in `seed/feeds.json` (safe to re-run) |
| `npm run mcp` | MCP server over stdio |
| `npm run service -- install\|restart\|status\|logs\|uninstall` | Runs the server as a macOS LaunchAgent (`scripts/service.sh`, see APP.md) |
| `npm run site` / `npm run deploy:site` | Landing page only (see "Landing page" below) |

Node 22.13+ is required because the app uses the built-in `node:sqlite`.

## Configuration

All set with environment variables; there is no config file.

| Variable | Default | Notes |
| --- | --- | --- |
| `PORT` | `3333` | |
| `HOST` | `127.0.0.1` | The web UI and `/api` have **no auth**. Only bind wider on a trusted network |
| `ARSS_DB` | `data/arss.db` | SQLite path. `data/` is gitignored |
| `ARSS_TOKEN` | unset | Bearer token for `/mcp`. Bound beyond localhost with no token, `/mcp` is switched off |

`.claude/launch.json` has three preview configs:
- `arss`: the real app on port 3333, using `data/arss.db`. This is the owner's real reading data. On the owner's Mac it normally runs under launchd (`app.arss`), so this config will fail with the port in use: don't start it, and after changing `src/` run `npm run service -- restart` instead.
- `arss-demo`: port 3344, using `data/demo.db`. **Use this one for testing and browser checks**, so you don't change real likes, read state or follows.
- `site`: the static landing page on port 4810.

## Layout

```
src/server.js     Express app: static UI, /api routes, once-a-minute scheduler, mounts /mcp
src/page.js       Serves index.html with its version (a hash of the file) stamped into a meta tag
src/version.js    The release number, from package.json
src/db.js         Opens SQLite, creates and migrates the schema, query helpers
src/fetcher.js    Fetching and parsing feeds, feed discovery from a site URL, favicons, images
src/friends.js    Find my friends: parse a Threads following export, look up each bio, find feeds
src/mcp-tools.js  MCP tool definitions (list_feeds, get_items, get_item, mark_read)
src/mcp.js        MCP over stdio
src/mcp-http.js   MCP over Streamable HTTP at /mcp (stateless, bearer token)
src/seed.js       Loads seed/feeds.json
scripts/service.sh  Installs/controls the launchd LaunchAgent (app.arss)
public/index.html The whole UI: one file with inline CSS and vanilla JS
public/sw.js      Service worker: caches the app shell for the home-screen app (never /api)
public/manifest.webmanifest, public/icons/  Web app manifest and icons (from brand/arss-icon-square.svg)
site/             Landing page for arss.app (separate from the app), with video/ and releases.json
scripts/release-notes.js  Renders site/releases.json into site/index.html and site/releases.xml
.github/workflows/release-notes.yml  Adds a release note, raises the version, publishes a GitHub release and deploys the site when a PR is merged
player/           aRSS player, a separate native iPhone app (Swift, Xcode; see player/README.md)
brand/            Logo sources
test/             node:test tests
```

## Data model (`src/db.js`)

- `feeds`: one row per subscription. `interval_minutes` is how often it's fetched. `last_error` holds the last fetch failure. `kind` is NULL for a blog or site and `'social'` for someone's Mastodon or Bluesky posts, which go on the Social timeline instead of Home.
- `items`: posts, unique on `(feed_id, guid)`. `read` is 0/1. Deleting a feed (unfollowing) **cascades and deletes its items**.
- `likes`: liked posts. Each row is a **copy** of the post and its feed (title, link, summary, image, feed name/icon…), so likes survive unfollowing. `item_id` links back to the live item and becomes NULL when the item is deleted (`ON DELETE SET NULL`).

Migrations: `openDb()` runs `CREATE TABLE IF NOT EXISTS` and adds missing columns with the `addColumn` helper. Every change must be additive and safe to run against an existing database on every start. There is no migration framework, so don't introduce one.

The web server and the stdio MCP process can open the same file at once (WAL mode, busy timeout).

## API (`src/server.js`)

JSON under `/api`. Errors come back as `{ error }` with status 400 (or 404).

- Feeds: `GET /feeds`, `POST /feeds {url, interval}` (`url` may be a site address; the feed is discovered from its `<link rel="alternate">`), `PATCH /feeds/:id {interval?, title?}`, `DELETE /feeds/:id`, `POST /feeds/:id/refresh`, `POST /feeds/:id/read-all`, `POST /refresh` (every feed)
- Items: `GET /items?feed=&kind=blog|social&unread=1&q=&after=&before=<ts>,<id>&limit=&offset=` (`before` pages from the last post shown), `GET /latest` (highest item id, used to detect new posts), `POST /items/:id/read {read?}`, `POST /items/read {ids, read?}` (batch)
- Find my friends: `POST /friends/parse {text}` (a Threads following export or pasted usernames → `{usernames}`), `GET /friends/:user` (one Threads person: bio, sites, blog feeds found, `status`, plus `mastodon`/`bluesky` accounts with the same username), `POST /friends/mastodon {handle} | {csv}` and `GET /friends/bluesky?handle=` (who you follow there → `{people}`, each with an `rss` feed of their posts)
- `POST /feeds` also takes `kind: 'social'` and `icon` (the person's avatar) for a Mastodon or Bluesky feed
- Likes: `PUT /items/:id/like`, `DELETE /items/:id/like`, `GET /likes?q=&limit=&offset=`, `DELETE /likes/:id` (by like id, which works even after the item is gone)

`interval` accepts `hourly`/`daily`/`weekly` or a whole number of minutes (minimum 5).

Lists are ordered newest first by `COALESCE(published_at, fetched_at)`, with Home, a feed's posts and Liked all using the same order.

## Scheduler and fetching (`src/fetcher.js`)

`server.js` calls `runDue()` once a minute, which fetches each feed whose `interval_minutes` has passed since `last_fetched_at`. Fetching only happens while the web server runs; the MCP process never fetches. `fetchFeed()` inserts with `INSERT OR IGNORE`, so re-fetching is harmless. It also fixes stray `&` in broken XML (`fixAmpersands`), picks a featured image (`extractImage`) and finds the site's favicon (`discoverIcon`).

## UI (`public/index.html`)

There is no framework or build step. It uses small template-string render functions (`post`, `profile`, `avatar`) and event delegation on containers.

- Hash routes: `#` Home, `#liked`, `#social`, `#following`, `#friends`, `#feed/<id>`. `route()` sets `view` (and `current` for a feed) and then calls `reload()`, which loads feeds before items because posts need the feed list.
- Sidebar: nav (Home with the unread count, Liked, Following with the feed count), then "Show read" and Refresh, with credits pinned to the bottom (arss.app and the `version` from `package.json`, which `page.js` stamps over `__APP_VERSION__`, linked to the GitHub releases). On narrow screens it's a full-height overlay that slides in from the left over a blurred page (`#scrim`). `#menu` is one fixed button above both, so the burger and the cross that closes it sit in the same spot; `showMenu()` also makes `main` inert. Tapping the page, Escape or choosing a link closes it.
- Header: the view's title and, on Home and feed pages, how many unread posts are left (`showLeft()`). It counts down as posts are marked read, subtracting marks still pending or in flight from the server's per-feed counts. It's a pill that shimmers when the count drops within the same view (not when you switch views, and not with reduced motion). It's also a button: tapping it flips the menu's Show read switch (`#showRead`, which holds the setting), and its eye icon is open while read posts are showing.
- Following: the follow form, then one `profile()` card per feed (frequency, Refresh, Mark read, Unfollow). A feed's own page shows a larger profile card above its posts.
- Posts: the heart button calls `toggleLike()`. On the Liked page, unliking removes the post from the list.
- Read state: a post is marked read when its end scrolls into the top half of the screen (nothing is marked until you scroll), when you tap it or open its link, or when you scroll to the end of the list. `setRead()` updates it in place (blue dot → double tick, which can be tapped to undo) and `flushRead()` sends batches, with `sendBeacon` when the page is hidden. Posts never disappear while you're looking; read ones drop out on the next load unless "Show read" (saved in localStorage) is on. Searches include read posts. Timelines page with `before`, not `offset`, because the unread-only list shrinks as you read.
- All caught up: `idle()` fills the empty Home or feed page with one of a few animated SVG scenes and a line from `QUIPS`, picked at random; tapping it picks another. It's drawn inline on purpose: no GIF service, API key or third-party request. To add a scene, add its lines to `QUIPS`, then its drawing and CSS under the same class name. Each needs to look right with reduced motion.
- A "new posts" pill polls every 60s and never moves the timeline by itself. Only Home and feed pages show the pill.
- Updates: every `/api` response carries an `X-aRSS-Version` header (the hash of `public/index.html` with the release number stamped in). If it differs from the page's own `<meta name="arss-version">`, an "update" pill appears and tapping it reloads. This matters on iOS, which resumes a suspended home-screen app without reloading it. Don't remove the `__ARSS_VERSION__` placeholder.
- Always escape user and feed content with `esc()`, and pass URLs through `safe()` (http/https only). Feed content is untrusted.
- Installable as a home-screen app (manifest, apple-touch-icon, safe-area padding). `sw.js` is network first, so UI changes show up without bumping anything; bump `CACHE` only if you change its `SHELL` list. Form fields are 16px on narrow screens so iOS doesn't zoom in when you tap them.
- Theming uses CSS variables on `:root`, with dark mode via `prefers-color-scheme`. Elements that use `display:grid/flex` still hide correctly thanks to the global `[hidden]` rule.

## Find my friends (`src/friends.js`)

An experiment to see whether the people you follow on Threads can be found as feeds. Threads has no API for who you follow and doesn't publish bio links (not via the fediverse, the public profile page or Instagram without a login), so it works only from public data:

- The following list comes from the user's own data export (or pasted usernames). `parseFollowing()` walks the JSON rather than trusting one layout, because Meta changes it.
- Each bio comes from mastodon.social's public account lookup (full bio, only for people sharing to the fediverse), else the `og:description` on `threads.com/@user` (shortened, any public profile). Use the honest aRSS user agent; don't impersonate crawlers.
- `bioSites()` picks out links, bare domains and email domains, skipping mail providers and big platforms, then `resolveFeedUrl()` looks for a feed.
- If the Threads bio leads to no feed, the same username is tried on mastodon.social (profile links, `rel="me"`-verified ones first, then the bio) and Bluesky (`<user>.bsky.social`'s description). It may be a different person, so each feed carries `via` and the page shows it.
- Bios are written by strangers, so `isPublicHost()` refuses private, loopback and link-local addresses before fetching. Redirects aren't re-checked yet.
- The page runs lookups four at a time and keeps results in memory only. Nothing is stored until you press Follow.

## Social timeline

Mastodon and Bluesky both publish anyone's public posts as RSS (`https://<server>/@user.rss`, `https://bsky.app/profile/<did>/rss`; the DID survives handle changes), so following someone there is just a feed with `kind = 'social'`. Threads has no feeds, not even through the fediverse.

- Home asks for `kind=blog`, Social for `kind=social`. Social has no read tracking (`tracked()` is false): no dots, no unread counts, nothing to mark read. Home's unread count leaves social feeds out.
- `post()` draws Mastodon and Bluesky posts, and untitled blog notes, as the words themselves (`.say`) rather than a headline and excerpt.
- Find my friends merges people by username across the Threads export, your Mastodon follows and your Bluesky follows (`addPerson()`), one card each with Blog / Mastodon / Bluesky to follow separately. Same-username matches found by a Threads lookup are marked as a guess.
- Following lists: Bluesky's is public (`app.bsky.graph.getFollows`). Most Mastodon servers, mastodon.social included, now hide it from anyone not signed in, so the Mastodon follows CSV export is the reliable route.
- mastodon.social allows about 300 unauthenticated requests per 5 minutes, and each Threads lookup uses two, so a long Threads list can run into it. Lookups then miss the Mastodon parts rather than failing.

## MCP

`buildMcpServer(db)` in `src/mcp-tools.js` defines the tools once, and both transports share them. To expose something new to agents, add it there. Likes aren't exposed to MCP yet.

## Landing page

`site/` is a static page deployed to arss.app as a Cloudflare Worker with static assets (`wrangler.jsonc`, worker `arss-landing`). It has nothing to do with the self-hosted app. Because this repo has a Wrangler config, use `wrangler` (not the `cf` CLI) for it.

The promo video in `site/video/` is the landscape cut rendered by the separate video project (`arss-youtube-2010.mp4`, with `-movflags +faststart` so it starts streaming at once).

Release notes: `site/releases.json` is the record, newest first. Don't hand-edit the HTML between the `release-notes:start/end` markers in `site/index.html` or `site/releases.xml`; edit the JSON and run `node scripts/release-notes.js`. The release-notes workflow does this on every merged PR, taking the note from the PR's "## Release note" section (see `.github/pull_request_template.md`), else a Claude summary, else the title. Keep notes in plain British English for readers, not developers.

Versions: don't edit `version` in `package.json` by hand. The same workflow raises it (semver) and publishes a GitHub release, going by the PR's "## Version" section: `patch` (the default) for a fix or small improvement, `minor` for a new feature, `major` for something people must act on when they update, `none` when nothing in the app changes (website, docs, tooling).

## Conventions

- ES modules, 2-space indent, single quotes, terse code with short comments explaining *why*.
- British English in UI copy and docs (en-GB dates).
- Add a test in `test/` for any new db or fetcher behaviour, and run `npm test` before finishing.
- Check UI changes in the browser against the `arss-demo` preview, at both desktop and mobile widths.
- Update README.md / APP.md when user-facing behaviour or configuration changes.
