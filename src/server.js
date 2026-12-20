import express from 'express';
import { openDb, listFeeds, listItems, listLikes, likeItem, unlikeItem, unlike, markRead, parseInterval } from './db.js';
import { fetchFeed, resolveFeedUrl, runDue } from './fetcher.js';
import { parseFollowing, lookupFriend, mastodonFollowing, parseMastodonCsv, blueskyFollowing } from './friends.js';
import { mountMcp } from './mcp-http.js';
import { appPage } from './page.js';

const db = openDb();
const app = express();
// Large enough for a Threads following export pasted into Find my friends.
app.use(express.json({ limit: '5mb' }));
// Stamp the page's version in, and send it with every API answer so a stale copy can offer a reload.
const page = appPage(new URL('../public/index.html', import.meta.url).pathname);
app.get(['/', '/index.html'], (req, res) => res.set('Cache-Control', 'no-cache').type('html').send(page().html));
app.use('/api', (req, res, next) => { res.set('X-aRSS-Version', page().version); next(); });
app.use(express.static(new URL('../public', import.meta.url).pathname));

const wrap = (fn) => (req, res) => Promise.resolve(fn(req, res)).catch((e) => res.status(400).json({ error: e.message }));
const getFeed = (id) => db.prepare('SELECT * FROM feeds WHERE id = ?').get(id);

app.get('/api/feeds', (req, res) => res.json(listFeeds(db)));

app.post('/api/feeds', wrap(async (req, res) => {
  const interval = parseInterval(req.body.interval ?? 'daily');
  // Accepts a feed URL, or a site ("example.com") whose feed is discovered from its <link rel="alternate">.
  const url = await resolveFeedUrl(req.body.url);
  if (db.prepare('SELECT 1 FROM feeds WHERE url = ?').get(url)) throw new Error('Already following ' + url);
  // A social feed (someone's Mastodon or Bluesky posts) arrives with their avatar, which beats the site's favicon.
  const kind = req.body.kind === 'social' ? 'social' : null;
  const icon = /^https:\/\//.test(req.body.icon || '') ? String(req.body.icon) : null;
  const r = db.prepare('INSERT INTO feeds (url, interval_minutes, created_at, kind, icon_url) VALUES (?, ?, ?, ?, ?)').run(url, interval, Date.now(), kind, icon);
  const feed = getFeed(r.lastInsertRowid);
  const result = await fetchFeed(db, feed);
  res.status(201).json({ feed: getFeed(feed.id), result });
}));

app.patch('/api/feeds/:id', wrap((req, res) => {
  if (!getFeed(req.params.id)) return res.status(404).json({ error: 'not found' });
  if (req.body.interval !== undefined)
    db.prepare('UPDATE feeds SET interval_minutes = ? WHERE id = ?').run(parseInterval(req.body.interval), req.params.id);
  if (req.body.title !== undefined)
    db.prepare('UPDATE feeds SET title = ? WHERE id = ?').run(String(req.body.title), req.params.id);
  res.json(getFeed(req.params.id));
}));

app.delete('/api/feeds/:id', (req, res) => {
  db.prepare('DELETE FROM feeds WHERE id = ?').run(req.params.id);
  res.status(204).end();
});

app.post('/api/feeds/:id/refresh', wrap(async (req, res) => {
  const feed = getFeed(req.params.id);
  if (!feed) return res.status(404).json({ error: 'not found' });
  res.json(await fetchFeed(db, feed));
}));

app.post('/api/refresh', wrap(async (req, res) => {
  const out = [];
  for (const f of db.prepare('SELECT * FROM feeds').all()) out.push({ id: f.id, ...(await fetchFeed(db, f)) });
  res.json(out);
}));

app.get('/api/items', (req, res) => {
  const q = req.query;
  res.json(listItems(db, {
    feedId: q.feed ? Number(q.feed) : undefined,
    kind: q.kind || undefined,
    unread: q.unread === '1',
    search: q.q || undefined,
    afterId: q.after ? Number(q.after) : undefined,
    before: parseBefore(q.before),
    limit: q.limit,
    offset: q.offset,
  }));
});

// Highest item id so far. The UI remembers it, then asks for items `after` it to spot new posts.
app.get('/api/latest', (req, res) => res.json({ id: db.prepare('SELECT MAX(id) AS id FROM items').get().id ?? 0 }));

// `before=<ts>,<id>`: the sort time and id of the last post already shown.
function parseBefore(v) {
  const [ts, id] = String(v || '').split(',').map(Number);
  return Number.isFinite(ts) && Number.isInteger(id) ? { ts, id } : undefined;
}

// Batch: { ids: [...], read?: false }.
app.post('/api/items/read', (req, res) => {
  if (!Array.isArray(req.body?.ids)) return res.status(400).json({ error: 'ids must be an array' });
  markRead(db, req.body.ids, req.body.read !== false);
  res.status(204).end();
});

app.post('/api/items/:id/read', (req, res) => {
  db.prepare('UPDATE items SET read = ? WHERE id = ?').run(req.body?.read === false ? 0 : 1, req.params.id);
  res.status(204).end();
});

// Like or unlike a timeline post.
app.put('/api/items/:id/like', (req, res) => {
  if (!likeItem(db, Number(req.params.id))) return res.status(404).json({ error: 'not found' });
  res.status(204).end();
});
app.delete('/api/items/:id/like', (req, res) => {
  unlikeItem(db, Number(req.params.id));
  res.status(204).end();
});

// Liked posts, including those from feeds you no longer follow (deleted by the like's own id).
app.get('/api/likes', (req, res) => res.json(listLikes(db, { search: req.query.q || undefined, limit: req.query.limit, offset: req.query.offset })));
app.delete('/api/likes/:id', (req, res) => {
  unlike(db, Number(req.params.id));
  res.status(204).end();
});

// Find my friends: usernames from a Threads following export (or a pasted list), then one person at a
// time, so the page shows progress and controls how many sites are checked at once.
app.post('/api/friends/parse', (req, res) => res.json({ usernames: parseFollowing(req.body?.text) }));
// Who you follow on Mastodon or Bluesky, from their public APIs (no sign-in).
app.post('/api/friends/mastodon', wrap(async (req, res) => res.json(req.body.csv ? { people: parseMastodonCsv(req.body.csv) } : await mastodonFollowing(req.body.handle))));
app.get('/api/friends/bluesky', wrap(async (req, res) => res.json(await blueskyFollowing(req.query.handle))));
app.get('/api/friends/:user', wrap(async (req, res) => res.json(await lookupFriend(req.params.user))));

app.post('/api/feeds/:id/read-all', (req, res) => {
  db.prepare('UPDATE items SET read = 1 WHERE feed_id = ?').run(req.params.id);
  res.status(204).end();
});

// Scheduler: check once a minute for feeds whose own interval has elapsed.
let running = false;
async function tick() {
  if (running) return;
  running = true;
  try {
    const r = await runDue(db);
    if (r.length) console.log(new Date().toISOString(), 'fetched', r);
  } catch (e) {
    // e.g. SQLITE_BUSY while the MCP process writes; try again next minute rather than crash.
    console.error(new Date().toISOString(), 'scheduler error', e);
  } finally { running = false; }
}
setInterval(tick, 60_000).unref?.();
tick();

const port = Number(process.env.PORT || 3333);
const host = process.env.HOST || '127.0.0.1';
const token = process.env.ARSS_TOKEN;
const loopback = ['127.0.0.1', 'localhost', '::1'].includes(host);
if (!loopback && !token) console.warn('WARNING: listening beyond localhost with no ARSS_TOKEN; /mcp is disabled (the web UI and API are still open).');
else mountMcp(app, db, token);
const server = app.listen(port, host, (err) => {
  // Exit on e.g. EADDRINUSE so launchd's log says why, instead of a process that serves nothing.
  if (err) { console.error(err.message); process.exit(1); }
  console.log(new Date().toISOString(), `aRSS running at http://${host}:${port}`);
});

// launchd stops jobs with SIGTERM: close the database so the WAL is checkpointed.
for (const sig of ['SIGTERM', 'SIGINT']) process.once(sig, () => {
  server.close();
  db.close();
  process.exit(0);
});
