import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { openDb, listItems, listLikes, likeItem, unlikeItem, markRead, parseInterval } from '../src/db.js';
import { fetchFeed, dueFeeds, fixAmpersands } from '../src/fetcher.js';

const rss = `<?xml version="1.0"?><rss version="2.0"><channel><title>Test</title><link>http://x</link>
<item><guid>a</guid><title>One</title><link>http://x/1</link><pubDate>Mon, 02 Nov 2026 10:00:00 GMT</pubDate><description>hello world</description></item>
<item><guid>b</guid><title>Two</title><link>http://x/2</link><pubDate>Tue, 03 Nov 2026 10:00:00 GMT</pubDate><description>second</description></item>
</channel></rss>`;

test('fetch, dedupe, schedule, search', async () => {
  const srv = createServer((_, res) => { res.setHeader('content-type', 'application/rss+xml'); res.end(rss); });
  await new Promise((r) => srv.listen(0, '127.0.0.1', r));
  const url = `http://127.0.0.1:${srv.address().port}/feed`;
  const db = openDb(':memory:');
  const now = Date.now();
  db.prepare('INSERT INTO feeds (url, interval_minutes, created_at) VALUES (?, 60, ?)').run(url, now);
  assert.equal(dueFeeds(db, now).length, 1);

  const feed = db.prepare('SELECT * FROM feeds').get();
  assert.deepEqual(await fetchFeed(db, feed, now), { added: 2, total: 2 });
  assert.deepEqual(await fetchFeed(db, feed, now), { added: 0, total: 2 });

  assert.equal(dueFeeds(db, now + 59 * 60000).length, 0);
  assert.equal(dueFeeds(db, now + 61 * 60000).length, 1);

  const items = listItems(db, {});
  assert.equal(items[0].title, 'Two');
  assert.equal(listItems(db, { search: 'hello' }).length, 1);
  srv.close();
});

test('interval parsing', () => {
  assert.equal(parseInterval('weekly'), 10080);
  assert.equal(parseInterval(90), 90);
  assert.throws(() => parseInterval(1));
});

test('seed is idempotent and feeds are due', async () => {
  const { seed } = await import('../src/seed.js');
  const feeds = JSON.parse((await import('node:fs')).readFileSync(new URL('../seed/feeds.json', import.meta.url), 'utf8'));
  const db = openDb(':memory:');
  assert.equal(seed(db, feeds), feeds.length);
  assert.equal(seed(db, feeds), 0);
  assert.equal(dueFeeds(db).length, feeds.length);
});

test('feed with bare ampersands still parses', async () => {
  const bad = rss.replace('<title>One</title>', '<title>Mavens & the Macabre</title>');
  const srv = createServer((_, res) => { res.setHeader('content-type', 'application/rss+xml'); res.end(bad); });
  await new Promise((r) => srv.listen(0, '127.0.0.1', r));
  const db = openDb(':memory:');
  db.prepare('INSERT INTO feeds (url, interval_minutes, created_at) VALUES (?, 60, ?)').run(`http://127.0.0.1:${srv.address().port}/f`, Date.now());
  assert.deepEqual(await fetchFeed(db, db.prepare('SELECT * FROM feeds').get()), { added: 2, total: 2 });
  assert.ok(listItems(db, {}).some((i) => i.title === 'Mavens & the Macabre'));
  assert.equal(fixAmpersands('a &amp; b & c &#38; d'), 'a &amp; b &amp; c &#38; d');
  srv.close();
});

test('non-2xx feed records an error without crashing', async () => {
  const srv = createServer((_, res) => { res.statusCode = 404; res.end('nope'); });
  await new Promise((r) => srv.listen(0, '127.0.0.1', r));
  const db = openDb(':memory:');
  db.prepare('INSERT INTO feeds (url, interval_minutes, created_at) VALUES (?, 60, ?)').run(`http://127.0.0.1:${srv.address().port}/f`, Date.now());
  const r = await fetchFeed(db, db.prepare('SELECT * FROM feeds').get());
  assert.equal(r.error, 'Status code 404');
  assert.equal(db.prepare('SELECT last_error FROM feeds').get().last_error, 'Status code 404');
  srv.close();
});

test('featured images come from media tags, enclosures or the first real body image', async () => {
  const { extractImage } = await import('../src/fetcher.js');
  assert.equal(extractImage({ enclosure: { url: 'https://a/e.jpg', type: 'image/jpeg' } }), 'https://a/e.jpg');
  assert.equal(extractImage({ enclosure: { url: 'https://a/e.mp3', type: 'audio/mpeg' } }), null);
  assert.equal(extractImage({ mediaGroup: { 'media:thumbnail': [{ $: { url: 'https://a/t.jpg' } }] } }), 'https://a/t.jpg');
  assert.equal(extractImage({ link: 'https://a/post/', content: '<img width="1" height="1" src="/px.gif"><img src="/pic.png?a=1&amp;b=2">' }), 'https://a/pic.png?a=1&b=2');
  assert.equal(extractImage({ itunes: { image: 'https://a/show.jpg' } }, ['https://a/show.jpg']), null);
  assert.equal(extractImage({ content: '<img src="javascript:alert(1)">' }), null);
  const sizes = [140, 700, 460].map((w) => ({ $: { url: `https://a/${w}.jpg`, width: String(w), medium: 'image' } }));
  assert.equal(extractImage({ mediaContent: sizes }), 'https://a/700.jpg');
  assert.equal(extractImage({ mediaThumbnail: [{ $: { url: 'https://a/avatar.png', width: '30', height: '30' } }] }), null);
});

test('images are stored, and updated on items fetched before the image was captured or changed', async () => {
  const withImg = rss.replace('<description>hello world</description>', '<description>hello world</description><enclosure url="http://x/one.jpg" type="image/jpeg" length="1"/>');
  let body = rss;
  const srv = createServer((req, res) => {
    if (req.url !== '/feed') { res.statusCode = 404; return res.end(); }
    res.setHeader('content-type', 'application/rss+xml'); res.end(body);
  });
  await new Promise((r) => srv.listen(0, '127.0.0.1', r));
  const db = openDb(':memory:');
  db.prepare("INSERT INTO feeds (url, interval_minutes, created_at, icon_url) VALUES (?, 60, ?, '')").run(`http://127.0.0.1:${srv.address().port}/feed`, Date.now());
  const feed = db.prepare('SELECT * FROM feeds').get();
  await fetchFeed(db, feed);
  assert.equal(listItems(db, {}).find((i) => i.title === 'One').image, null);
  body = withImg;
  assert.deepEqual(await fetchFeed(db, feed), { added: 0, total: 2 });
  assert.equal(listItems(db, {}).find((i) => i.title === 'One').image, 'http://x/one.jpg');
  body = withImg.replace('one.jpg', 'one-big.jpg');
  await fetchFeed(db, feed);
  assert.equal(listItems(db, {}).find((i) => i.title === 'One').image, 'http://x/one-big.jpg');
  srv.close();
});

test('afterId returns only items added since', () => {
  const db = openDb(':memory:');
  const feed = db.prepare('INSERT INTO feeds (url, created_at) VALUES (?, ?)').run('https://example.com/feed', 1).lastInsertRowid;
  const add = (n) => db.prepare('INSERT INTO items (feed_id, guid, title, fetched_at) VALUES (?, ?, ?, ?)').run(feed, 'g' + n, 'Post ' + n, n).lastInsertRowid;
  const first = add(1);
  assert.equal(listItems(db, { afterId: first }).length, 0);
  add(2);
  assert.deepEqual(listItems(db, { afterId: first }).map((i) => i.title), ['Post 2']);
});

test('a site address resolves to the feed in its <link rel="alternate">', async () => {
  const { resolveFeedUrl } = await import('../src/fetcher.js');
  const page = (links) => `<!doctype html><html><head><title>Site</title>${links}</head><body></body></html>`;
  const pages = {
    '/': page(`<link rel="stylesheet" href="/s.css"><link rel="alternate" type="application/rss+xml" title="Site &raquo; Comments Feed" href="/comments/feed/">
      <link href='/feed.xml?a=1&amp;b=2' title="Site" type='application/atom+xml' rel='alternate'>`),
    '/none': page('<link rel="alternate" hreflang="fr" href="/fr/">'),
  };
  const srv = createServer((req, res) => {
    if (req.url === '/feed') { res.setHeader('content-type', 'text/html'); return res.end(rss); } // feeds are often mislabelled
    if (!pages[req.url]) { res.statusCode = 404; return res.end(); }
    res.setHeader('content-type', 'text/html; charset=utf-8'); res.end(pages[req.url]);
  });
  await new Promise((r) => srv.listen(0, '127.0.0.1', r));
  const site = `127.0.0.1:${srv.address().port}`;
  assert.equal(await resolveFeedUrl(site), `http://${site}/feed.xml?a=1&b=2`); // bare domain, no scheme
  assert.equal(await resolveFeedUrl(`http://${site}/`), `http://${site}/feed.xml?a=1&b=2`);
  assert.equal(await resolveFeedUrl(`http://${site}/feed`), `http://${site}/feed`);
  await assert.rejects(resolveFeedUrl(`${site}/none`), /No feed found on 127\.0\.0\.1/);
  assert.equal(await resolveFeedUrl(`http://${site}/down`), `http://${site}/down`);
  await assert.rejects(resolveFeedUrl(`${site}/down`), /Could not reach/);
  await assert.rejects(resolveFeedUrl(' '), /Enter a site/);
  srv.close();
});

test('likes are listed newest first and outlive unfollowing', () => {
  const db = openDb(':memory:');
  db.prepare("INSERT INTO feeds (id, url, title, created_at) VALUES (1, 'http://f', 'Feed', 0)").run();
  const add = db.prepare('INSERT INTO items (feed_id, guid, title, published_at, fetched_at) VALUES (1, ?, ?, ?, 0)');
  const old = add.run('a', 'Old', 1000).lastInsertRowid;
  const fresh = add.run('b', 'Fresh', 2000).lastInsertRowid;

  assert.equal(likeItem(db, old), true);
  assert.equal(likeItem(db, fresh), true);
  assert.equal(likeItem(db, fresh), true); // liking twice is harmless
  assert.equal(likeItem(db, 999), false);
  assert.deepEqual(listLikes(db).map((l) => l.title), ['Fresh', 'Old']);
  assert.equal(listItems(db, {}).find((i) => i.id === Number(fresh)).liked, 1);
  assert.equal(listLikes(db, { search: 'old' }).length, 1);

  unlikeItem(db, old);
  assert.deepEqual(listLikes(db).map((l) => l.title), ['Fresh']);

  db.prepare('DELETE FROM feeds WHERE id = 1').run();
  const [kept] = listLikes(db);
  assert.equal(kept.title, 'Fresh');
  assert.equal(kept.feed_title, 'Feed');
  assert.equal(kept.id, null);
});

test('batch mark read, and paging by position while posts drop out', () => {
  const db = openDb(':memory:');
  db.prepare('INSERT INTO feeds (url, interval_minutes, created_at) VALUES (?, 60, ?)').run('http://x/feed', 0);
  const add = db.prepare('INSERT INTO items (feed_id, guid, title, published_at, fetched_at) VALUES (1, ?, ?, ?, 0)');
  // Two posts share a timestamp, so the page boundary has to break the tie by id.
  for (const [g, ts] of [['a', 100], ['b', 200], ['c', 200], ['d', 300]]) add.run(g, g, ts);

  const first = listItems(db, { unread: true, limit: 2 });
  assert.deepEqual(first.map((i) => i.title), ['d', 'c']);
  // Scrolling past the first page marks it read; an offset of 2 would now skip b and a.
  assert.equal(markRead(db, first.map((i) => i.id)), 2);
  const last = first.at(-1);
  const next = listItems(db, { unread: true, limit: 2, before: { ts: last.published_at, id: last.id } });
  assert.deepEqual(next.map((i) => i.title), ['b', 'a']);

  markRead(db, [first[0].id, 'junk'], false);
  assert.deepEqual(listItems(db, { unread: true }).map((i) => i.title), ['d', 'b', 'a']);
  assert.equal(markRead(db, []), 0);
});
