import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseFollowing, bioSites, mastodonSites, isPrivateIp, isPublicHost, parseThreadsMeta } from '../src/friends.js';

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
