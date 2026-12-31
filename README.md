# aRSS app

**aRSS app** (a Really Simple Syndication app) is an open source, self-hosted RSS reader with a timeline UI akin to social media.

It's an attempt to make it easier to decentralise your social circle's content with no surveillance capitalism or anti-social algorithms trying to influence your experience.

It's easy to remember with a bit of cheeky word-play (pronounced "_arse app_").

It's an open source project, built by a community of people who will be using it.

![The aRSS timeline: followed feeds on the left, their latest posts on the right](site/img/timeline-desktop.jpg)

## The story so far

Hi, I'm [Si](https://sijobling.com/). In the mid-noughties I was one of the many excited nerds banging the drum for web standards, with my first WordPress blog. Keeping up with what everyone else was building meant living in Google Reader. Then along came the early Twitter crowd (back when it was still "twttr"), where I spent hours every day as `@Si`, following and discussing the latest developments with fellow enthusiasts.

But Google shut Reader down in 2013, and the Twitter community slowly fell apart, finishing the job when it became X. We've never found anywhere to carry on that conversation since. Mastodon tried, Bluesky had another go and even Threads showed some potential, but plenty of the OGs gave up on social platforms altogether and went back to their blogs.

That's where aRSS comes in. I first had the idea in 2018, as Twitter was taking another turn for the worse: a reader that brings back the simplicity of the timeline, built on something most of us already have, which is an RSS feed on our blog. No surveillance capitalism, no anti-social algorithms, and nobody hijacking the feed.

Like many side projects, it lost momentum. Thanks to agentic (vibe) coding, it has a new lease of life. And with ActivityPub, federated communities and the rest of the open web's standards to build on, I reckon there's real potential to make it our new home.

It was inspired by [Aral Balkan](https://ar.al/)'s [Reclaiming RSS](https://ar.al/2018/06/29/reclaiming-rss/), and it's built in the open by the people who use it. Ideas, issues and pull requests are all welcome.

## Why RSS?

- **Decentralised by design.** Every site publishes its own feed. There's no central service to change the rules, rank your posts or switch off.
- **Owned by the creator.** The feed lives on the author's own site, so you follow the person rather than their account on someone else's platform.
- **Really simple.** It's a small text file listing what's new (hence the name), which makes it easy to publish, read and build on.
- **Extremely versatile.** Because it's so simple, it's already everywhere: blogs, podcasts, YouTube channels, newsletters, changelogs.

This gives us a chance to tap into data structures that already exist, where people can publish once and syndicate everywhere ([POSSE](https://indieweb.org/POSSE)).

## What you get

- A single chronological timeline of everything you subscribe to: blogs, podcasts, YouTube channels, newsletters, anything with an RSS or Atom feed
- A profile page for each feed you follow, plus search
- Posts mark themselves read as they reach the top half of the screen or when you open them, with a tick like a messaging app. A pill in the header shows how many unread posts are left, with a little shimmer each time the count drops. Read posts are hidden unless you tap that pill, or turn on Show read in the menu. When there's nothing left to read, you get a silly animation instead of a blank page (tap it for another)
- Like posts with a heart to find them again on the Liked page, even after you unfollow the feed
- Share a post through your device's share sheet and choose where it goes. Where there isn't one, the link is copied instead
- Find my friends (experimental): give it the following list from your Threads data export, and it looks for a site with a feed in each person's bio so you can follow them here. Threads doesn't publish bio links, so it finds sites mentioned in their bio, or on their Mastodon or Bluesky profile if they use the same username there
- A Social timeline (experimental) for people's Mastodon and Bluesky posts, kept apart from your blogs on Home. Bring in who you follow there from Find my friends
- A fetch schedule per feed (hourly, daily, weekly or custom minutes)
- Add it to your phone's home screen and it opens full screen like an app (see [APP.md](APP.md#on-your-iphone))
- An [MCP](https://modelcontextprotocol.io/) service, so your agent of choice can search your feeds and find content you read and have since forgotten
- One small Node server and a SQLite file, with no accounts and no native dependencies. Run it locally, or deploy it somewhere you trust to keep it safe

## Getting started

You need [Node.js](https://nodejs.org/) 22.13 or newer.

    git clone https://github.com/aRSS-app/arss-app.git
    cd arss-app
    npm install
    npm start

Then open <http://127.0.0.1:3333> and paste in a feed URL to subscribe.

### Example feeds

To start with something to read, add the example feeds in [seed/feeds.json](seed/feeds.json):

    npm run seed

It's safe to re-run, as feeds you already have are skipped. The running server fetches new feeds on its next tick (within a minute), or press "Refresh" to fetch straight away.

### Configuration

| Variable | Default | What it does |
| --- | --- | --- |
| `PORT` | `3333` | Port the web UI and API listen on |
| `HOST` | `127.0.0.1` | Set to `0.0.0.0` to reach it from other devices. There is no auth on the web UI, so only do this on a trusted network |
| `ARSS_DB` | `data/arss.db` | Path to the SQLite database |
| `ARSS_TOKEN` | unset | Bearer token required by the HTTP MCP endpoint at `/mcp` |

### Tests

    npm test

## Use it with your agent (MCP)

aRSS exposes `list_feeds`, `get_items`, `get_item` and `mark_read` as MCP tools, over stdio for the same machine or over HTTP for remote clients. Any MCP-capable agent can connect. For example, with Claude Code on the same machine:

    claude mcp add arss -- node /path/to/arss-app/src/mcp.js

See [APP.md](APP.md) for the HTTP endpoint, tokens, keeping the server running with launchd and exposing it safely.

## Project layout

- `src/server.js` - web UI, JSON API and per-feed scheduler
- `src/fetcher.js`, `src/db.js` - feed fetching and SQLite storage
- `src/friends.js` - Find my friends: Threads usernames to feeds
- `src/mcp.js`, `src/mcp-http.js`, `src/mcp-tools.js` - MCP server (stdio and HTTP)
- `public/` - the reader UI
- `seed/` - example feeds
- `site/` - the project landing page, its promo video and release notes
- `scripts/release-notes.js` - renders the landing page's release notes and feed

## Landing page

The landing page at [arss.app](https://arss.app) lives in `site/`. It is plain static HTML, deployed to a Cloudflare Worker as static assets (see [wrangler.jsonc](wrangler.jsonc)). The reader app itself is not part of that deployment.

    npm run site          # preview locally with wrangler dev
    npm run deploy:site   # deploy to Cloudflare (asks you to log in the first time)

### Release notes

The landing page has release notes, also published as an RSS feed at <https://arss.app/releases.xml> (follow it in aRSS by typing `arss.app`). They update themselves: when a pull request is merged into `main`, [a GitHub Action](.github/workflows/release-notes.yml) adds a note to `site/releases.json`, renders it into `site/index.html` and `site/releases.xml`, commits that to `main` and deploys the page.

The note is the **Release note** section of the PR description, so write one or two plain-English sentences there for people who use aRSS. Leave it empty and Claude writes one from the title and description (if the `ANTHROPIC_API_KEY` secret is set), or the PR title is used.

Merging also raises the version in `package.json` and publishes a [GitHub release](https://github.com/aRSS-app/arss-app/releases). The **Version** section of the PR description says how far: `patch` for a fix or small improvement (the default), `minor` for a new feature, `major` for something people must act on when they update, or `none` for no release.

To fix a note, edit `site/releases.json` and run `node scripts/release-notes.js`.

Deploying from the Action needs the `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` repository secrets. Without them the notes are still committed and go live on the next `npm run deploy:site`.

## Ideas

* Subscribe to your contacts' websites and blogs
* Use existing social circles to find content sources (e.g. who you already follow elsewhere)
* Comment directly on a post **if possible**
* Filter content by
	* Tags
	* Categories
	* Personal
* Post directly from aRSS with secure authentication
	* Encourage micro posts with oEmbed
	* Link to external content (e.g. YouTube, Soundcloud, Github…)
	* Attach media directly (photos, audio, video)
	* Configure default categories, taxonomy
	* Location awareness?
* Share / repost directly to your own site

## Questions

* Is it social if you can't interact?
* You can reshare but how do you respond?
* How do you decentralise comments?
* Encourage enabling blog comments, but what tools are there to limit spam, hate and trolls?

## How to get involved

We're looking for advocates for RSS and open standards, people to help shape requirements, designers (UX & UI) and engineers.

- Open an issue or pull request on [GitHub](https://github.com/aRSS-app/arss-app)
- Try it out and tell us what's missing

## Licence

[MIT](LICENSE)

----

_Reclaim your content._
