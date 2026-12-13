# aRSS app (code)

Simple self-hosted RSS reader. Node 22.13+, no native dependencies.

- `src/server.js` - web UI + JSON API + per-feed scheduler (port 3333, localhost only)
- `src/mcp.js` - MCP server over stdio (local Claude on the same Mac)
- `POST /mcp` - the same MCP tools over HTTP (Streamable HTTP, stateless), served by `src/server.js`
- Data lives in `data/arss.db` (SQLite). Override with `ARSS_DB=/path/to.db`.

## Run

    npm install
    npm start        # http://127.0.0.1:3333

`npm run seed` adds a few example feeds (see `seed/feeds.json`; safe to re-run). The server fetches them on its next tick.

Paste a feed URL or just a site address (`example.com`) into the follow box; for a site, the feed is found from its `<link rel="alternate">` tag.

Each feed has its own frequency (hourly, daily, weekly or custom minutes), set when subscribing and changeable per feed on the Following page. The scheduler checks once a minute and fetches any feed whose interval has elapsed. "Refresh" forces a fetch.

### Keep it running (launchd)

On a Mac, install it as a LaunchAgent so it starts when you log in and comes back if it crashes:

    npm run service -- install    # writes ~/Library/LaunchAgents/app.arss.plist and starts it
    npm run service -- status     # state, pid, restarts, last exit code
    npm run service -- restart    # after pulling new code
    npm run service -- logs       # tails ~/Library/Logs/arss.log
    npm run service -- uninstall

`install` uses Homebrew's `node` (a stable path, unlike nvm's versioned one); set `ARSS_NODE=/path/to/node` to choose another. It also bakes in `PORT`, `HOST`, `ARSS_TOKEN` and `ARSS_DB` if they're set when you run it, so run it again with them to change settings. The plist is readable only by you because it may hold the token.

The service runs from this folder, so changes to `src/` take effect on `restart`, and `public/` changes on the next page load. Run it from a checkout you don't switch branches in.

For a server that's always up:
- **Stop it sleeping.** System Settings → Energy → turn on "Prevent automatic sleeping when the display is off" (or `sudo pmset -a sleep 0`). A sleeping Mac doesn't fetch or serve.
- **Start after a power cut.** Turn on "Start up automatically after a power failure" (`sudo pmset -a autorestart 1`).
- **Log in after a restart.** A LaunchAgent only runs once you've logged in. With FileVault on, macOS can't log in automatically, so after a restart someone has to log in (Screen Sharing works) before aRSS starts.

To reach it from other devices, set `HOST=0.0.0.0` (there is no auth, so only do this on a trusted network or behind Tailscale).

## On your iPhone

aRSS installs as a home-screen app that opens full screen, with no Safari bars. It reads from your server, so likes, read state and follows stay the same on every device.

1. Install [Tailscale](https://tailscale.com) on the Mac mini and the iPhone, signed in to the same account.
2. On the Mac mini, leave `HOST` at its default and run `tailscale serve --bg 3333`. This gives aRSS an HTTPS address such as `https://mac-mini.your-tailnet.ts.net` that only your own devices can open. Don't use `tailscale funnel` for this: it would put the unauthenticated web UI on the public internet.
3. On the iPhone, open that address in Safari, tap Share, then **Add to Home Screen**.

The app keeps its own page cached, so it still opens when the server can't be reached and tells you so. Posts are never cached: they always come live from the server. The cache needs HTTPS, which is one reason to use `tailscale serve` instead of a plain `http://` address.

iOS often resumes the app where you left it instead of loading it again, so after you update aRSS the app may still be running the old version. It checks with the server every minute and whenever you switch back to it, and shows **New version of aRSS. Tap to update** when there's a newer one.

## Claude (MCP)

### HTTP (remote clients, e.g. Claude on the web or phone)

Start the server with a token:

    ARSS_TOKEN=$(openssl rand -hex 24) npm start

The endpoint is `http://127.0.0.1:3333/mcp` with header `Authorization: Bearer <token>`. If `ARSS_TOKEN` is set, every request needs it. If you bind beyond localhost (`HOST=0.0.0.0`) without a token, `/mcp` is disabled.

To reach it from outside the Mac mini, put it behind HTTPS, for example Tailscale Funnel or a Cloudflare Tunnel. Note that the web UI and `/api` have no auth, so expose only `/mcp` (route that path alone in the tunnel config), not the whole port.

Claude Code: `claude mcp add --transport http arss https://YOUR-HOST/mcp --header "Authorization: Bearer <token>"`

Claude's web and mobile custom connectors expect OAuth rather than a static bearer header, so those may not accept this as it stands.

### stdio (same machine)

Add to Claude Desktop's `claude_desktop_config.json`:

    { "mcpServers": { "arss": { "command": "/opt/homebrew/bin/node", "args": ["/Users/YOU/arss-app/src/mcp.js"] } } }

Or for Claude Code: `claude mcp add arss -- node /Users/YOU/arss-app/src/mcp.js`

Tools: `list_feeds`, `get_items` (filter by feed, unread, date, search), `get_item`, `mark_read`.
The MCP process reads the same SQLite file as the web app (WAL mode), so it works whether or not the web server is running, though fetching only happens while the server runs.
