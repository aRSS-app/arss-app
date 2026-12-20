import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseFollowing, bioSites, mastodonSites, isPrivateIp, isPublicHost, parseThreadsMeta, parseMastodonHandle, parseMastodonCsv, nextLink, mastodonPerson, blueskyPerson } from '../src/friends.js';
import { openDb, listItems } from '../src/db.js';
import { feedTitle } from '../src/fetcher.js';

test('following list from a Threads export, an Instagram export, or pasted text', () => {
  const threads = { text_post_app_text_post_app_following: [
    { title: '', string_list_data: [{ href: 'https://www.threads.net/@AnilDash', value: 'anildash', timestamp: 1 }] },
    { title: '', string_list_data: [{ href: 'https://www.threads.com/@manton', value: 'manton', timestamp: 2 }] },
  ] };
  assert.deepEqual(parseFollowing(JSON.stringify(threads)), ['anildash', 'manton']);
  const insta = { relationships_following: [{ title: 'caseyliss', string_list_data: [{ href: 'https://www.instagram.com/_u/caseyliss', timestamp: 3 }] }] };
  assert.deepEqual(parseFollowing(JSON.stringify(insta)), ['caseyliss']);
  assert.deepEqual(parseFollowing('@mosseri\nhttps://www.threads.com/@zuck\n\nnot a name!\nmosseri'), ['mosseri', 'zuck']);
});

test('sites mentioned in a bio', () => {
  assert.deepEqual(bioSites('email me a@anildash.com • read my blog instead'), ['anildash.com']);
  assert.deepEqual(bioSites('Writing at https://www.example.org/blog. Also example.org/about'), ['example.org/blog']);
  // Mail providers and social platforms are never someone's own site.
  assert.deepEqual(bioSites('me@gmail.com, instagram.com/me, linktr.ee/me, 1.7K followers'), []);
  assert.equal(bioSites('a.com b.com c.com d.com').length, 3);
});

test('only public addresses are fetched', async () => {
  for (const ip of ['127.0.0.1', '10.1.2.3', '192.168.1.1', '172.20.0.1', '169.254.169.254', '100.64.0.1', '::1', 'fd00::1', 'fe80::1', '::ffff:127.0.0.1'])
    assert.ok(isPrivateIp(ip), ip);
  for (const ip of ['1.1.1.1', '172.32.0.1', '2606:4700::1111']) assert.ok(!isPrivateIp(ip), ip);
  assert.equal(await isPublicHost('127.0.0.1'), false);
  assert.equal(await isPublicHost('localhost'), false);
});

test('Threads profile link-preview tags', () => {
  const html = `<meta property="og:title" content="Anil Dash (&#064;anildash) &#x2022; Threads, Say more" />
    <meta property="og:image" content="https://cdn.example/a.jpg" />
    <meta property="og:description" content="23.8K Followers &#x2022; 1.7K Threads &#x2022; big fan &#x2022; email me a&#064;anildash.com. See the latest conversations with &#064;anildash." />`;
  assert.deepEqual(parseThreadsMeta(html), { name: 'Anil Dash', avatar: 'https://cdn.example/a.jpg', bio: 'big fan • email me a@anildash.com' });
  assert.equal(parseThreadsMeta('<html></html>'), null);
});

test('a bio cut short part-way through the trailing sentence', () => {
  const html = '<meta property="og:description" content="310 Followers &#x2022; 2K Threads &#x2022; Draws pictures for money. See the latest conversations" />';
  assert.equal(parseThreadsMeta(html).bio, 'Draws pictures for money');
});

test('Mastodon profile links, verified ones first', () => {
  const link = (u) => `<a href="https://${u}" rel="nofollow noopener me"><span class="invisible">https://</span><span class="">${u}</span></a>`;
  const account = {
    note: '<p>Writes at <a href="https://notes.example">notes.example</a></p>',
    fields: [
      { name: 'Comic', value: link('comic.example/'), verified_at: null },
      { name: 'Twitter', value: link('twitter.com/someone'), verified_at: null },
      { name: 'Blog', value: link('blog.example/'), verified_at: '2022-11-09T15:09:02.295+00:00' },
    ],
  };
  assert.deepEqual(mastodonSites(account), ['blog.example', 'comic.example', 'notes.example']);
});

test('Mastodon handles, follows export and paging', () => {
  assert.deepEqual(parseMastodonHandle('@si@Mastodon.Social'), { user: 'si', host: 'mastodon.social' });
  assert.deepEqual(parseMastodonHandle('https://hachyderm.io/@bob/'), { user: 'bob', host: 'hachyderm.io' });
  assert.throws(() => parseMastodonHandle('si'));
  const csv = 'Account address,Show boosts,Notify on new posts,Languages\ncole007@mastodon.social,true,false,\nzuck@threads.net,true,false,\ncole007@mastodon.social,true,false,';
  const people = parseMastodonCsv(csv);
  assert.deepEqual(people.map((p) => [p.handle, p.rss]), [
    ['@cole007@mastodon.social', 'https://mastodon.social/@cole007.rss'],
    ['@zuck@threads.net', null], // Threads accounts have no feed
  ]);
  assert.equal(nextLink('<https://m.example/api/v1/accounts/1/following?max_id=9>; rel="next", <https://m.example/x>; rel="prev"'), 'https://m.example/api/v1/accounts/1/following?max_id=9');
  assert.equal(nextLink('<https://m.example/x>; rel="prev"'), null);
  // Remote accounts carry their own server in `acct`; local ones don't.
  assert.equal(mastodonPerson({ username: 'jo', acct: 'jo@other.example', url: 'https://other.example/@jo', display_name: 'Jo' }).handle, '@jo@other.example');
  assert.equal(mastodonPerson({ username: 'jo', acct: 'jo', url: 'https://m.example/@jo' }).handle, '@jo@m.example');
  assert.equal(mastodonPerson({ username: 'px', acct: 'px@pixelfed.example', url: 'https://pixelfed.example/px' }).rss, null);
});

test('Bluesky follows become feeds addressed by DID', () => {
  const p = blueskyPerson({ did: 'did:plc:abc', handle: 'cole007.bsky.social', displayName: 'Cole', description: 'blog at cole007.net' });
  assert.equal(p.user, 'cole007');
  assert.equal(p.rss, 'https://bsky.app/profile/did:plc:abc/rss');
  assert.deepEqual(p.sites, ['cole007.net']);
});

test('Home lists blogs and Social lists Mastodon and Bluesky posts', () => {
  const db = openDb(':memory:');
  const now = Date.now();
  const add = (url, kind) => db.prepare('INSERT INTO feeds (url, created_at, kind) VALUES (?, ?, ?)').run(url, now, kind).lastInsertRowid;
  const blog = add('https://blog.example/feed', null), social = add('https://m.example/@jo.rss', 'social');
  db.prepare('INSERT INTO items (feed_id, guid, title, fetched_at) VALUES (?, ?, ?, ?)').run(blog, 'b', 'A post', now);
  db.prepare('INSERT INTO items (feed_id, guid, summary, fetched_at) VALUES (?, ?, ?, ?)').run(social, 's', 'a toot', now);
  assert.deepEqual(listItems(db, { kind: 'blog' }).map((i) => i.guid ?? i.title), ['A post']);
  assert.deepEqual(listItems(db, { kind: 'social' }).map((i) => [i.summary, i.feed_kind]), [['a toot', 'social']]);
  assert.equal(listItems(db, {}).length, 2);
});

test('Bluesky feed titles keep just the name', () => {
  assert.equal(feedTitle('@cole007.bsky.social - Cole Henley'), 'Cole Henley');
  assert.equal(feedTitle('Cole Henley'), 'Cole Henley');
  assert.equal(feedTitle(''), null);
});
